import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/gym/application/gym_sync_engine.dart';
import 'package:luqa/features/gym/data/gym_outbox.dart';
import 'package:luqa/features/gym/data/gym_repository.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';
import 'package:luqa_api/api.dart' as api;

import 'fake_gym_server.dart';

GymSessionWrite _write({
  String? exerciseId = 'bench',
  String name = 'Bench press',
  List<GymSetWrite> sets = const [GymSetWrite(weight: 70, reps: 8)],
  String? locationId,
}) => GymSessionWrite(
  dateKey: '2026-08-27',
  locationId: locationId,
  notes: '',
  exercises: [
    GymExerciseWrite(exerciseId: exerciseId, name: name, sets: sets, notes: ''),
  ],
);

void main() {
  group('an exercise typed by name', () {
    test('keeps every set entered after its first save', () async {
      final stack = GymStack();
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      final workout = await stack.open(session.id);

      workout.addExercise(name: 'Zercher squat');
      await workout.flush();
      await stack.engine.sync();
      workout.updateSet(0, weight: '60', reps: '5');
      await workout.flush();
      await stack.engine.sync();

      final stored = stack.server.sessions[session.id]!.exercises.single;
      expect(stored.name, 'Zercher squat');
      expect(stored.sets.single.weight, 60);
      expect(stack.container.read(gymSyncEngineProvider).discarded, isEmpty);
    });

    test('is not sent with the blank id an older build queued', () {
      final queued =
          GymMutation.fromJson(
                SaveSession(
                  sessionId: 'w1',
                  write: _write(exerciseId: ''),
                  queuedAt: DateTime(2026),
                ).toJson(),
              )!
              as SaveSession;

      expect(queued.write.exercises.single.exerciseId, isNull);
    });

    test('is one exercise however often it is added', () async {
      final stack = GymStack();
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      final workout = await stack.open(session.id);

      workout
        ..addExercise(name: 'Zercher squat')
        ..addExercise(name: 'zercher  squat');

      expect(stack.workout(session.id).draft!.exercises, hasLength(1));
    });
  });

  group('a delta that crosses a write', () {
    /// A workout logged with no signal: a create and a save, both waiting.
    Future<String> loggedOffline(GymStack stack) async {
      stack.server
        ..seedExercise('bench', 'Bench press')
        ..offline = true;
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      await stack.repository.saveSession(session.id, _write());
      await stack.engine.sync();
      stack.server.offline = false;
      return session.id;
    }

    test('does not empty a workout whose sets are still queued', () async {
      final stack = GymStack();
      final id = await loggedOffline(stack);

      final createAnswered = Completer<void>();
      stack.server.holdSessionWrite = createAnswered.future;
      final draining = stack.engine.sync();
      await until(() => stack.server.sessions.containsKey(id));

      // The feed is read while the server only knows the empty workout.
      final deltaArrives = Completer<void>();
      stack.server.holdSync = deltaArrives.future;
      final pulling = stack.pull();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final saveAnswered = Completer<void>();
      stack.server.holdSessionWrite = saveAnswered.future;
      createAnswered.complete();
      await until(() => stack.server.sessionPatches.isNotEmpty);
      stack.server.holdSync = null;
      deltaArrives.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect((await stack.local.session(id))!.exercises, hasLength(1));

      saveAnswered.complete();
      await draining;
      await pulling;
      expect((await stack.local.session(id))!.exercises, hasLength(1));
    });

    test('does not put back what a finished save has replaced', () async {
      final stack = GymStack();
      final id = await loggedOffline(stack);
      await stack.engine.sync();
      await stack.pull();
      stack.server.offline = true;
      await stack.repository.saveSession(
        id,
        _write(sets: const [GymSetWrite(weight: 90, reps: 3)]),
      );
      await stack.engine.sync();
      stack.server.offline = false;
      stack.server.touch(id);

      final deltaArrives = Completer<void>();
      stack.server.holdSync = deltaArrives.future;
      final pulling = stack.pull();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await stack.engine.sync();
      expect(stack.engine.pending, isEmpty);
      deltaArrives.complete();
      await pulling;

      final kept = (await stack.local.session(id))!;
      expect(kept.exercises.single.sets.single.weight, 90);
    });

    test('two at once are applied in the order they were asked for', () async {
      final stack = GymStack();
      final id = await loggedOffline(stack);
      await stack.engine.sync();

      final slow = Completer<void>();
      stack.server.holdSync = slow.future;
      final first = stack.pull();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Edited in the browser between the two.
      final before = stack.server.sessions[id]!;
      stack.server.sessions[id] = api.GymSession(
        id: id,
        date: before.date,
        locationId: null,
        notes: 'from the browser',
        exercises: before.exercises,
        createdAt: before.createdAt,
        updatedAt: stack.server.touch(id),
        endedAt: null,
      );
      stack.server.holdSync = null;
      final second = stack.pull();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      slow.complete();
      await Future.wait([first, second]);

      expect((await stack.local.session(id))!.notes, 'from the browser');
    });
  });

  group('a gym the server knows under another id', () {
    Future<(GymStack, String, String)> trainingThere() async {
      final stack = GymStack();
      stack.server
        ..seedExercise('bench', 'Bench press')
        ..seedLocation('server-home', 'HOM', 'Home')
        ..offline = true;
      final gym = await stack.repository.createLocation(
        name: 'Home',
        code: 'HOM',
        colorValue: 0xFF112233,
      );
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: gym.id,
      );
      // Until nothing is in flight, so each test decides when it goes out.
      await stack.engine.sync();
      return (stack, gym.id, session.id);
    }

    test('does not cost an open workout its next save', () async {
      final (stack, _, id) = await trainingThere();
      final workout = await stack.open(id);
      stack.server.offline = false;
      await stack.engine.sync();

      workout.addExercise(name: 'Bench press');
      workout.updateSet(0, weight: '70', reps: '8');
      await workout.flush();
      await stack.engine.sync();

      expect(stack.server.sessions[id]!.exercises, hasLength(1));
      expect(stack.server.sessions[id]!.locationId, 'server-home');
      await until(() => stack.workout(id).location != null);
      expect(stack.workout(id).location!.name, 'Home');
    });

    test('does not block the queue once a pull has brought it', () async {
      final (stack, gymId, id) = await trainingThere();
      stack.server.offline = false;
      await stack.pull();
      expect(await stack.local.locations(), hasLength(2));

      await stack.engine.sync();

      expect(stack.engine.pending, isEmpty);
      final gyms = await stack.local.locations();
      expect(gyms.map((gym) => gym.id), ['server-home']);
      expect((await stack.local.session(id))!.locationId, 'server-home');
      expect(gymId, isNot('server-home'));
    });

    test('is still the gym an open screen edits', () async {
      final (stack, gymId, _) = await trainingThere();
      stack.server.offline = false;
      await stack.engine.sync();

      await stack.repository.updateLocation(id: gymId, name: 'Garage');
      await stack.engine.sync();

      expect((await stack.local.locations()).single.name, 'Garage');
      expect(stack.server.locations['server-home']!.name, 'Garage');
    });
  });

  group('gyms edited before they were ever sent', () {
    test('one archived offline arrives archived', () async {
      final stack = GymStack();
      stack.server.offline = true;
      final gym = await stack.repository.createLocation(
        name: 'Hotel',
        code: 'HTL',
        colorValue: 0xFF112233,
      );
      await stack.repository.updateLocation(id: gym.id, archived: true);
      stack.server.offline = false;
      await stack.engine.sync();
      await stack.pull();

      expect(stack.server.locations[gym.id]!.archived, isTrue);
      expect((await stack.local.locations()).single.archived, isTrue);
    });

    test('a rename survives a create whose answer was lost', () async {
      final stack = GymStack();
      stack.server.offline = true;
      final gym = await stack.repository.createLocation(
        name: 'Hotel',
        code: 'HTL',
        colorValue: 0xFF112233,
      );
      // It did land; only the answer never came back.
      stack.server.seedLocation(gym.id, 'HTL', 'Hotel');
      await stack.repository.updateLocation(id: gym.id, name: 'Hotel Adler');
      stack.server.offline = false;
      await stack.engine.sync();

      expect(stack.server.locations[gym.id]!.name, 'Hotel Adler');
    });

    test('adding an archived gym again brings it back', () async {
      final stack = GymStack();
      final gym = await stack.repository.createLocation(
        name: 'Hotel',
        code: 'HTL',
        colorValue: 0xFF112233,
      );
      await stack.repository.updateLocation(id: gym.id, archived: true);

      final again = await stack.repository.createLocation(
        name: 'Hotel',
        code: 'htl',
        colorValue: 0xFF112233,
      );

      expect(again.id, gym.id);
      expect(again.archived, isFalse);
      expect((await stack.local.locations()).single.archived, isFalse);
    });

    test('a code another gym holds is refused before it is queued', () async {
      final stack = GymStack();
      stack.server
        ..seedLocation('a', 'AAA', 'First')
        ..seedLocation('b', 'BBB', 'Second');
      await stack.openTab();

      // The server faults on this rather than refusing it, and a fault is
      // retried for ever with every workout waiting behind it.
      final saved = await stack.overview.updateLocation(id: 'b', code: 'AAA');

      expect(saved, isFalse);
      expect(stack.overviewState.error, contains('First'));
      expect(stack.engine.pending, isEmpty);
    });
  });

  group('writes to one workout made together', () {
    test('finishing does not undo the save beside it', () async {
      final stack = GymStack();
      stack.server.offline = true;
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );

      await Future.wait([
        stack.repository.saveSession(session.id, _write()),
        stack.repository.endSession(session.id, stack.now),
      ]);

      final stored = (await stack.local.session(session.id))!;
      expect(stored.exercises, hasLength(1));
      expect(stored.isFinished, isTrue);
    });

    test('a save beside a delete does not bring the workout back', () async {
      final stack = GymStack();
      stack.server.offline = true;
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );

      await Future.wait([
        stack.repository.saveSession(session.id, _write()),
        stack.repository.deleteSession(session.id),
      ]);
      expect(await stack.local.session(session.id), isNull);

      // Nor does one that only starts afterwards. The pair cancelled out, so
      // there is no queued delete left to recognise it by.
      await stack.repository.saveSession(session.id, _write());
      await stack.repository.endSession(session.id, stack.now);
      expect(await stack.local.session(session.id), isNull);
      expect(stack.engine.pending.whereType<SaveSession>(), isEmpty);
      expect(stack.engine.pending.whereType<EndSession>(), isEmpty);
    });

    test('one deleted while its create is in flight stays deleted', () async {
      final stack = GymStack();
      final answered = Completer<void>();
      stack.server.holdSessionWrite = answered.future;
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      await until(() => stack.server.sessions.isNotEmpty);

      await stack.repository.deleteSession(session.id);
      answered.complete();
      await stack.engine.sync();

      expect(stack.server.sessions, isEmpty);
    });

    test('deleting what another device deleted is not a lost write', () async {
      final stack = GymStack();
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      await stack.engine.sync();
      stack.server.sessions.remove(session.id);

      await stack.repository.deleteSession(session.id);
      await stack.engine.sync();

      expect(stack.engine.pending, isEmpty);
      expect(stack.container.read(gymSyncEngineProvider).discarded, isEmpty);
    });
  });

  group('a write the server refused', () {
    test('a refused delete brings the workout back', () async {
      final stack = GymStack();
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      await stack.engine.sync();
      await stack.pull();

      stack.server.refuseNextWrite = true;
      await stack.repository.deleteSession(session.id);
      await stack.engine.sync();
      await stack.pull();

      expect(
        stack.container.read(gymSyncEngineProvider).discarded,
        hasLength(1),
      );
      expect((await stack.local.overview()).sessions.single.id, session.id);
    });

    test('a refused save keeps the sets that were typed', () async {
      final stack = GymStack();
      stack.server.seedExercise('bench', 'Bench press');
      await stack.pull();
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      await stack.engine.sync();

      stack.server.refuseNextWrite = true;
      await stack.repository.saveSession(session.id, _write());
      await stack.engine.sync();
      await stack.pull();

      final kept = (await stack.local.session(session.id))!;
      expect(kept.exercises.single.sets.single.weight, 70);
    });
  });

  group('whether a workout is still going', () {
    test('is judged on its last edit, not on when it was listed', () async {
      final stack = GymStack();
      stack.server.offline = true;
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      await stack.openTab();

      // Picked up again in time, with no signal to refresh the list by.
      stack.now = stack.now.add(const Duration(hours: 4, minutes: 55));
      await stack.repository.saveSession(session.id, _write());
      stack.now = stack.now.add(const Duration(minutes: 6));
      await stack.overview.closeIdleSessions();

      expect((await stack.local.session(session.id))!.isFinished, isFalse);
      expect(stack.overviewState.currentSession(stack.now)?.id, session.id);
    });

    test('does not restart because it finally reached the server', () async {
      final stack = GymStack();
      stack.server.offline = true;
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      await stack.repository.saveSession(session.id, _write(exerciseId: null));
      final lastEdit = stack.now;

      // Next morning the phone has signal, and the server stamps the workout
      // with the moment it heard about it.
      stack.now = stack.now.add(const Duration(hours: 16));
      stack.server
        ..offline = false
        ..clock = stack.now.toUtc();
      await stack.engine.sync();
      await stack.openTab();

      expect(stack.overviewState.currentSession(stack.now), isNull);
      expect((await stack.local.session(session.id))!.endedAt, lastEdit);
    });
  });

  group('the overview', () {
    test('shows a finished workout as finished while the send hangs', () async {
      final stack = GymStack();
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      await stack.engine.sync();
      await stack.openTab();
      expect(stack.overviewState.currentSession(stack.now), isNotNull);

      final never = Completer<void>();
      stack.server.holdSessionWrite = never.future;
      await stack.repository.endSession(session.id, stack.now);
      final refreshing = stack.overview.refresh();
      await until(() => stack.overviewState.currentSession(stack.now) == null);

      never.complete();
      await refreshing;
    });

    test('reports what was lost before the tab was first opened', () async {
      final stack = GymStack();
      await SqliteDiscardLog(
        key: 'gym',
        namespace: 'user-a',
        store: stack.store,
      ).write([
        DiscardedWrite(
          description: "Tuesday's workout",
          reason: 'refused',
          discardedAt: DateTime(2026, 8, 25),
        ),
      ]);
      // The queue is restored as the app starts, long before this tab is.
      await stack.engine.ready;
      stack.overview;
      await until(() => !stack.overviewState.isLoading);

      expect(stack.overviewState.discarded, hasLength(1));
    });

    test('says so when an empty phone could not be filled', () async {
      final stack = GymStack();
      stack.server.offline = true;
      await stack.openTab();

      expect(stack.overviewState.error, isNotNull);
    });
  });

  group('renaming and merging', () {
    Future<(GymStack, String)> benched() async {
      final stack = GymStack();
      stack.server
        ..seedExercise('bench', 'Bench press')
        ..seedExercise('typo', 'Bnech press');
      await stack.pull();
      final session = await stack.repository.createSession(
        dateKey: '2026-08-27',
        locationId: null,
      );
      await stack.repository.saveSession(
        session.id,
        _write(exerciseId: 'typo', name: 'Bnech press'),
      );
      await stack.engine.sync();
      await stack.pull();
      return (stack, session.id);
    }

    test('a new name shows on workouts already logged', () async {
      final (stack, id) = await benched();

      await stack.repository.updateExercise(id: 'typo', name: 'Bankdrücken');
      await stack.engine.sync();
      await stack.pull();

      final session = await stack.repository.loadSession(id);
      expect(session.exercises.single.name, 'Bankdrücken');
    });

    test('a merge that landed is not reported as failed', () async {
      final (stack, id) = await benched();
      await stack.openTab();
      stack.server.offlineAfterMerge = true;

      final merged = await stack.overview.mergeExercise(
        sourceExerciseId: 'typo',
        targetExerciseId: 'bench',
      );

      expect(merged, isTrue);
      final overview = await stack.repository.loadOverview();
      expect(overview.exerciseById('typo'), isNull);
      expect(overview.exerciseById('bench')!.sessionCount, 1);
      final session = await stack.repository.loadSession(id);
      expect(session.exercises.single.exerciseId, 'bench');
      expect(session.exercises.single.name, 'Bench press');
    });
  });

  group('last time', () {
    Future<GymStack> withHistory() async {
      final stack = GymStack();
      stack.server.seedExercise('bench', 'Bench press');
      await stack.pull();
      stack.server.offline = true;
      final done = await stack.repository.createSession(
        dateKey: '2026-08-20',
        locationId: null,
      );
      await stack.repository.saveSession(
        done.id,
        GymSessionWrite(
          dateKey: '2026-08-20',
          locationId: null,
          notes: '',
          exercises: _write(
            sets: const [
              GymSetWrite(weight: 72.5, reps: 8),
              GymSetWrite(weight: 70, reps: 9),
              GymSetWrite(weight: null, reps: null),
            ],
          ).exercises,
        ),
      );
      return stack;
    }

    test('skips a workout the exercise was only put on', () async {
      final stack = await withHistory();
      for (final day in ['2026-08-24', '2026-08-27']) {
        stack.now = stack.now.add(const Duration(minutes: 1));
        final session = await stack.repository.createSession(
          dateKey: day,
          locationId: null,
        );
        await stack.repository.saveSession(
          session.id,
          GymSessionWrite(
            dateKey: day,
            locationId: null,
            notes: '',
            exercises: _write(
              sets: const [GymSetWrite(weight: null, reps: null)],
            ).exercises,
          ),
        );
      }

      final current = (await stack.repository.loadSessions()).sessions.first;
      final history = await stack.repository.loadExerciseHistory(
        'bench',
        beforeSessionId: current.id,
      );
      expect(history.lastPoint!.dateKey, '2026-08-20');

      // The one on the row for an exercise not started yet would otherwise be
      // the workout in front of the reader.
      final overview = await stack.repository.loadOverview();
      expect(overview.referenceFor('bench', null)!.dateKey, '2026-08-20');
    });

    test('reads the same before the server has written it', () async {
      final stack = await withHistory();

      final overview = await stack.repository.loadOverview();
      expect(overview.referenceFor('bench', null)!.raw, '72,5-8 70-9');
      expect(overview.sessions.single.exercises.single.sets, hasLength(2));
    });

    test('is the newest one however long the history', () async {
      final stack = GymStack();
      stack.server.seedExercise('bench', 'Bench press');
      await stack.pull();
      final start = DateTime(2020);
      await stack.local.applySessions([
        for (var index = 0; index < 401; index += 1)
          GymSession(
            id: 's$index',
            dateKey: gymDateKey(DateTime(2020, 1, 1 + index)),
            locationId: null,
            notes: '',
            createdAt: start.add(Duration(days: index)),
            updatedAt: start.add(Duration(days: index)),
            endedAt: start.add(Duration(days: index)),
            exercises: [
              GymSessionExercise(
                id: 'se$index',
                exerciseId: 'bench',
                name: 'Bench press',
                order: 0,
                raw: '',
                notes: '',
                sets: [GymSet(weight: 50.0 + index, reps: 5, note: null)],
              ),
            ],
          ),
      ], const []);

      final history = await stack.repository.loadExerciseHistory('bench');
      expect(history.points, hasLength(400));
      expect(history.lastPoint!.topWeight, 450);
      expect(history.points.first.topWeight, 51);
    });
  });
}
