import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/core/sync/sync_engine.dart';
import 'package:luqa/features/today/application/sync_engine.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:luqa/features/today/data/today_repository.dart';
import 'package:luqa/features/today/domain/time_entry.dart';

import '../../helpers/fake_timeline_repository.dart';
import '../../helpers/pump_luqa.dart';
import 'timeline_server.dart';

final _writing = TimeEntry(
  id: 'server-1',
  description: 'Writing',
  categoryId: null,
  start: DateTime(2026, 8, 27, 9),
  end: DateTime(2026, 8, 27, 10),
);

final _from = DateTime(2026, 8, 27, 14);
final _to = DateTime(2026, 8, 27, 15);

void main() {
  group('a running timer', () {
    test('is still there, and stoppable, from another month', () async {
      final stack = await TimelineStack.open();
      await stack.controller.startTimer(description: 'Thesis', at: _from);
      final past = DateTime(2026, 5, 4);
      stack.controller.setVisibleDay(past);
      await stack.until(() => stack.state.windowTo.isBefore(_from));
      await stack.until(() => !stack.state.isRefreshing);

      expect(stack.state.runningEntry?.description, 'Thesis');
      expect(await stack.controller.stopTimer(at: _to), isTrue);
      await stack.drained();
      expect(stack.server.rows.values.single.end, _to);
      expect(stack.state.runningEntry, isNull);
    });

    test('that starts ahead of this clock still stops', () async {
      // Started in the browser, on a machine whose clock is a little fast.
      final stack = await TimelineStack.open(
        seed: [
          TimeEntry(
            id: 'ahead',
            description: 'Thesis',
            categoryId: null,
            start: _from.add(const Duration(seconds: 20)),
            end: null,
          ),
        ],
      );
      expect(await stack.controller.stopTimer(at: _from), isTrue);
      await stack.drained();

      expect(stack.state.discarded, isEmpty);
      expect(stack.server.rows['ahead']!.isRunning, isFalse);
    });

    test('that starts ahead of this clock gives way to the next', () async {
      final stack = await TimelineStack.open(
        seed: [
          TimeEntry(
            id: 'ahead',
            description: 'Thesis',
            categoryId: null,
            start: _from.add(const Duration(seconds: 20)),
            end: null,
          ),
        ],
      );
      await stack.controller.startTimer(description: 'Lunch', at: _from);
      await stack.drained();

      expect(stack.state.discarded, isEmpty);
      expect(stack.state.runningEntry!.description, 'Lunch');
    });

    test('is started once however often the button is pressed', () async {
      final stack = await TimelineStack.open();
      await Future.wait([
        stack.controller.startTimer(description: 'Thesis', at: _from),
        stack.controller.startTimer(
          description: 'Thesis',
          at: _from.add(const Duration(milliseconds: 200)),
        ),
      ]);

      expect(stack.state.entries, hasLength(1));
    });
  });

  group('a read that overlaps a write', () {
    test('does not put a deleted block back on the grid', () async {
      final repository = _SlowReads();
      final container = await _open(repository);
      final controller = container.read(timelineControllerProvider.notifier);

      repository.hold = Completer();
      final refreshing = controller.refresh();
      await repository.reading.future;
      await controller.deleteEntry('gym');
      repository.release();
      await refreshing;

      expect(_ids(container), isNot(contains('gym')));
    });

    test('does not take a new block off the grid', () async {
      final repository = _SlowReads();
      final container = await _open(repository);
      final controller = container.read(timelineControllerProvider.notifier);

      repository.hold = Completer();
      final refreshing = controller.refresh();
      await repository.reading.future;
      controller.beginDraft(_from, _to);
      await controller.commitDraft();
      repository.release();
      await refreshing;

      expect(_ids(container).where((id) => id == 'entry-100'), hasLength(1));
    });

    test('does not undo an edit that is still being written', () async {
      final repository = _SlowReads()..holdWrite = Completer();
      final container = await _open(repository);
      final controller = container.read(timelineControllerProvider.notifier);
      final painted = <String>[];
      container.listen(timelineControllerProvider, (_, next) {
        painted.add(
          next.entries.firstWhere((entry) => entry.id == 'gym').description,
        );
      });

      final editing = controller.editEntry(
        'gym',
        const EntryPatch(description: 'Climbing'),
      );
      final refreshing = controller.refresh();
      await Future<void>.delayed(Duration.zero);
      repository.holdWrite!.complete();
      await editing;
      await refreshing;

      expect(painted.toSet(), {'Climbing'});
    });
  });

  group('saving the block being composed', () {
    test('keeps it once however often the button is pressed', () async {
      final stack = await TimelineStack.open();
      stack.controller.beginDraft(_from, _to);
      await Future.wait([
        stack.controller.commitDraft(),
        stack.controller.commitDraft(),
      ]);

      expect(stack.state.entries, hasLength(1));
    });

    test('works after the timeline has moved weeks away from it', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      stack.controller.beginReshaping(stack.entry('server-1')!);
      stack.controller.setVisibleDay(DateTime(2026, 5, 4));
      await stack.until(() => stack.entry('server-1') == null);
      stack.controller.moveDraft(
        DateTime(2026, 5, 4, 9),
        DateTime(2026, 5, 4, 10),
      );

      expect(await stack.controller.commitDraft(), isTrue);
      expect(stack.state.draft, isNull);
      expect(stack.entry('server-1')!.start, DateTime(2026, 5, 4, 9));
      await stack.drained();
      expect(stack.server.rows['server-1']!.start, DateTime(2026, 5, 4, 9));
    });

    test('can be deleted after the timeline has moved away from it', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      stack.controller.beginReshaping(stack.entry('server-1')!);
      stack.controller.setVisibleDay(DateTime(2026, 5, 4));
      await stack.until(() => stack.entry('server-1') == null);

      final removed = await stack.controller.deleteEntry('server-1');

      // Handed back, so that there is something to undo with.
      expect(removed?.description, 'Writing');
      expect(stack.state.draft, isNull);
      await stack.drained();
      expect(stack.server.rows, isEmpty);
    });

    test('only sends what was changed on it', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      stack.controller.beginReshaping(stack.entry('server-1')!);
      // Tagged and renamed in the browser while the block was in hand.
      stack.server.put(
        _writing.copyWith(description: 'Chapter two', personIds: ['mira']),
      );
      stack.controller.moveDraft(
        _writing.start,
        _writing.end!.add(const Duration(minutes: 30)),
      );
      await stack.controller.commitDraft();
      await stack.drained();

      final saved = stack.server.rows['server-1']!;
      expect(saved.end, DateTime(2026, 8, 27, 10, 30));
      expect(saved.personIds, ['mira']);
      expect(saved.description, 'Chapter two');
    });

    test('writes nothing when nothing was changed', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      stack.controller.beginReshaping(stack.entry('server-1')!);
      expect(await stack.controller.commitDraft(), isTrue);
      await stack.drained();

      expect(stack.state.draft, isNull);
      expect(stack.server.updates, isEmpty);
    });

    test('a failure keeps the rows that arrived meanwhile', () async {
      final repository = _SlowReads()..holdWrite = Completer();
      final container = await _open(repository);
      final controller = container.read(timelineControllerProvider.notifier);

      controller.beginDraft(_from, _to);
      repository.failWrites = true;
      final saving = controller.commitDraft();
      container.read(timelineControllerProvider.notifier).state = container
          .read(timelineControllerProvider)
          .copyWith(entries: [_writing]);
      repository.holdWrite!.complete();

      expect(await saving, isFalse);
      expect(_ids(container), ['server-1']);
    });

    test('follows a category the server renamed under it', () async {
      final stack = await TimelineStack.open();
      stack.server.offline = true;
      final invented = await stack.controller.addCategory('Admin');
      stack.controller
        ..beginDraft(_from, _to)
        ..categoriseDraft(invented!.id);
      stack.server
        ..putCategory('server-admin', 'Admin')
        ..offline = false;
      await stack.drained();

      expect(
        stack.state.categoryById(stack.state.draft!.categoryId)?.name,
        'Admin',
      );
    });
  });

  test('an edit to a block that has gone says so', () async {
    final stack = await TimelineStack.open();
    final kept = await stack.controller.editEntry(
      'gone',
      const EntryPatch(description: 'Anything'),
    );

    expect(kept, isFalse);
    expect(stack.state.error, isNotNull);
  });

  test('writes already waiting are counted from the first frame', () async {
    final container = ProviderContainer(
      overrides: [
        todayRepositoryProvider.overrideWithValue(
          FakeTimelineRepository(today: fixedNow),
        ),
        syncEngineProvider.overrideWith(_BusyEngine.new),
        currentTimeProvider.overrideWithValue(fixedNow),
      ],
    );
    addTearDown(container.dispose);
    container
      ..read(syncEngineProvider)
      ..listen(timelineControllerProvider, (_, _) {});

    final state = container.read(timelineControllerProvider);
    expect(state.pendingWrites, 2);
    expect(state.discarded, hasLength(1));
  });

  test('scrolling offline does not claim to be online in passing', () async {
    final stack = await TimelineStack.open();
    stack.server.offline = true;
    await stack.controller.refresh();
    expect(stack.state.isOffline, isTrue);

    stack.states.clear();
    stack.controller.setVisibleDay(DateTime(2026, 5, 4));
    await stack.until(() => stack.state.windowTo.isBefore(_from));
    await stack.until(() => !stack.state.isRefreshing);

    expect(stack.states.map((state) => state.isOffline).toSet(), {true});
  });

  test(
    'a sync round does not call the timeline back to where it was',
    () async {
      final repository = _SlowReads();
      final container = await _open(repository);
      final controller = container.read(timelineControllerProvider.notifier);
      controller.setVisibleDay(DateTime(2026, 5, 4));

      // Before the scroll has settled, something finishes sending.
      await controller.refresh();

      final state = container.read(timelineControllerProvider);
      expect(state.windowFrom.isBefore(DateTime(2026, 5, 4)), isTrue);
      expect(state.windowTo.isAfter(DateTime(2026, 5, 4)), isTrue);
    },
  );
}

List<String> _ids(ProviderContainer container) => [
  for (final entry in container.read(timelineControllerProvider).entries)
    entry.id,
];

Future<ProviderContainer> _open(TodayRepository repository) async {
  final container = ProviderContainer(
    overrides: [
      todayRepositoryProvider.overrideWithValue(repository),
      outboxProvider.overrideWithValue(const NullOutbox()),
      discardLogProvider.overrideWithValue(const NullDiscardLog()),
      currentTimeProvider.overrideWithValue(fixedNow),
    ],
  );
  addTearDown(container.dispose);
  container.listen(timelineControllerProvider, (_, _) {});
  for (var turn = 0; turn < 50; turn++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(container.read(timelineControllerProvider).isLoading, isFalse);
  return container;
}

/// Reads that have already looked, but have not answered yet, and writes that
/// take their time.
class _SlowReads extends FakeTimelineRepository {
  _SlowReads() : super(today: fixedNow);

  Completer<void>? hold;
  Completer<void> reading = Completer();
  Completer<void>? holdWrite;
  bool failWrites = false;

  void release() {
    final held = hold!;
    hold = null;
    held.complete();
  }

  @override
  Future<TimelineWindow> loadWindow(DateTime from, DateTime to) async {
    final window = await super.loadWindow(from, to);
    final held = hold;
    if (held != null) {
      if (!reading.isCompleted) reading.complete();
      await held.future;
    }
    return window;
  }

  @override
  Future<TimeEntry> addEntry(NewTimeEntry draft) async {
    await holdWrite?.future;
    if (failWrites) throw StateError('disk full');
    return super.addEntry(draft);
  }

  @override
  Future<TimeEntry> updateEntry(TimeEntry entry, EntryPatch patch) async {
    await holdWrite?.future;
    return super.updateEntry(entry, patch);
  }
}

class _BusyEngine extends SyncEngine {
  @override
  SyncState build() => SyncState(
    pending: 2,
    discarded: [
      DiscardedWrite(
        description: 'Reading',
        reason: 'no',
        discardedAt: fixedNow,
      ),
    ],
  );
}
