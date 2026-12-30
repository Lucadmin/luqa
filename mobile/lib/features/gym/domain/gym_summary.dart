import 'package:luqa/features/gym/domain/gym_models.dart';

/// Read-only answers about what is already loaded. Nothing here is stored or
/// sent, and nothing has a twin on the server.

/// The set worth naming when only one fits: the heaviest, then the one with
/// the most reps. Null when nothing was performed.
GymSet? topSet(List<GymSet> sets) {
  GymSet? best;
  for (final set in sets) {
    if (!set.isPerformed) continue;
    if (best == null) {
      best = set;
      continue;
    }
    final byWeight = (set.weight ?? 0).compareTo(best.weight ?? 0);
    if (byWeight > 0 || byWeight == 0 && (set.reps ?? 0) > (best.reps ?? 0)) {
      best = set;
    }
  }
  return best;
}

/// How many workouts had something lifted in them over the last [days] days,
/// today included.
///
/// Null when the answer is not known: the overview holds only the newest
/// workouts, and if even the oldest of those is inside the window there may be
/// more behind it. A count that could be short is not shown at all.
int? recentWorkoutCount(GymOverview overview, DateTime now, {int days = 28}) {
  final first = gymDateKey(DateTime(now.year, now.month, now.day - days + 1));
  final inside = overview.sessions.where(
    (session) => session.dateKey.compareTo(first) >= 0,
  );
  if (overview.totalSessions > overview.sessions.length &&
      inside.length == overview.sessions.length) {
    return null;
  }
  return inside.where((session) => session.completedSetCount > 0).length;
}

/// An exercise with the last time it was done, whichever gym that was.
typedef RecentExercise = ({
  GymExercise exercise,
  GymExerciseReference? reference,
  String dateKey,
});

/// The library's exercises that have been trained, most recently first. Those
/// last done on the same day keep the order that workout had them in.
List<RecentExercise> recentExercises(GymOverview overview, {int limit = 4}) {
  final latest = <String, GymExerciseReference>{};
  for (final reference in overview.recentReferences) {
    final held = latest[reference.exerciseId];
    if (held == null || reference.dateKey.compareTo(held.dateKey) > 0) {
      latest[reference.exerciseId] = reference;
    }
  }
  // Sessions are newest first, so the first place an exercise turns up on a
  // day is where it stood in the last workout of that day.
  final places = <String, int>{};
  var place = 0;
  for (final session in overview.sessions) {
    for (final exercise in session.exercises) {
      places.putIfAbsent(
        '${session.dateKey}:${exercise.exerciseId}',
        () => place++,
      );
    }
  }
  int placeOf(RecentExercise item) =>
      places['${item.dateKey}:${item.exercise.id}'] ?? place;
  final used = <RecentExercise>[
    for (final exercise in overview.exercises)
      if (!exercise.archived)
        if (latest[exercise.id]?.dateKey ?? exercise.lastPerformed
            case final dateKey?)
          (
            exercise: exercise,
            reference: latest[exercise.id],
            dateKey: dateKey,
          ),
  ];
  used.sort((left, right) {
    final byDate = right.dateKey.compareTo(left.dateKey);
    if (byDate != 0) return byDate;
    final byPlace = placeOf(left).compareTo(placeOf(right));
    return byPlace != 0
        ? byPlace
        : left.exercise.name.compareTo(right.exercise.name);
  });
  return used.take(limit).toList(growable: false);
}
