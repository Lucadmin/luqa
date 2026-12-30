import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/money/application/money_sync_engine.dart';
import 'package:luqa/features/money/data/money_outbox.dart';
import 'package:luqa/features/money/data/money_providers.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/today/data/local_first_today_repository.dart';
import 'package:luqa/features/today/data/outbox.dart';
import 'package:luqa/features/today/data/timeline_sync_service.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:luqa/features/today/data/today_repository.dart';
import 'package:luqa/features/today/domain/category.dart';
import 'package:luqa/features/today/domain/time_entry.dart';

import '../../helpers/transport_failures.dart';
import 'timeline_server.dart';

final _writing = TimeEntry(
  id: 'server-1',
  description: 'Writing',
  categoryId: null,
  start: DateTime(2026, 8, 27, 9),
  end: DateTime(2026, 8, 27, 10),
);

/// Draws a block and returns the id it was given.
Future<String> _draw(TimelineStack stack, {String description = ''}) async {
  stack.controller.beginDraft(
    DateTime(2026, 8, 27, 14),
    DateTime(2026, 8, 27, 15),
  );
  stack.controller.describeDraft(description);
  final before = {for (final entry in stack.state.entries) entry.id};
  expect(await stack.controller.commitDraft(), isTrue);
  return stack.state.entries
      .firstWhere((entry) => !before.contains(entry.id))
      .id;
}

void main() {
  group('a write made while another is on the wire', () {
    test('stopping a timer whose start is still being sent', () async {
      final stack = await TimelineStack.open();
      stack.server.holdCreate = Completer();
      await stack.controller.startTimer(
        description: 'Thesis',
        at: DateTime(2026, 8, 27, 14),
      );
      await stack.until(() => stack.server.creates == 1);

      await stack.controller.stopTimer(at: DateTime(2026, 8, 27, 14, 30));
      stack.server.holdCreate!.complete();
      await stack.drained();

      expect(
        stack.server.rows.values.single.end,
        DateTime(2026, 8, 27, 14, 30),
        reason: 'the server must not be left with a running timer',
      );
      expect(stack.state.runningEntry, isNull);
    });

    test('deleting a block whose create is still being sent', () async {
      final stack = await TimelineStack.open();
      stack.server.holdCreate = Completer();
      final id = await _draw(stack, description: 'Oops');
      await stack.until(() => stack.server.creates == 1);

      await stack.controller.deleteEntry(id);
      stack.server.holdCreate!.complete();
      await stack.drained();

      expect(stack.server.rows, isEmpty);
      expect(stack.entry(id), isNull, reason: 'it must not come back');
    });

    test('a row stays ahead of the server until its last edit lands', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      stack.server.holdUpdate = Completer();
      await stack.controller.editEntry(
        'server-1',
        const EntryPatch(description: 'First'),
      );
      await stack.until(() => stack.server.updates.length == 1);
      final second = stack.server.holdUpdate!;
      stack.server.holdUpdate = Completer();
      await stack.controller.editEntry(
        'server-1',
        const EntryPatch(description: 'Second'),
      );
      second.complete();
      await stack.until(() => stack.server.updates.length == 2);

      expect(
        (await stack.local.entryById('server-1'))!.pendingSync,
        isTrue,
        reason: 'a pull now would paint the older edit over the newer one',
      );
      stack.server.holdUpdate!.complete();
      await stack.drained();
      expect(stack.server.rows['server-1']!.description, 'Second');
      expect(stack.entry('server-1')!.pendingSync, isFalse);
    });
  });

  group('a create whose answer was lost', () {
    test('still carries the edit made after it', () async {
      final stack = await TimelineStack.open();
      stack.server.loseCreateResponse = true;
      final id = await _draw(stack, description: 'Reading');
      await stack.until(() => stack.server.creates == 1);
      stack.server.offline = true;
      await stack.engine.sync();

      await stack.controller.editEntry(
        id,
        const EntryPatch(description: 'Reading Kafka', personIds: ['mira']),
      );
      stack.server.offline = false;
      await stack.drained();

      expect(stack.server.rows[id]!.description, 'Reading Kafka');
      expect(stack.server.rows[id]!.personIds, ['mira']);
      expect(stack.entry(id)!.description, 'Reading Kafka');
    });

    test('is still deleted when the block is', () async {
      final stack = await TimelineStack.open();
      stack.server.loseCreateResponse = true;
      final id = await _draw(stack, description: 'Reading');
      await stack.until(() => stack.server.creates == 1);

      await stack.controller.deleteEntry(id);
      await stack.drained();

      expect(stack.server.rows, isEmpty);
      expect(stack.entry(id), isNull);
    });

    test('carries an edit made after a relaunch', () async {
      final first = await TimelineStack.open();
      first.server.holdCreate = Completer();
      final id = await _draw(first, description: 'Reading');
      await first.until(() => first.server.creates == 1);
      // Killed with the request in the air: it landed, nobody heard.
      first.close();
      first.server
        ..holdCreate = null
        ..offline = true;

      final second = await TimelineStack.open(
        server: first.server,
        store: first.store,
      );
      await second.controller.editEntry(
        id,
        const EntryPatch(description: 'Reading Kafka'),
      );
      second.server.offline = false;
      await second.drained();

      expect(second.server.rows[id]!.description, 'Reading Kafka');
    });
  });

  group('a write the server refuses', () {
    test('gives an edited row back to the server', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      stack.server.refuseUpdates = true;
      await stack.controller.editEntry(
        'server-1',
        const EntryPatch(description: 'Never'),
      );
      await stack.drained();
      await stack.until(() => stack.entry('server-1') != null);

      expect(stack.state.discarded, hasLength(1));
      expect(stack.entry('server-1')!.description, 'Writing');
      expect(stack.entry('server-1')!.pendingSync, isFalse);
    });

    test('takes an edited row away when the server no longer has it', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      stack.server.offline = true;
      await stack.controller.editEntry(
        'server-1',
        const EntryPatch(description: 'Too late'),
      );
      stack.server
        ..remove('server-1')
        ..offline = false;
      await stack.drained();

      expect(stack.entry('server-1'), isNull);
    });

    test('leaves no ghost of a block that was never kept', () async {
      final stack = await TimelineStack.open();
      stack.server.refuseCreates = true;
      final id = await _draw(stack, description: 'Never');
      await stack.drained();

      expect(stack.state.discarded, hasLength(1));
      expect(await stack.local.entryById(id), isNull);
      expect(stack.entry(id), isNull);
    });

    test('a delete of something already gone is not a lost change', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      stack.server.remove('server-1');
      await stack.controller.deleteEntry('server-1');
      await stack.drained();

      expect(stack.state.discarded, isEmpty);
      expect(stack.entry('server-1'), isNull);
    });

    test('a refused category does not take its blocks with it', () async {
      final stack = await TimelineStack.open();
      stack.server.offline = true;
      final category = await stack.controller.addCategory('x' * 70);
      stack.controller
        ..beginDraft(DateTime(2026, 8, 27, 14), DateTime(2026, 8, 27, 15))
        ..describeDraft('Invoices')
        ..categoriseDraft(category!.id);
      await stack.controller.commitDraft();
      stack.server.offline = false;
      await stack.drained();

      expect(stack.server.rows.values.single.description, 'Invoices');
      expect(stack.server.rows.values.single.categoryId, isNull);
      expect(stack.state.discarded, hasLength(1));
      expect(stack.state.categories, isEmpty);
    });
  });

  group('a delta that was asked for before a write landed', () {
    test('does not bring a deleted block back', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      final late = stack.server.holdPull = Completer();
      // Something else changed, so the row is in the page that is on its way.
      stack.server.put(_writing.copyWith(description: 'Writing more'));
      final asked = stack.server.pulls;
      unawaited(stack.controller.refresh());
      await stack.until(() => stack.server.pulls > asked);

      stack.server.holdPull = Completer();
      await stack.controller.deleteEntry('server-1');
      await stack.until(() => stack.server.tombstones.contains('server-1'));
      await stack.engine.sync();
      late.complete();
      // The follow-up pull never answers, so nothing papers over the first.
      await stack.until(() => stack.server.pulls > asked + 1);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(await stack.local.entryById('server-1'), isNull);
    });

    test('does not paint an older version over a newer one', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      final late = stack.server.holdPull = Completer();
      stack.server.put(_writing.copyWith(description: 'Writing more'));
      final asked = stack.server.pulls;
      unawaited(stack.controller.refresh());
      await stack.until(() => stack.server.pulls > asked);

      stack.server.holdPull = Completer();
      await stack.controller.editEntry(
        'server-1',
        const EntryPatch(description: 'Mine'),
      );
      await stack.until(() => stack.server.updates.isNotEmpty);
      await stack.engine.sync();
      late.complete();
      await stack.until(() => stack.server.pulls > asked + 1);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect((await stack.local.entryById('server-1'))!.description, 'Mine');
    });
  });

  group('categories the server knows by another id', () {
    test('do not jam the queue when both ids are on the device', () async {
      final stack = await TimelineStack.open();
      stack.server.offline = true;
      final invented = await stack.controller.addCategory('Admin');
      stack.controller
        ..beginDraft(DateTime(2026, 8, 27, 14), DateTime(2026, 8, 27, 15))
        ..categoriseDraft(invented!.id);
      await stack.controller.commitDraft();
      // Made in the browser meanwhile, and pulled before the queue moved.
      stack.server.putCategory('server-admin', 'Admin');
      await stack.local.applyCategories([
        const Category(id: 'server-admin', name: 'Admin', colorValue: 1),
      ], const []);
      stack.server.offline = false;
      await stack.engine.sync();

      expect(stack.engine.pending, isEmpty);
      expect(stack.server.rows.values.single.categoryId, 'server-admin');
      expect((await stack.local.categories()).map((value) => value.id), [
        'server-admin',
      ]);
    });

    test('are resolved again at the moment of sending', () async {
      final stack = await TimelineStack.open();
      stack.server.putCategory('server-admin', 'Admin');
      await stack.local.remapCategory('invented', 'server-admin');
      // Queued a moment after the rename swept the queue.
      await stack.engine.enqueue(
        CreateEntry(
          entry: _writing.copyWith(categoryId: 'invented'),
          queuedAt: DateTime(2026, 8, 27),
        ),
      );
      await stack.engine.sync();

      expect(stack.state.discarded, isEmpty);
      expect(stack.server.rows['server-1']!.categoryId, 'server-admin');
    });

    test('survive an edit made from a screen that has not repainted', () async {
      final stack = await TimelineStack.open(seed: [_writing]);
      final stale = _writing.copyWith(categoryId: 'invented');
      await stack.local.putEntry(stale, pending: false);
      await stack.local.remapCategory('invented', 'server-admin');
      stack.server.offline = true;

      final updated = await stack.container
          .read(todayRepositoryProvider)
          .updateEntry(stale, const EntryPatch(description: 'Edited'));

      expect(updated.categoryId, 'server-admin');
      expect(
        (await stack.local.entryById('server-1'))!.categoryId,
        'server-admin',
      );
    });
  });

  group('people this device has only just added', () {
    test('are sent before the block they are tagged on', () async {
      final stack = await _withNewPerson();
      stack.server.knownPeople = {};
      final people =
          stack.container.read(moneySyncEngineProvider.notifier)
              as _PeopleQueue;
      stack.controller
        ..beginDraft(DateTime(2026, 8, 27, 14), DateTime(2026, 8, 27, 15))
        ..tagDraft([_nora.id]);
      await stack.controller.commitDraft();
      await stack.engine.sync();

      // The server would have dropped the tag without a word.
      expect(stack.server.creates, 0);
      expect(stack.engine.pending, hasLength(1));

      people.reachable = true;
      stack.server.knownPeople = {_nora.id};
      await people.sync();
      await stack.drained();

      expect(stack.server.rows.values.single.personIds, [_nora.id]);
      expect(stack.state.entries.single.personIds, [_nora.id]);
    });

    test('are tagged under the id the server gave them', () async {
      final stack = await TimelineStack.open();
      stack.server.knownPeople = {'server-nora'};
      await stack.store.recordRemap(
        namespace: 'user-a',
        kind: 'person',
        from: 'nora',
        to: 'server-nora',
      );
      stack.controller
        ..beginDraft(DateTime(2026, 8, 27, 14), DateTime(2026, 8, 27, 15))
        ..tagDraft(['nora']);
      await stack.controller.commitDraft();
      await stack.engine.sync();

      expect(stack.server.rows.values.single.personIds, ['server-nora']);
    });
  });

  test(
    'a write that lands before its row is written is not left pending',
    () async {
      final stack = await TimelineStack.open();
      final repository = LocalFirstTodayRepository(
        store: stack.local,
        sync: TimelineSyncService(client: stack.server, store: stack.local),
        queue: _InstantQueue(),
      );
      final entry = await repository.addEntry(
        NewTimeEntry(
          description: 'Reading',
          categoryId: null,
          start: DateTime(2026, 8, 27, 14),
          end: DateTime(2026, 8, 27, 15),
        ),
      );

      expect((await stack.local.entryById(entry.id))!.pendingSync, isFalse);
    },
  );

  test('one unreadable queued write does not take the others with it', () {
    expect(
      TimelineMutation.fromJson({
        'op': 'createEntry',
        'queuedAt': '2026-08-27T10:00:00Z',
        'entry': <String, Object?>{'id': 'half-written'},
      }),
      isNull,
    );
  });
}

const _nora = Person(
  // As long as a real one: the queue recognises ids by their length.
  id: '01K3NORA000000000000000000',
  name: 'Nora',
  colorValue: 1,
  emoji: null,
  defaultPercent: null,
  order: 0,
  archived: false,
);

/// A timeline on a phone that added Nora a moment ago and has not been able to
/// send her yet.
Future<TimelineStack> _withNewPerson() async {
  final stack = await TimelineStack.open(
    overrides: [
      moneySyncEngineProvider.overrideWith(_PeopleQueue.new),
      moneyOutboxProvider.overrideWithValue(const NullOutbox()),
      moneyDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
    ],
  );
  await stack.container
      .read(moneySyncEngineProvider.notifier)
      .enqueue(CreatePerson(person: _nora, queuedAt: DateTime(2026, 8, 27)));
  return stack;
}

/// The queue person writes ride in, with a line of its own to the server.
class _PeopleQueue extends MoneySyncEngine {
  bool reachable = false;

  @override
  Future<void> send(MoneyMutation mutation) async {
    if (!reachable) throw noSignal();
  }
}

/// A drain already running can send a write, and hear back, before the
/// repository that queued it has finished writing the row.
class _InstantQueue implements MutationQueue<TimelineMutation> {
  @override
  Future<void> get ready async {}

  @override
  List<TimelineMutation> get pending => const [];

  @override
  Future<void> enqueue(
    TimelineMutation mutation, {
    bool sendNow = true,
  }) async {}

  @override
  Future<void> sync() async {}
}
