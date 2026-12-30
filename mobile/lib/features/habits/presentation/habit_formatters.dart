import 'package:luqa/features/habits/domain/habit.dart';
import 'package:luqa/features/habits/domain/habit_day.dart';
import 'package:luqa/features/habits/domain/habit_schedule.dart';

/// "1h 25m", "45m", "2h" — a duration goal at rest.
String habitDuration(int seconds) {
  final total = seconds < 0 ? 0 : seconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  if (hours == 0 && minutes == 0) return total == 0 ? '0m' : '<1m';
  if (hours == 0) return '${minutes}m';
  if (minutes == 0) return '${hours}h';
  return '${hours}h ${minutes}m';
}

/// When a habit is due, or null when that is simply every day.
///
/// Said only where it tells one row from the next: "Every day" under each of
/// them is the same word a dozen times and no information.
String? habitScheduleLine(HabitDay day) {
  final habit = day.habit;
  final period = habit.goalType == HabitGoalType.time
      ? goalPeriodLabel(habit.goalPeriod)
      : '';
  final target = day.periodTarget;
  final schedule = target != null
      ? '${day.periodDone ?? 0}/$target ${quotaPeriodLabel(habit.scheduleType)}'
      : scheduleSummary(habit);
  final parts = [
    if (schedule != 'Every day') schedule,
    if (period.isNotEmpty) period,
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Time put in against the goal. Counts and tasks say theirs in the control.
String? habitTimeValue(HabitDay day, DateTime now) =>
    day.habit.goalType != HabitGoalType.time
    ? null
    : '${habitDuration(day.liveSeconds(now))} / '
          '${habitDuration(day.habit.targetSeconds)}';

/// Where the day has got to, as a screen reader would say it.
String habitProgressSpoken(HabitDay day, DateTime now) =>
    switch (day.habit.goalType) {
      HabitGoalType.task => day.done ? 'done' : 'not done',
      HabitGoalType.count => '${day.count} of ${day.habit.targetCount}',
      HabitGoalType.time =>
        '${habitDuration(day.liveSeconds(now))} of '
            '${habitDuration(day.habit.targetSeconds)}',
    };

/// What the check-in control does next, as a screen reader would say it.
String habitActionLabel(HabitDay day) => switch (day.habit.goalType) {
  HabitGoalType.task => day.done ? 'Mark not done' : 'Mark done',
  HabitGoalType.count => day.done ? 'Remove one' : 'Add one',
  HabitGoalType.time => day.isRunning ? 'Pause timer' : 'Start timer',
};
