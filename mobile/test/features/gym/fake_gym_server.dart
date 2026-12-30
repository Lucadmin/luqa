import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/network/luqa_api_client.dart';
import 'package:luqa/core/storage/luqa_store.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/auth/application/auth_controller.dart';
import 'package:luqa/features/gym/application/gym_overview_controller.dart';
import 'package:luqa/features/gym/application/gym_sync_engine.dart';
import 'package:luqa/features/gym/application/workout_controller.dart';
import 'package:luqa/features/gym/data/gym_local_store.dart';
import 'package:luqa/features/gym/data/gym_outbox.dart';
import 'package:luqa/features/gym/data/gym_providers.dart';
import 'package:luqa/features/gym/data/gym_repository.dart';
import 'package:luqa/features/gym/data/local_first_gym_repository.dart';
import 'package:luqa_api/api.dart' as api;

import '../../helpers/pump_luqa.dart';
import '../../helpers/test_store.dart';
import '../../helpers/transport_failures.dart';

/// The gym half of `/api/v1`, held in memory.
///
/// It keeps the parts of the real routes a client can get wrong: an exercise
/// needs an id or a name, an unknown gym refuses the whole save, a save
/// replaces every exercise, and every write moves `updatedAt`, which is what
/// the delta feed is ordered by. Requests arrive as the json the generated
/// client would actually have sent.
class FakeGymServer implements LuqaApi {
  bool offline = false;

  /// Turns the next request down for good.
  bool refuseNextWrite = false;

  final Map<String, api.GymSession> sessions = {};
  final Map<String, api.SyncExercise> exercises = {};
  final Map<String, api.GymLocation> locations = {};
  final Map<String, int> _changed = {};
  final Set<String> _deleted = {};
  int _tick = 0;
  int _minted = 0;

  final List<({String id, Map<String, Object?> body})> sessionPatches = [];

  /// Awaited after a session write has been applied, before it is answered.
  Future<void>? holdSessionWrite;

  /// Awaited after a delta has been read, before it is answered: a response
  /// that was true when the server wrote it and is late to arrive.
  Future<void>? holdSync;

  /// Drops the connection as soon as a merge has been answered.
  bool offlineAfterMerge = false;

  /// Moves the clock the server stamps rows with.
  DateTime clock = DateTime.utc(2026, 8, 27, 13);

  DateTime touch(String id) {
    _changed[id] = ++_tick;
    return clock.add(Duration(milliseconds: _tick));
  }

  void _reach() {
    if (offline) throw noSignal();
    if (refuseNextWrite) {
      refuseNextWrite = false;
      _refuse(422, 'invalid_input');
    }
  }

  Never _refuse(int status, String code) => throw api.ApiException(
    status,
    jsonEncode({
      'error': {'code': code, 'message': code},
    }),
  );

  static Map<String, Object?> _wire(Object request) =>
      jsonDecode(jsonEncode(request)) as Map<String, Object?>;

  static String _key(String name) =>
      name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  void seedExercise(String id, String name, {bool archived = false}) {
    exercises[id] = api.SyncExercise(
      id: id,
      name: name,
      notes: '',
      archived: archived,
    );
    touch(id);
  }

  void seedLocation(String id, String code, String name) {
    locations[id] = api.GymLocation(
      id: id,
      code: code,
      name: name,
      color: '#112233',
      order: locations.length,
      archived: false,
    );
    touch(id);
  }

  @override
  Future<api.GymSession> createGymSession(
    api.CreateGymSessionRequest request,
  ) async {
    _reach();
    final body = _wire(request);
    final id = body['id']! as String;
    final existing = sessions[id];
    if (existing != null) return existing;
    final locationId = body['locationId'] as String?;
    if (locationId != null && !locations.containsKey(locationId)) {
      _refuse(400, 'unknown_gym');
    }
    final at = touch(id);
    final session = sessions[id] = api.GymSession(
      id: id,
      date: body['date']! as String,
      locationId: locationId,
      notes: '',
      createdAt: at,
      updatedAt: at,
      endedAt: null,
    );
    await holdSessionWrite;
    return session;
  }

  @override
  Future<api.GymSession> updateGymSession(
    String id,
    api.UpdateGymSessionRequest request,
  ) async {
    _reach();
    final body = _wire(request);
    sessionPatches.add((id: id, body: body));
    final existing = sessions[id];
    if (existing == null) _refuse(404, 'not_found');

    final locationId = body.containsKey('locationId')
        ? body['locationId'] as String?
        : existing.locationId;
    if (locationId != null && !locations.containsKey(locationId)) {
      _refuse(400, 'unknown_gym');
    }

    var written = existing.exercises;
    if (body['exercises'] case final List<Object?> inputs) {
      written = [];
      for (final (index, raw) in inputs.indexed) {
        final input = raw! as Map<String, Object?>;
        final name = input['name'] as String?;
        var exerciseId = input['exerciseId'] as String?;
        if (exerciseId != null && exerciseId.isEmpty ||
            name != null && (name.trim().isEmpty || name.length > 80) ||
            exerciseId == null && name == null) {
          _refuse(400, 'invalid_input');
        }
        if (exerciseId != null && !exercises.containsKey(exerciseId)) {
          _refuse(400, 'unknown_exercise');
        }
        if (exerciseId == null) {
          for (final known in exercises.values) {
            if (_key(known.name) == _key(name!)) exerciseId = known.id;
          }
          if (exerciseId == null) {
            exerciseId = 'server-exercise-${++_minted}';
            seedExercise(exerciseId, name!.trim());
          }
        }
        final sets = [
          for (final set in input['sets']! as List<Object?>)
            api.GymSet.fromJson(set)!,
        ];
        if (sets.any((s) => (s.weight ?? 0) > 2000 || (s.reps ?? 0) > 1000)) {
          _refuse(400, 'invalid_input');
        }
        written.add(
          api.GymSessionExercise(
            id: 'server-row-${++_minted}',
            exerciseId: exerciseId,
            name: exercises[exerciseId]!.name,
            order: index,
            raw: '',
            notes: input['notes']! as String,
            sets: [
              for (final set in sets)
                if (set.weight != null || set.reps != null || set.note != null)
                  set,
            ],
          ),
        );
      }
    }

    final updated = sessions[id] = api.GymSession(
      id: id,
      date: body['date'] as String? ?? existing.date,
      locationId: locationId,
      notes: body['notes'] as String? ?? existing.notes,
      exercises: written,
      createdAt: existing.createdAt,
      updatedAt: touch(id),
      endedAt: body.containsKey('endedAt')
          ? switch (body['endedAt']) {
              final String at => DateTime.parse(at),
              _ => null,
            }
          : existing.endedAt,
    );
    await holdSessionWrite;
    return updated;
  }

  @override
  Future<void> deleteGymSession(String id) async {
    _reach();
    if (sessions.remove(id) == null) _refuse(404, 'not_found');
    _deleted.add(id);
    touch(id);
  }

  @override
  Future<api.GymLocation> createGymLocation(
    api.CreateGymLocationRequest request,
  ) async {
    _reach();
    for (final known in locations.values) {
      if (known.code == request.code || known.id == request.id.orElse(null)) {
        return known;
      }
    }
    final id = request.id.orElse(null)!;
    touch(id);
    return locations[id] = api.GymLocation(
      id: id,
      code: request.code,
      name: request.name,
      color: request.color.orElse(null) ?? '#000000',
      order: locations.length,
      archived: false,
    );
  }

  @override
  Future<api.GymLocation> updateGymLocation(
    String id,
    api.UpdateGymLocationRequest request,
  ) async {
    _reach();
    final existing = locations[id];
    if (existing == null) _refuse(404, 'not_found');
    final body = _wire(request);
    final code = body['code'] as String? ?? existing.code;
    // The unique key is not checked by the route, so it surfaces as a fault.
    if (locations.values.any((item) => item.id != id && item.code == code)) {
      _refuse(500, 'internal');
    }
    touch(id);
    return locations[id] = api.GymLocation(
      id: id,
      code: code,
      name: body['name'] as String? ?? existing.name,
      color: body['color'] as String? ?? existing.color,
      order: existing.order,
      archived: body['archived'] as bool? ?? existing.archived,
    );
  }

  api.GymExercise _exercise(String id) => api.GymExercise(
    id: id,
    name: exercises[id]!.name,
    notes: exercises[id]!.notes,
    archived: exercises[id]!.archived,
    sessionCount: 0,
    lastPerformed: null,
    lastRaw: null,
    lastLocationId: null,
  );

  @override
  Future<api.GymExerciseUpdateResponse> updateGymExercise(
    String id,
    api.UpdateGymExerciseRequest request,
  ) async {
    _reach();
    final existing = exercises[id];
    if (existing == null) _refuse(404, 'not_found');
    final body = _wire(request);
    exercises[id] = api.SyncExercise(
      id: id,
      name: body['name'] as String? ?? existing.name,
      notes: body['notes'] as String? ?? existing.notes,
      archived: body['archived'] as bool? ?? existing.archived,
    );
    // Only the exercise moves. The workouts holding it do not, so the delta
    // feed never sends them again.
    touch(id);
    return api.GymExerciseUpdateResponse(
      exercise: _exercise(id),
      mergedInto: null,
    );
  }

  @override
  Future<api.GymExercise> mergeGymExercise(
    String sourceExerciseId,
    String targetExerciseId,
  ) async {
    _reach();
    if (!exercises.containsKey(sourceExerciseId)) _refuse(404, 'not_found');
    for (final session in sessions.values.toList()) {
      if (!session.exercises.any((e) => e.exerciseId == sourceExerciseId)) {
        continue;
      }
      sessions[session.id] = api.GymSession(
        id: session.id,
        date: session.date,
        locationId: session.locationId,
        notes: session.notes,
        exercises: [
          for (final entry in session.exercises)
            api.GymSessionExercise(
              id: entry.id,
              exerciseId: targetExerciseId,
              name: exercises[targetExerciseId]!.name,
              order: entry.order,
              raw: entry.raw,
              notes: entry.notes,
              sets: entry.sets,
            ),
        ],
        createdAt: session.createdAt,
        updatedAt: touch(session.id),
        endedAt: session.endedAt,
      );
    }
    exercises.remove(sourceExerciseId);
    _deleted.add(sourceExerciseId);
    touch(sourceExerciseId);
    if (offlineAfterMerge) offline = true;
    return _exercise(targetExerciseId);
  }

  @override
  Future<api.SyncResponse> syncChanges({
    String? collections,
    int? limit,
    Map<String, String> cursors = const {},
  }) async {
    _reach();
    ({List<T> rows, List<String> deleted, api.Optional<String?> cursor})
    since<T>(String name, Map<String, T> rows, bool Function(String id) owns) {
      final after = int.parse(cursors[name] ?? '0');
      final ids = [
        for (final entry in _changed.entries)
          if (entry.value > after &&
              (rows.containsKey(entry.key) ||
                  _deleted.contains(entry.key) && owns(entry.key)))
            entry.key,
      ]..sort((a, b) => _changed[a]!.compareTo(_changed[b]!));
      return (
        rows: [
          for (final id in ids)
            if (rows[id] case final T row) row,
        ],
        deleted: [
          for (final id in ids)
            if (!rows.containsKey(id)) id,
        ],
        cursor: ids.isEmpty
            ? const api.Optional.absent()
            : api.Optional.present('${_changed[ids.last]}'),
      );
    }

    final gyms = since('gymLocations', locations, (_) => false);
    final lifts = since('exercises', exercises, (_) => true);
    final workouts = since('gymSessions', sessions, (_) => true);
    final response = api.SyncResponse(
      settings: api.SyncSettings(
        currency: 'EUR',
        dayStartHour: 4,
        weekStartsOn: 1,
      ),
      collections: api.SyncCollections(
        gymLocations: api.Optional.present(
          api.GymLocationDelta(
            rows: gyms.rows,
            deleted: gyms.deleted,
            cursor: gyms.cursor,
            hasMore: false,
          ),
        ),
        exercises: api.Optional.present(
          api.GymExerciseDelta(
            rows: lifts.rows,
            deleted: lifts.deleted,
            cursor: lifts.cursor,
            hasMore: false,
          ),
        ),
        gymSessions: api.Optional.present(
          api.GymSessionDelta(
            rows: workouts.rows,
            deleted: workouts.deleted,
            cursor: workouts.cursor,
            hasMore: false,
          ),
        ),
      ),
    );
    await holdSync;
    return response;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The whole gym stack minus the widget tree: the real controllers over the
/// real local-first repository, queue and database, with only the server
/// faked. The bugs worth having a test for live between these parts.
class GymStack {
  GymStack({FakeGymServer? server, LuqaStore? store, DateTime? now})
    : server = server ?? FakeGymServer(),
      store = store ?? openTestStore() {
    this.now = now ?? DateTime(2026, 8, 27, 15);
    local = GymLocalStore(namespace: 'user-a', store: this.store);
    container = ProviderContainer(
      overrides: [
        luqaApiProvider.overrideWithValue(this.server),
        gymLocalStoreProvider.overrideWithValue(local),
        gymOutboxProvider.overrideWithValue(
          SqliteGymOutbox(namespace: 'user-a', store: this.store),
        ),
        gymDiscardLogProvider.overrideWithValue(
          SqliteDiscardLog(key: 'gym', namespace: 'user-a', store: this.store),
        ),
        gymClockProvider.overrideWithValue(() => this.now),
        // The one the provider builds, on this stack's clock.
        gymRepositoryProvider.overrideWith(
          (ref) => LocalFirstGymRepository(
            store: local,
            sync: ref.watch(gymSyncServiceProvider)!,
            remote: ref.watch(remoteGymRepositoryProvider),
            queue: ref.watch(gymSyncEngineProvider.notifier),
            now: () => this.now,
          ),
        ),
        authControllerProvider.overrideWith(FixedAuthController.new),
      ],
    );
    // Disposing in the middle of a drain is its own problem: the shared queue
    // publishes state after its last write to disk without looking whether it
    // is still mounted. Not what any of these tests is about.
    addTearDown(() async {
      if (container.exists(gymSyncEngineProvider)) {
        for (
          var i = 0;
          i < 100 && container.read(gymSyncEngineProvider).isSyncing;
          i += 1
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }
      container.dispose();
    });
  }

  final FakeGymServer server;
  final LuqaStore store;
  late DateTime now;
  late final GymLocalStore local;
  late final ProviderContainer container;

  GymRepository get repository => container.read(gymRepositoryProvider);

  GymSyncEngine get engine => container.read(gymSyncEngineProvider.notifier);

  GymOverviewController get overview =>
      container.read(gymOverviewControllerProvider.notifier);

  GymOverviewState get overviewState =>
      container.read(gymOverviewControllerProvider);

  /// Opens the Gym tab and waits for a load of its own to finish. The
  /// controller starts one as it is built, which would overtake this one.
  Future<void> openTab() async {
    overview;
    await Future<void>.delayed(Duration.zero);
    await overview.load();
  }

  Future<void> pull() => container.read(gymSyncServiceProvider)!.pull();

  /// Opens a workout the way its screen does and waits for it to be on it.
  Future<WorkoutController> open(String id) async {
    final provider = workoutControllerProvider(id);
    addTearDown(container.listen(provider, (_, _) {}).close);
    final controller = container.read(provider.notifier);
    await until(() => !container.read(provider).isLoading);
    return controller;
  }

  WorkoutState workout(String id) =>
      container.read(workoutControllerProvider(id));
}

/// Waits for real asynchronous work rather than for a counted number of turns.
Future<void> until(bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i += 1) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue, reason: 'timed out waiting');
}
