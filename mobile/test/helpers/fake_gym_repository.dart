import 'dart:async';

import 'package:luqa/features/gym/data/gym_repository.dart';
import 'package:luqa/features/gym/domain/gym_math.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';

class FakeGymRepository implements GymRepository {
  FakeGymRepository({required this.overview, required this.histories});

  factory FakeGymRepository.sample() {
    const luqaGym = GymLocation(
      id: 'luqa-gym',
      code: 'LQA',
      name: 'Luqa Gym',
      colorValue: 0xFFC2410C,
      order: 0,
      archived: false,
    );
    const mcFit = GymLocation(
      id: 'mcfit',
      code: 'MFM',
      name: 'McFit Mitte',
      colorValue: 0xFF0F766E,
      order: 1,
      archived: false,
    );
    const exercise = GymExercise(
      id: 'lat-pulldown',
      name: 'Lat pulldown',
      notes: '',
      archived: false,
      sessionCount: 5,
      lastPerformed: '2026-08-25',
      locationIds: ['luqa-gym', 'mcfit'],
    );
    const luqaSets = [
      GymSet(weight: 72.5, reps: 10, note: null),
      GymSet(weight: 72.5, reps: 9, note: null),
      GymSet(weight: 70, reps: 11, note: null),
    ];
    const mcFitSets = [
      GymSet(weight: 65, reps: 12, note: null),
      GymSet(weight: 65, reps: 10, note: null),
    ];
    final current = GymSession(
      id: 'current-workout',
      dateKey: '2026-08-27',
      locationId: luqaGym.id,
      notes: '',
      exercises: const [
        GymSessionExercise(
          id: 'current-lat',
          exerciseId: 'lat-pulldown',
          name: 'Lat pulldown',
          order: 0,
          raw: '',
          notes: '',
          sets: [],
        ),
      ],
      createdAt: DateTime(2026, 8, 27, 15),
      // Just touched, so this is the workout the Gym tab offers to continue.
      updatedAt: DateTime(2026, 8, 27, 15),
      endedAt: null,
    );
    final previous = GymSession(
      id: 'previous-workout',
      dateKey: '2026-08-25',
      locationId: luqaGym.id,
      notes: '',
      exercises: const [
        GymSessionExercise(
          id: 'previous-lat',
          exerciseId: 'lat-pulldown',
          name: 'Lat pulldown',
          order: 0,
          raw: '72.5-10 72.5-9 70-11',
          notes: '',
          sets: luqaSets,
        ),
      ],
      createdAt: DateTime(2026, 8, 25, 15),
      updatedAt: DateTime(2026, 8, 25, 16, 30),
      // Finished, so it is history rather than something to be closed again.
      endedAt: DateTime(2026, 8, 25, 16, 30),
    );
    return FakeGymRepository(
      overview: GymOverview(
        locations: const [luqaGym, mcFit],
        exercises: const [exercise],
        recentReferences: const [
          GymExerciseReference(
            exerciseId: 'lat-pulldown',
            sessionId: 'previous-workout',
            dateKey: '2026-08-25',
            locationId: 'luqa-gym',
            raw: '72.5-10 72.5-9 70-11',
            notes: '',
            sets: luqaSets,
          ),
          GymExerciseReference(
            exerciseId: 'lat-pulldown',
            sessionId: 'mcfit-workout',
            dateKey: '2026-08-20',
            locationId: 'mcfit',
            raw: '65-12 65-10',
            notes: '',
            sets: mcFitSets,
          ),
        ],
        sessions: [current, previous],
        totalSessions: 2,
      ),
      histories: {
        // What the exercise overview opens on: every gym, oldest first, with
        // the record marked where the Luqa session beat the McFit one.
        'lat-pulldown:all': GymExerciseHistory(
          exercise: exercise,
          points: const [
            GymExercisePoint(
              sessionId: 'mcfit-workout',
              dateKey: '2026-08-20',
              locationId: 'mcfit',
              raw: '65-12 65-10',
              notes: '',
              sets: mcFitSets,
              topWeight: 65,
              bestOneRepMax: 91,
              totalReps: 22,
              volume: 1430,
              isPersonalRecord: false,
            ),
            GymExercisePoint(
              sessionId: 'previous-workout',
              dateKey: '2026-08-25',
              locationId: 'luqa-gym',
              raw: '72.5-10 72.5-9 70-11',
              notes: '',
              sets: luqaSets,
              topWeight: 72.5,
              bestOneRepMax: 96.67,
              totalReps: 30,
              volume: 2165,
              isPersonalRecord: true,
            ),
          ],
          bestEver: 96.67,
          heaviest: 72.5,
        ),
        'lat-pulldown:luqa-gym': GymExerciseHistory(
          exercise: exercise,
          points: const [
            GymExercisePoint(
              sessionId: 'previous-workout',
              dateKey: '2026-08-25',
              locationId: 'luqa-gym',
              raw: '72.5-10 72.5-9 70-11',
              notes: '',
              sets: luqaSets,
              topWeight: 72.5,
              bestOneRepMax: 96.67,
              totalReps: 30,
              volume: 2165,
              isPersonalRecord: false,
            ),
          ],
          bestEver: 96.67,
          heaviest: 72.5,
        ),
        'lat-pulldown:mcfit': GymExerciseHistory(
          exercise: exercise,
          points: const [
            GymExercisePoint(
              sessionId: 'mcfit-workout',
              dateKey: '2026-08-20',
              locationId: 'mcfit',
              raw: '65-12 65-10',
              notes: '',
              sets: mcFitSets,
              topWeight: 65,
              bestOneRepMax: 91,
              totalReps: 22,
              volume: 1430,
              isPersonalRecord: false,
            ),
          ],
          bestEver: 91,
          heaviest: 65,
        ),
      },
    );
  }

  /// A realistic week for the rendered screens: several exercises a workout,
  /// sets already entered, last-time values to type over and enough history to
  /// draw a line through. [sample] stays as small as the other tests need it.
  factory FakeGymRepository.week({bool training = true}) {
    final base = FakeGymRepository.sample();
    final exercises = [
      _trained('lat-pulldown', 'Lat pulldown', '2026-08-25'),
      _trained('seated-row', 'Seated row', '2026-08-25'),
      _trained('chest-press', 'Chest press', '2026-08-25'),
      _trained('shoulder-press', 'Shoulder press', '2026-08-25'),
      _trained('curl', 'Biceps curl', '2026-08-25'),
      _trained('leg-press', 'Leg press', '2026-08-22'),
      _trained('rdl', 'Romanian deadlift', '2026-08-22'),
    ];

    final current = GymSession(
      id: 'current-workout',
      dateKey: '2026-08-27',
      locationId: 'luqa-gym',
      notes: '',
      exercises: [
        _done('lat-pulldown', 'Lat pulldown', const [
          (75, 10),
          (null, null),
          (null, null),
        ]),
        _done('seated-row', 'Seated row', const [(60, 10), (60, 9)]),
        _done('chest-press', 'Chest press', const []),
      ],
      createdAt: DateTime(2026, 8, 27, 14, 18),
      updatedAt: DateTime(2026, 8, 27, 15),
      endedAt: null,
    );
    final sessions = [
      _past('tue', 25, 'luqa-gym', [
        _done('lat-pulldown', 'Lat pulldown', const [
          (72.5, 10),
          (72.5, 9),
          (70, 11),
        ]),
        _done('seated-row', 'Seated row', const [(60, 10), (60, 10)]),
        _done('chest-press', 'Chest press', const [(52.5, 8), (50, 9)]),
        _done('shoulder-press', 'Shoulder press', const [(32.5, 10)]),
        _done('curl', 'Biceps curl', const [(15, 12)]),
      ]),
      _past('sat', 22, 'mcfit', [
        _done('leg-press', 'Leg press', const [(160, 10), (160, 8)]),
        _done('rdl', 'Romanian deadlift', const [(82.5, 8), (80, 8)]),
        _done('curl', 'Biceps curl', const [(14, 12)]),
      ]),
      _past('thu', 20, 'mcfit', [
        _done('lat-pulldown', 'Lat pulldown', const [(65, 12), (65, 10)]),
        _done('chest-press', 'Chest press', const [(45, 10)]),
      ]),
      for (final day in const [17, 13, 10, 6, 3])
        _past('aug-$day', day, 'luqa-gym', [
          _done('lat-pulldown', 'Lat pulldown', const [(67.5, 10)]),
          _done('seated-row', 'Seated row', const [(55, 10)]),
        ]),
    ];

    final references = <GymExerciseReference>[];
    final seen = <String>{};
    for (final session in sessions) {
      for (final exercise in session.exercises) {
        if (!seen.add('${exercise.exerciseId}:${session.locationId}')) continue;
        references.add(
          GymExerciseReference(
            exerciseId: exercise.exerciseId,
            sessionId: session.id,
            dateKey: session.dateKey,
            locationId: session.locationId,
            raw: exercise.raw,
            notes: '',
            sets: exercise.sets,
          ),
        );
      }
    }

    final luqa = [
      _point(3, 'luqa-gym', const [(65, 10), (65, 9)]),
      _point(10, 'luqa-gym', const [(67.5, 10), (65, 10)]),
      _point(17, 'luqa-gym', const [(70, 9), (67.5, 10)]),
      _point(25, 'luqa-gym', const [(72.5, 10), (72.5, 9), (70, 11)]),
    ];
    final mcFit = [
      _point(6, 'mcfit', const [(60, 10)]),
      _point(20, 'mcfit', const [(65, 12), (65, 10)]),
    ];
    GymExerciseHistory history(List<GymExercisePoint> points) =>
        GymExerciseHistory(
          exercise: exercises.first,
          points: points,
          bestEver: 96.67,
          heaviest: 72.5,
        );

    return FakeGymRepository(
      overview: base.overview.copyWith(
        exercises: exercises,
        recentReferences: references,
        sessions: [if (training) current, ...sessions],
        totalSessions: sessions.length + (training ? 1 : 0),
      ),
      histories: {
        'lat-pulldown:all': history(
          [...luqa, ...mcFit]..sort((a, b) => a.dateKey.compareTo(b.dateKey)),
        ),
        'lat-pulldown:luqa-gym': history(luqa),
        'lat-pulldown:mcfit': history(mcFit),
      },
    );
  }

  static GymExercise _trained(String id, String name, String last) =>
      GymExercise(
        id: id,
        name: name,
        notes: '',
        archived: false,
        sessionCount: 5,
        lastPerformed: last,
        locationIds: const ['luqa-gym', 'mcfit'],
      );

  static List<GymSet> _sets(List<(double?, int?)> values) => [
    for (final (weight, reps) in values)
      GymSet(weight: weight, reps: reps, note: null),
  ];

  static GymSessionExercise _done(
    String id,
    String name,
    List<(double?, int?)> values,
  ) => GymSessionExercise(
    id: 'entry-$id',
    exerciseId: id,
    name: name,
    order: 0,
    raw: formatSetLine(_sets(values)),
    notes: '',
    sets: _sets(values),
  );

  static GymSession _past(
    String id,
    int day,
    String locationId,
    List<GymSessionExercise> exercises,
  ) => GymSession(
    id: id,
    dateKey: '2026-08-${day.toString().padLeft(2, '0')}',
    locationId: locationId,
    notes: '',
    exercises: exercises,
    createdAt: DateTime(2026, 8, day, 15),
    updatedAt: DateTime(2026, 8, day, 16),
    endedAt: DateTime(2026, 8, day, 16),
  );

  static GymExercisePoint _point(
    int day,
    String locationId,
    List<(double?, int?)> values,
  ) {
    final sets = _sets(values);
    return GymExercisePoint(
      sessionId: 'point-$locationId-$day',
      dateKey: '2026-08-${day.toString().padLeft(2, '0')}',
      locationId: locationId,
      raw: formatSetLine(sets),
      notes: '',
      sets: sets,
      topWeight: topWeight(sets),
      bestOneRepMax: bestOneRepMax(sets),
      totalReps: totalReps(sets),
      volume: totalVolume(sets),
      isPersonalRecord: false,
    );
  }

  GymOverview overview;
  final Map<String, GymExerciseHistory> histories;
  final List<String> deletedSessionIds = [];
  final List<String> deletedExerciseIds = [];
  int saves = 0;
  Object? saveError;
  Object? locationError;
  Completer<void>? saveStarted;
  Future<void>? saveGate;
  final List<({String id, DateTime? endedAt})> endedSessions = [];
  Object? endError;

  @override
  Future<GymOverview> loadOverview({int limit = 30}) async => overview;

  @override
  Future<GymSession> loadSession(String id) async =>
      overview.sessions.firstWhere((session) => session.id == id);

  @override
  Future<GymSession> createSession({
    String? id,
    required String dateKey,
    required String? locationId,
  }) async {
    final session = GymSession(
      id: id ?? 'new-workout',
      dateKey: dateKey,
      locationId: locationId,
      notes: '',
      exercises: const [],
      createdAt: DateTime(2026, 8, 27, 16),
      updatedAt: DateTime(2026, 8, 27, 16),
      endedAt: null,
    );
    overview = overview.copyWith(
      sessions: [session, ...overview.sessions],
      totalSessions: overview.totalSessions + 1,
    );
    return session;
  }

  @override
  Future<GymSession> saveSession(String id, GymSessionWrite write) async {
    saves += 1;
    final started = saveStarted;
    if (started != null && !started.isCompleted) started.complete();
    final gate = saveGate;
    if (gate != null) await gate;
    final error = saveError;
    if (error != null) throw error;
    final session = GymSession(
      id: id,
      dateKey: write.dateKey,
      locationId: write.locationId,
      notes: write.notes,
      exercises: [
        for (var index = 0; index < write.exercises.length; index += 1)
          GymSessionExercise(
            id: 'saved-$index',
            exerciseId: write.exercises[index].exerciseId ?? 'created-$index',
            name: write.exercises[index].name,
            order: index,
            raw: '',
            notes: write.exercises[index].notes,
            sets: [
              for (final set in write.exercises[index].sets)
                if (set.weight != null || set.reps != null || set.note != null)
                  GymSet(weight: set.weight, reps: set.reps, note: set.note),
            ],
          ),
      ],
      createdAt: DateTime(2026, 8, 27, 15),
      updatedAt: DateTime(2026, 8, 27, 15),
      // Saving says nothing about whether the workout is over; only
      // [endSession] moves that.
      endedAt: overview.sessions
          .where((item) => item.id == id)
          .map((item) => item.endedAt)
          .firstOrNull,
    );
    overview = overview.copyWith(
      sessions: [session, ...overview.sessions.where((item) => item.id != id)],
    );
    return session;
  }

  @override
  Future<GymSession> endSession(String id, DateTime? endedAt) async {
    endedSessions.add((id: id, endedAt: endedAt));
    final error = endError;
    if (error != null) throw error;
    final existing = overview.sessions.firstWhere(
      (session) => session.id == id,
    );
    final ended = existing.copyWith(
      endedAt: endedAt,
      updatedAt: DateTime(2026, 8, 27, 15),
    );
    overview = overview.copyWith(
      sessions: [
        for (final session in overview.sessions)
          if (session.id == id) ended else session,
      ],
    );
    return ended;
  }

  @override
  Future<GymExerciseHistory> loadExerciseHistory(
    String exerciseId, {
    String? locationId,
    String? beforeSessionId,
  }) async {
    final key = '$exerciseId:${locationId ?? 'all'}';
    final direct = histories[key];
    if (direct != null) return direct;
    final exercise = overview.exerciseById(exerciseId)!;
    return GymExerciseHistory(
      exercise: exercise,
      points: const [],
      bestEver: null,
      heaviest: null,
    );
  }

  @override
  Future<void> deleteSession(String id) async {
    deletedSessionIds.add(id);
    final remaining = overview.sessions
        .where((session) => session.id != id)
        .toList(growable: false);
    overview = overview.copyWith(
      sessions: remaining,
      totalSessions:
          overview.totalSessions -
          (overview.sessions.length - remaining.length),
    );
  }

  @override
  Future<GymExerciseUpdate> updateExercise({
    required String id,
    String? name,
    String? notes,
    bool? archived,
  }) async {
    final existing = overview.exerciseById(id)!;
    final updated = GymExercise(
      id: existing.id,
      name: name ?? existing.name,
      notes: notes ?? existing.notes,
      archived: archived ?? existing.archived,
      sessionCount: existing.sessionCount,
      lastPerformed: existing.lastPerformed,
      locationIds: existing.locationIds,
    );
    overview = overview.copyWith(
      exercises: [
        for (final exercise in overview.exercises)
          if (exercise.id == id) updated else exercise,
      ],
    );
    return GymExerciseUpdate(exercise: updated, mergedInto: null);
  }

  @override
  Future<GymExerciseRemoval> deleteExercise(String id) async {
    final existing = overview.exerciseById(id)!;
    deletedExerciseIds.add(id);
    overview = overview.copyWith(
      exercises: overview.exercises
          .where((exercise) => exercise.id != id)
          .toList(growable: false),
    );
    return existing.sessionCount > 0
        ? const GymExerciseRemoval.archived()
        : const GymExerciseRemoval.deleted();
  }

  @override
  Future<GymExercise> mergeExercise({
    required String sourceExerciseId,
    required String targetExerciseId,
  }) async {
    final source = overview.exerciseById(sourceExerciseId)!;
    final oldTarget = overview.exerciseById(targetExerciseId)!;
    final target = GymExercise(
      id: oldTarget.id,
      name: oldTarget.name,
      notes: oldTarget.notes.isEmpty ? source.notes : oldTarget.notes,
      archived: false,
      sessionCount: oldTarget.sessionCount + source.sessionCount,
      lastPerformed:
          (oldTarget.lastPerformed ?? '').compareTo(
                source.lastPerformed ?? '',
              ) >=
              0
          ? oldTarget.lastPerformed
          : source.lastPerformed,
      locationIds: {...oldTarget.locationIds, ...source.locationIds}.toList(),
    );
    overview = applyExerciseMerge(
      overview,
      sourceExerciseId: sourceExerciseId,
      target: target,
    );
    return target;
  }

  @override
  Future<GymSessionPage> loadSessions({String? cursor, int limit = 20}) async =>
      GymSessionPage(sessions: overview.sessions, nextCursor: null);

  @override
  Future<GymLocation> createLocation({
    String? id,
    required String name,
    required String code,
    required int colorValue,
  }) async {
    final failure = locationError;
    if (failure != null) throw failure;
    final location = GymLocation(
      id: id ?? 'location-${overview.locations.length}',
      code: code,
      name: name,
      colorValue: colorValue,
      order: overview.locations.length,
      archived: false,
    );
    overview = overview.copyWith(locations: [...overview.locations, location]);
    return location;
  }

  @override
  Future<GymLocation> updateLocation({
    required String id,
    String? name,
    String? code,
    int? colorValue,
    bool? archived,
  }) async {
    final old = overview.locationById(id)!;
    final updated = GymLocation(
      id: old.id,
      code: code ?? old.code,
      name: name ?? old.name,
      colorValue: colorValue ?? old.colorValue,
      order: old.order,
      archived: archived ?? old.archived,
    );
    overview = overview.copyWith(
      locations: [
        for (final location in overview.locations)
          if (location.id == id) updated else location,
      ],
    );
    return updated;
  }
}
