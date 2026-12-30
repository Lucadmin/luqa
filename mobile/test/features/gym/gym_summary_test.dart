import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';
import 'package:luqa/features/gym/domain/gym_summary.dart';

GymSet _set(double? weight, int? reps) =>
    GymSet(weight: weight, reps: reps, note: null);

GymSession _session(String id, String dateKey, {List<GymSet>? sets}) =>
    GymSession(
      id: id,
      dateKey: dateKey,
      locationId: null,
      notes: '',
      exercises: [
        GymSessionExercise(
          id: 'entry-$id',
          exerciseId: 'press',
          name: 'Press',
          order: 0,
          raw: '',
          notes: '',
          sets: sets ?? [_set(40, 8)],
        ),
      ],
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      endedAt: null,
    );

GymExercise _exercise(String id, {String? last, bool archived = false}) =>
    GymExercise(
      id: id,
      name: id,
      notes: '',
      archived: archived,
      sessionCount: 0,
      lastPerformed: last,
      locationIds: const [],
    );

GymExerciseReference _reference(String id, String dateKey, String gym) =>
    GymExerciseReference(
      exerciseId: id,
      sessionId: '$id-$dateKey',
      dateKey: dateKey,
      locationId: gym,
      raw: '',
      notes: '',
      sets: [_set(10, 10)],
    );

GymOverview _overview({
  List<GymSession> sessions = const [],
  List<GymExercise> exercises = const [],
  List<GymExerciseReference> references = const [],
  int? total,
}) => GymOverview(
  locations: const [],
  exercises: exercises,
  recentReferences: references,
  sessions: sessions,
  totalSessions: total ?? sessions.length,
);

void main() {
  test('the top set is the heaviest, then the one with most reps', () {
    final top = topSet([_set(70, 11), _set(72.5, 9), _set(72.5, 10)])!;
    expect((top.weight, top.reps), (72.5, 10));
    expect(topSet([_set(null, 8), _set(null, 12)])!.reps, 12);
    expect(topSet([_set(null, null)]), isNull);
  });

  group('workouts in the last four weeks', () {
    final now = DateTime(2026, 8, 27, 15);

    test('counts the first day of the window and nothing before it', () {
      final overview = _overview(
        sessions: [
          _session('today', '2026-08-27'),
          _session('first', '2026-07-31'),
          _session('before', '2026-07-30'),
        ],
      );
      expect(recentWorkoutCount(overview, now), 2);
    });

    test('a workout with nothing lifted in it is not one', () {
      final overview = _overview(
        sessions: [
          _session('empty', '2026-08-27', sets: const []),
          _session('done', '2026-08-26'),
        ],
      );
      expect(recentWorkoutCount(overview, now), 1);
    });

    test('is not guessed when older workouts were not loaded', () {
      final overview = _overview(
        sessions: [_session('a', '2026-08-27')],
        total: 40,
      );
      expect(recentWorkoutCount(overview, now), isNull);
    });
  });

  test('a day\'s exercises stay in the order they were trained', () {
    final recent = recentExercises(
      _overview(
        sessions: [_session('a', '2026-08-25')],
        exercises: [
          _exercise('curl', last: '2026-08-25'),
          _exercise('press', last: '2026-08-25'),
        ],
      ),
    );
    expect(recent.map((item) => item.exercise.id), ['press', 'curl']);
  });

  test('recent exercises are newest first, at their latest gym', () {
    final recent = recentExercises(
      _overview(
        exercises: [
          _exercise('old', last: '2026-08-01'),
          _exercise('both', last: '2026-08-20'),
          _exercise('gone', last: '2026-08-26', archived: true),
          _exercise('never'),
        ],
        references: [
          _reference('both', '2026-08-10', 'a'),
          _reference('both', '2026-08-20', 'b'),
        ],
      ),
    );
    expect(recent.map((item) => item.exercise.id), ['both', 'old']);
    expect(recent.first.reference!.locationId, 'b');
    expect(recent.last.reference, isNull);
  });
}
