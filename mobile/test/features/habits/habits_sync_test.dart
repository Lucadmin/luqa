import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/network/luqa_api_client.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/habits/application/habits_controller.dart';
import 'package:luqa/features/habits/application/habits_sync_engine.dart';
import 'package:luqa/features/habits/data/habits_local_store.dart';
import 'package:luqa/features/habits/data/habits_outbox.dart';
import 'package:luqa/features/habits/data/habits_providers.dart';
import 'package:luqa/features/habits/data/habits_repository.dart';
import 'package:luqa/features/habits/data/habits_sync_service.dart';
import 'package:luqa/features/habits/data/local_first_habits_repository.dart';
import 'package:luqa/features/habits/domain/habit.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:luqa_api/api.dart' as api;

import '../../helpers/fake_habits_repository.dart';
import '../../helpers/test_store.dart';
import 'local_first_habits_test.dart' show draft;

const _today = '2026-08-27';

/// A sample whose log reads can be held open, the way a database read is while
/// somebody keeps tapping.
class _SlowRepository extends FakeHabitsRepository {
  _SlowRepository() : super(habits: _sample, logs: [_log('water', _today, 0)]);

  Completer<void>? gate;

  @override
  Future<List<HabitLog>> loadLogs({
    required String from,
    required String to,
  }) async {
    // Read first, answered later: what was on disk when the query ran.
    final rows = await super.loadLogs(from: from, to: to);
    final held = gate;
    gate = null;
    if (held != null) await held.future;
    return rows;
  }
}

/// The server, as far as the queue can tell: a create under an id it already
/// holds answers with the row it has.
class _Server extends FakeHabitsRepository {
  Completer<void>? createGate;
  Completer<void>? writeGate;
  var writes = 0;
  var failWritesAfter = 1000;
  var refuseWrites = false;

  @override
  Future<Habit> createHabit(HabitDraft draft, {String? id}) async {
    final held = createGate;
    createGate = null;
    if (held != null) await held.future;
    for (final habit in await loadHabits()) {
      if (habit.id == id) return habit;
    }
    return super.createHabit(draft, id: id);
  }

  @override
  Future<HabitLog> writeLog(HabitLog log) async {
    if (refuseWrites) throw api.ApiException(422, '{"error":{}}');
    if (++writes > failWritesAfter) throw const _Offline();
    final held = writeGate;
    writeGate = null;
    if (held != null) await held.future;
    return super.writeLog(log);
  }
}

class _Offline implements Exception {
  const _Offline();
}

class _SettingsApi implements LuqaApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #syncChanges) {
      return Future.value(
        api.SyncResponse(
          settings: api.SyncSettings(
            currency: 'EUR',
            dayStartHour: 5,
            weekStartsOn: 7,
          ),
          collections: api.SyncCollections(),
        ),
      );
    }
    throw const _Offline();
  }
}

final _sample = [
  for (final habit in [('water', 4), ('steps', 4)])
    draft(
      name: habit.$1,
      goalType: HabitGoalType.count,
      targetCount: habit.$2,
    ).toHabit(id: habit.$1, order: 0, createdAt: DateTime(2026)),
];

HabitLog _log(String habitId, String date, int count) => HabitLog(
  habitId: habitId,
  date: date,
  count: count,
  seconds: 0,
  runningSince: null,
  completedAt: null,
);

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

Future<(ProviderContainer, HabitsController)> _controller(
  HabitsRepository repository,
) async {
  final container = ProviderContainer.test(
    overrides: [
      habitsRepositoryProvider.overrideWithValue(repository),
      habitsOutboxProvider.overrideWithValue(const NullOutbox()),
      habitsDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
      timelineLocalStoreProvider.overrideWithValue(null),
      currentTimeProvider.overrideWithValue(DateTime(2026, 8, 27, 15)),
    ],
  );
  container.listen(habitsControllerProvider, (_, _) {});
  await _settle();
  return (container, container.read(habitsControllerProvider.notifier));
}

int _count(ProviderContainer container, String date) =>
    container
        .read(habitsControllerProvider)
        .facts
        .logFor('water', date)
        ?.count ??
    0;

/// The queue and the local rows as the app wires them, against [server].
(LocalFirstHabitsRepository, HabitsLocalStore, HabitsSyncEngine) _wired(
  _Server server,
) {
  final local = HabitsLocalStore(namespace: 'user-1', store: openTestStore());
  final container = ProviderContainer.test(
    overrides: [
      habitsOutboxProvider.overrideWithValue(const NullOutbox()),
      habitsDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
      remoteHabitsRepositoryProvider.overrideWithValue(server),
      habitsLocalStoreProvider.overrideWithValue(local),
    ],
  );
  final engine = container.read(habitsSyncEngineProvider.notifier);
  var minted = 0;
  return (
    LocalFirstHabitsRepository(
      store: local,
      sync: HabitsSyncService(client: _SettingsApi(), store: local),
      queue: engine,
      mintId: () => 'local-${++minted}',
    ),
    local,
    engine,
  );
}

void main() {
  test('taps made while the window is reloading are not undone', () async {
    final repository = _SlowRepository();
    final (container, controller) = await _controller(repository);

    final gate = repository.gate = Completer<void>();
    final refresh = controller.refresh();
    await _settle();
    await controller.increment('water', dateKey: _today);
    await controller.increment('water', dateKey: _today);
    gate.complete();
    await refresh;

    expect(_count(container, _today), 2);
    await controller.increment('water', dateKey: _today);
    expect(repository.written.last.count, 3);
  });

  test('selecting a day does not drop the reload that was under way', () async {
    final repository = _SlowRepository();
    final (container, controller) = await _controller(repository);

    // Another device's progress, arriving with a pull.
    await repository.writeLog(_log('water', _today, 3));
    final gate = repository.gate = Completer<void>();
    final refresh = controller.refresh();
    await _settle();
    await controller.selectDate('2026-08-26');
    gate.complete();
    await refresh;

    expect(_count(container, _today), 3);
  });

  test('a tap on a day outside the loaded window adds to its log', () async {
    final repository = _SlowRepository();
    await repository.writeLog(_log('water', '2026-05-10', 2));
    final (_, controller) = await _controller(repository);

    controller.viewStripDay(DateTime(2026, 5, 10));
    await Future.wait([
      controller.increment('water', dateKey: '2026-05-10'),
      controller.increment('water', dateKey: '2026-05-10'),
    ]);

    expect(repository.written.last.count, 4);
  });

  test(
    'adding to a habit already past its target takes nothing away',
    () async {
      final repository = _SlowRepository();
      await repository.writeLog(_log('water', _today, 7));
      final (container, controller) = await _controller(repository);

      await controller.increment('water', dateKey: _today);

      expect(_count(container, _today), 7);
    },
  );

  testWidgets('today moves on while the app stays open', (tester) async {
    var now = DateTime(2026, 8, 27, 23);
    final container = ProviderContainer(
      overrides: [
        habitsRepositoryProvider.overrideWithValue(_SlowRepository()),
        habitsOutboxProvider.overrideWithValue(const NullOutbox()),
        habitsDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
        timelineLocalStoreProvider.overrideWithValue(null),
        currentTimeProvider.overrideWithValue(now),
        habitsClockProvider.overrideWithValue(() => now),
      ],
    );
    container.listen(habitsControllerProvider, (_, _) {});
    HabitsState state() => container.read(habitsControllerProvider);
    Future<void> minute() async {
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
    }

    await minute();
    // Past midnight, short of three: still the same day.
    now = DateTime(2026, 8, 28, 2);
    await minute();
    expect(state().todayDate, _today);

    now = DateTime(2026, 8, 28, 3, 30);
    await minute();
    expect(state().todayDate, '2026-08-28');
    expect(state().selectedDate, '2026-08-28');

    // A day somebody chose to look at is left where it is.
    await container
        .read(habitsControllerProvider.notifier)
        .selectDate('2026-08-25');
    now = DateTime(2026, 8, 29, 4);
    await minute();
    expect(state().todayDate, '2026-08-29');
    expect(state().selectedDate, '2026-08-25');
    container.dispose();
  });

  test('a sent check-in does not unmark a newer one still queued', () async {
    final server = _Server()..failWritesAfter = 1;
    final (repository, local, _) = _wired(server);

    final gate = server.writeGate = Completer<void>();
    await repository.writeLog(_log('water', _today, 1));
    await _settle();
    await repository.writeLog(_log('water', _today, 2));
    gate.complete();
    await _settle();
    // A pull, answering with what the server last heard.
    await local.applyLogs([_log('water', _today, 1)]);

    expect((await local.log('water', _today))!.count, 2);
  });

  test('a habit archived while its create is sending stays archived', () async {
    final server = _Server();
    final (repository, _, _) = _wired(server);

    final gate = server.createGate = Completer<void>();
    final habit = await repository.createHabit(draft());
    await _settle();
    await repository.archiveHabit(habit.id);
    gate.complete();
    await _settle();

    expect((await server.loadHabits()).single.archived, isTrue);
  });

  test(
    'a rename made while the create is sending reaches the server',
    () async {
      final server = _Server();
      final (repository, _, _) = _wired(server);

      final gate = server.createGate = Completer<void>();
      final habit = await repository.createHabit(draft());
      await _settle();
      await repository.saveHabit(habit.copyWith(name: 'Read more'));
      gate.complete();
      await _settle();

      expect((await server.loadHabits()).single.name, 'Read more');
    },
  );

  test('archiving an unsent habit takes its check-ins with it', () {
    final habit = _sample.first;
    final at = DateTime(2026);
    var queue = <HabitMutation>[CreateHabit(habit: habit, queuedAt: at)];
    queue = foldHabits(
      queue,
      WriteHabitLog(log: _log(habit.id, _today, 1), queuedAt: at),
    );
    queue = foldHabits(
      queue,
      ArchiveHabit(habitId: habit.id, name: habit.name, queuedAt: at),
    );

    // Anything left would be refused and reported as lost progress.
    expect(queue, isEmpty);
  });

  test('a new order is sent after the habit it names is created', () {
    final at = DateTime(2026);
    var queue = <HabitMutation>[
      ReorderHabits(ids: const ['water'], queuedAt: at),
      CreateHabit(habit: _sample.last, queuedAt: at),
    ];
    queue = foldHabits(
      queue,
      ReorderHabits(ids: const ['steps', 'water'], queuedAt: at),
    );

    expect(queue.map((m) => m.runtimeType), [CreateHabit, ReorderHabits]);
  });

  test('a tap under an id the server replaced lands on the new one', () async {
    final server = _Server()..failWritesAfter = 0;
    final (repository, local, engine) = _wired(server);
    final habit = await repository.createHabit(draft());
    await _settle();
    await local.remapHabit(habit.id, 'server-1');

    // The screen has not been rebuilt yet and still holds the old id.
    await repository.writeLog(_log(habit.id, _today, 1));

    expect((await local.log('server-1', _today))?.count, 1);
    expect(
      engine.pending.whereType<WriteHabitLog>().single.log.habitId,
      'server-1',
    );
  });

  test("a refused check-in gives way to the server's", () async {
    final server = _Server();
    final (repository, local, engine) = _wired(server);
    final habit = await repository.createHabit(draft());
    await _settle();

    server.refuseWrites = true;
    await repository.writeLog(_log(habit.id, _today, 3));
    await engine.sync();
    await local.applyLogs([_log(habit.id, _today, 1)]);

    expect(engine.pending, isEmpty);
    expect((await local.log(habit.id, _today))!.count, 1);
  });

  test("the account's day start is remembered while offline", () async {
    final local = HabitsLocalStore(namespace: 'user-1', store: openTestStore());
    await HabitsSyncService(client: _SettingsApi(), store: local).pull();

    // A cold start with no signal: nothing has been pulled by this instance.
    final repository = LocalFirstHabitsRepository(
      store: local,
      sync: HabitsSyncService(client: _SettingsApi(), store: local),
      queue: _wired(_Server()).$3,
    );
    await repository.loadHabits();

    expect(repository.dayStartHour, 5);
    expect(repository.weekStartsOn, 7);
  });
}
