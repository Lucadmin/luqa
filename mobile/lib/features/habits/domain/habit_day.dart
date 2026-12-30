import 'package:luqa/features/habits/domain/habit.dart';
import 'package:luqa/features/habits/domain/habit_schedule.dart';

/// Everything a day's habits can be resolved from, already gathered.
///
/// The server works this out from the database. A phone works it out from the
/// rows it has already synced — the habits, their logs, and the time entries
/// behind any category-linked goal — which is what lets the strip on Today be
/// correct with no network at all.
///
/// The maps have to cover more than the day being asked about: a weekly quota
/// counts across its whole week, and a monthly TIME goal across its whole
/// month. Whoever builds this loads the widest period the habits need.
class HabitDayFacts {
  const HabitDayFacts({
    this.logs = const {},
    this.trackedSeconds = const {},
    this.runningCategories = const {},
    this.runningDays = const {},
  });

  /// Stored progress, keyed `habitId|dateKey`.
  final Map<String, HabitLog> logs;

  /// Seconds tracked on a category during a logical day, keyed
  /// `categoryId|dateKey`. Closed entries only; a running one is elapsed time,
  /// which is a different thing and is counted from [runningCategories].
  final Map<String, int> trackedSeconds;

  /// The category a timer is currently running against, and since when.
  final Map<String, DateTime> runningCategories;

  /// The logical day each of [runningCategories] was started on.
  ///
  /// A timer belongs to the day it was begun, the same as a closed block does.
  /// Without this every day looked at while one ran would show it running, and
  /// would finish along with today.
  final Map<String, String> runningDays;

  /// When the timer running on [categoryId] started, if it was started on a day
  /// inside [range].
  DateTime? runningIn(String categoryId, DateKeyRange range) {
    final day = runningDays[categoryId];
    if (day == null || !range.contains(day)) return null;
    return runningCategories[categoryId];
  }

  HabitLog? logFor(String habitId, String dateKey) => logs['$habitId|$dateKey'];

  int trackedOn(String categoryId, String dateKey) =>
      trackedSeconds['$categoryId|$dateKey'] ?? 0;
}

/// A habit, plus what has happened to it on one particular day.
class HabitDay {
  const HabitDay({
    required this.habit,
    required this.count,
    required this.seconds,
    required this.runningSince,
    required this.done,
    required this.periodDone,
    required this.periodTarget,
  });

  final Habit habit;

  /// Reps done (COUNT) or 0/1 (TASK).
  final int count;

  /// Seconds banked toward a TIME goal, excluding anything a running timer has
  /// accumulated since it started.
  final int seconds;

  /// When the timer behind this habit started, or null if none is running.
  final DateTime? runningSince;

  /// Whether the day's goal is met, counting the running timer.
  final bool done;

  /// For a quota schedule: days completed so far in the current period.
  final int? periodDone;

  /// For a quota schedule: the quota itself.
  final int? periodTarget;

  String get id => habit.id;

  bool get isRunning => runningSince != null;

  /// Seconds including whatever a running timer has added by [now].
  ///
  /// Kept out of [seconds] so a screen can rebuild once a second without the
  /// resolver — or the database — being touched at all.
  int liveSeconds(DateTime now) {
    final since = runningSince;
    if (since == null) return seconds;
    final elapsed = now.difference(since).inSeconds;
    return seconds + (elapsed < 0 ? 0 : elapsed);
  }

  HabitProgress liveProgress(DateTime now) =>
      HabitProgress(count: count, seconds: liveSeconds(now));

  /// 0..1 of the goal reached, counting a running timer.
  double liveFraction(DateTime now) => goalFraction(habit, liveProgress(now));

  bool isDoneAt(DateTime now) => isGoalMet(habit, liveProgress(now));
}

/// "Was this habit's goal met on this day", answered from the rows already
/// loaded.
///
/// The same question [_completedInPeriod] asks of a quota, and the same one a
/// rolling interval asks of the days before the one being decided — so it is
/// asked in one place rather than three.
DoneOn _doneOn(Habit habit, HabitDayFacts facts) =>
    (dateKey) => isGoalMet(habit, _dayProgress(habit, dateKey, facts));

/// The progress stored against one habit on one day, before any running timer
/// is added to it.
HabitProgress _dayProgress(Habit habit, String dateKey, HabitDayFacts facts) {
  if (habit.isCategoryLinked) {
    return HabitProgress(
      count: 0,
      seconds: facts.trackedOn(habit.categoryId!, dateKey),
    );
  }
  final log = facts.logFor(habit.id, dateKey);
  return HabitProgress(count: log?.count ?? 0, seconds: log?.seconds ?? 0);
}

/// Sums a habit's stored progress across an inclusive range of days.
///
/// Used for TIME goals whose target is a week's or a month's total rather than
/// a day's. The running timer comes back separately: it belongs to today, and
/// adding its elapsed time here would freeze it at the moment of the call.
({int seconds, DateTime? runningSince}) _periodProgress(
  Habit habit,
  DateKeyRange range,
  HabitDayFacts facts,
) {
  var seconds = 0;
  DateTime? runningSince;

  if (habit.isCategoryLinked) {
    final categoryId = habit.categoryId!;
    for (
      var key = range.from;
      key.compareTo(range.to) <= 0;
      key = addDaysToKey(key, 1)
    ) {
      seconds += facts.trackedOn(categoryId, key);
    }
    runningSince = facts.runningIn(categoryId, range);
  } else {
    for (
      var key = range.from;
      key.compareTo(range.to) <= 0;
      key = addDaysToKey(key, 1)
    ) {
      final log = facts.logFor(habit.id, key);
      if (log == null) continue;
      seconds += log.seconds;
      final since = log.runningSince;
      // Only one day's log can be running, but the newest wins if a stale one
      // was left behind by a device that stopped without syncing.
      if (since != null &&
          (runningSince == null || since.isAfter(runningSince))) {
        runningSince = since;
      }
    }
  }

  return (seconds: seconds, runningSince: runningSince);
}

/// How many days of [range] this habit's goal was met on.
int _completedInPeriod(Habit habit, DateKeyRange range, HabitDayFacts facts) {
  var done = 0;
  for (
    var key = range.from;
    key.compareTo(range.to) <= 0;
    key = addDaysToKey(key, 1)
  ) {
    // Recomputed from the day's progress rather than read from the log's
    // `completedAt`. A linked TIME habit has no log to carry that flag until
    // the server writes one, and a quota that only counted after a sync would
    // be wrong exactly when the phone is offline.
    if (_doneOn(habit, facts)(key)) done++;
  }
  return done;
}

/// The habits scheduled on [dateKey], in order, each with its progress
/// resolved for that day.
List<HabitDay> resolveHabitDay({
  required List<Habit> habits,
  required String dateKey,
  required HabitDayFacts facts,
  int weekStartsOn = 1,
  DateTime? now,
}) {
  final at = now ?? DateTime.now();
  final resolved = <HabitDay>[];

  for (final habit in habits) {
    if (habit.archived) continue;
    if (!isScheduledOn(
      habit,
      dateKey,
      weekStartsOn: weekStartsOn,
      doneOn: _doneOn(habit, facts),
    )) {
      continue;
    }

    int count;
    int seconds;
    DateTime? runningSince;

    if (habit.goalType == HabitGoalType.time &&
        habit.goalPeriod != HabitGoalPeriod.day) {
      final range = goalPeriodRange(
        habit.goalPeriod,
        dateKey,
        weekStartsOn: weekStartsOn,
      );
      final period = _periodProgress(habit, range, facts);
      count = 0;
      seconds = period.seconds;
      runningSince = period.runningSince;
    } else {
      final progress = _dayProgress(habit, dateKey, facts);
      count = progress.count;
      seconds = progress.seconds;
      runningSince = habit.isCategoryLinked
          ? facts.runningIn(habit.categoryId!, DateKeyRange(dateKey, dateKey))
          : facts.logFor(habit.id, dateKey)?.runningSince;
    }

    int? periodDone;
    int? periodTarget;
    if (habit.scheduleType.isPeriodQuota) {
      periodDone = _completedInPeriod(
        habit,
        periodRange(habit.scheduleType, dateKey, weekStartsOn: weekStartsOn),
        facts,
      );
      periodTarget = habit.timesPerPeriod;
    }

    // A running timer counts toward the goal, which is what makes a ring fill
    // and latch while it runs rather than only once it is stopped.
    final elapsed = runningSince == null
        ? 0
        : at.difference(runningSince).inSeconds.clamp(0, 1 << 31);

    resolved.add(
      HabitDay(
        habit: habit,
        count: count,
        seconds: seconds,
        runningSince: runningSince,
        done: isGoalMet(
          habit,
          HabitProgress(count: count, seconds: seconds + elapsed),
        ),
        periodDone: periodDone,
        periodTarget: periodTarget,
      ),
    );
  }

  return resolved;
}

/// Per-habit analytics over a window of days.
class HabitStat {
  const HabitStat({
    required this.habitId,
    required this.fractions,
    required this.streak,
    required this.bestStreak,
    required this.completed,
    required this.scheduled,
    this.streakIsOpen = false,
  });

  final String habitId;

  /// Date key to goal fraction, for the scheduled days only. A day that is
  /// absent was not one this habit was due on.
  final Map<String, double> fractions;

  /// Consecutive completions counting back from the end of the window.
  final int streak;
  final int bestStreak;

  /// What was done, and what was asked for by now — in days, or in weeks and
  /// months for a duration goal that is set for one.
  ///
  /// Nothing is asked for before it is over. A day or a week still under way
  /// joins [scheduled] once it is done, or once it has been missed.
  final int completed;
  final int scheduled;

  /// Nothing was missed anywhere in the window and the habit is older than it,
  /// so [streak] is only as long as the window lets it be. The real one is at
  /// least that.
  final bool streakIsOpen;

  double get rate => scheduled == 0 ? 0 : completed / scheduled;
}

/// The period a habit is judged by, when that is not the day.
///
/// Three times a week is kept or missed by the week, and so is five hours a
/// week. Asking either of them about a Tuesday can only ever produce a miss
/// that did not happen.
HabitScheduleType? _judgedPeriod(Habit habit) {
  if (habit.goalType == HabitGoalType.time) {
    switch (habit.goalPeriod) {
      case HabitGoalPeriod.week:
        return HabitScheduleType.timesPerWeek;
      case HabitGoalPeriod.month:
        return HabitScheduleType.timesPerMonth;
      case HabitGoalPeriod.day:
        break;
    }
  }
  return habit.scheduleType.isPeriodQuota ? habit.scheduleType : null;
}

/// The first day whose rows are needed to judge [habits] from [from] onwards.
///
/// Earlier than [from] itself for two kinds of habit: a rolling interval
/// decides a day from the ones before it, and a week or a month that was
/// already under way is judged by all of it.
String habitHistoryFrom(
  List<Habit> habits,
  String from, {
  int weekStartsOn = 1,
}) {
  var earliest = from;
  for (final habit in habits) {
    final period = _judgedPeriod(habit);
    final needed = period == null
        ? addDaysToKey(from, -habit.rollingLookbackDays)
        : periodRange(period, from, weekStartsOn: weekStartsOn).from;
    if (needed.compareTo(earliest) < 0) earliest = needed;
  }
  return earliest;
}

/// Completion history for each habit across an inclusive window.
///
/// [today] is the last day that can be judged, and defaults to [to]. A habit
/// that has not been done *yet* has not been missed, so today only counts once
/// it is done, and days still to come do not count at all.
///
/// [facts] have to reach back to [habitHistoryFrom], not only to [from].
List<HabitStat> resolveHabitStats({
  required List<Habit> habits,
  required String from,
  required String to,
  required HabitDayFacts facts,
  int weekStartsOn = 1,
  String? today,
}) {
  final now = today ?? to;
  final window = DateKeyRange(from, to.compareTo(now) > 0 ? now : to);
  return [
    for (final habit in habits)
      if (_judgedPeriod(habit) case final period?)
        _periodStat(habit, period, window, now, facts, weekStartsOn)
      else
        _dailyStat(habit, window, now, facts, weekStartsOn),
  ];
}

/// The day a habit starts being answerable for.
///
/// The day it was made — or an earlier one, if the owner paged back and filled
/// it in, since that is a claim about when it began. A habit read from tracked
/// time makes no such claim: its category may be years older than the wish to
/// spend two hours a day on it.
String _answerableFrom(Habit habit, DateKeyRange window, HabitDayFacts facts) {
  final created = dateKeyOf(habit.createdAt);
  if (habit.isCategoryLinked) return created;
  for (
    var key = window.from;
    key.compareTo(created) < 0 && key.compareTo(window.to) <= 0;
    key = addDaysToKey(key, 1)
  ) {
    if (goalFraction(habit, _dayProgress(habit, key, facts)) > 0) return key;
  }
  return created;
}

HabitStat _dailyStat(
  Habit habit,
  DateKeyRange window,
  String today,
  HabitDayFacts facts,
  int weekStartsOn,
) {
  final fractions = <String, double>{};
  final answerable = _answerableFrom(habit, window, facts);
  var completed = 0;
  var scheduled = 0;
  var bestStreak = 0;
  var run = 0;
  // A rolling interval decides a day from the days before it, including the
  // ones before the window — which is why this reads the facts rather than
  // the fractions being built up as the loop goes.
  final doneOn = _doneOn(habit, facts);

  for (
    var key = answerable.compareTo(window.from) > 0 ? answerable : window.from;
    key.compareTo(window.to) <= 0;
    key = addDaysToKey(key, 1)
  ) {
    if (!isScheduledOn(
      habit,
      key,
      weekStartsOn: weekStartsOn,
      doneOn: doneOn,
    )) {
      continue;
    }
    final fraction = goalFraction(habit, _dayProgress(habit, key, facts));
    fractions[key] = fraction;
    if (fraction >= 1) {
      scheduled++;
      completed++;
      run++;
      if (run > bestStreak) bestStreak = run;
    } else if (key != today) {
      scheduled++;
      run = 0;
    }
  }

  return HabitStat(
    habitId: habit.id,
    fractions: fractions,
    streak: run,
    bestStreak: bestStreak,
    completed: completed,
    scheduled: scheduled,
    streakIsOpen:
        completed > 0 &&
        completed == scheduled &&
        answerable.compareTo(window.from) < 0,
  );
}

/// The same for a habit that is kept by the week, the month or the year.
///
/// A period is judged in the window it ends in, by all of it. One still under
/// way — or one the habit was made in the middle of — is only ever credited
/// with what was done: there was, or is, no whole period to fall short of.
HabitStat _periodStat(
  Habit habit,
  HabitScheduleType period,
  DateKeyRange window,
  String today,
  HabitDayFacts facts,
  int weekStartsOn,
) {
  final fractions = <String, double>{};
  final created = dateKeyOf(habit.createdAt);
  final isTotal =
      habit.goalType == HabitGoalType.time &&
      habit.goalPeriod != HabitGoalPeriod.day;
  var completed = 0;
  var scheduled = 0;
  var bestStreak = 0;
  var run = 0;
  var missed = false;

  var range = periodRange(period, window.from, weekStartsOn: weekStartsOn);
  while (range.from.compareTo(window.to) <= 0) {
    final isOver =
        range.to.compareTo(today) < 0 && range.to.compareTo(window.to) <= 0;
    final last = range.to.compareTo(window.to) > 0 ? window.to : range.to;

    var days = 0;
    var daysInWindow = 0;
    var seconds = 0;
    String? reachedOn;
    for (
      var key = range.from;
      key.compareTo(last) <= 0;
      key = addDaysToKey(key, 1)
    ) {
      final progress = _dayProgress(habit, key, facts);
      final fraction = goalFraction(habit, progress);
      final inWindow = window.contains(key);
      // Only days something happened on. An idle day inside a week that went
      // to plan was never asked for, so it is a gap rather than a miss.
      if (inWindow && fraction > 0) fractions[key] = fraction;
      if (isTotal) {
        seconds += progress.seconds;
        if (reachedOn == null &&
            isGoalMet(habit, HabitProgress(count: 0, seconds: seconds))) {
          reachedOn = key;
        }
      } else if (fraction >= 1) {
        days++;
        if (inWindow) daysInWindow++;
      }
    }
    if (isTotal && reachedOn != null) {
      days = 1;
      daysInWindow = window.contains(reachedOn) ? 1 : 0;
    }

    final done = isOver ? days : daysInWindow;
    // A quota counts days, so it can never ask for more than there are.
    final length = daysBetweenKeys(range.from, range.to) + 1;
    final quota = isTotal ? 1 : habit.timesPerPeriod.clamp(1, length);
    final credited = done > quota ? quota : done;
    final isWhole = created.compareTo(range.from) <= 0;
    completed += credited;
    if (isOver && isWhole && done < quota) {
      scheduled += quota;
      missed = true;
      run = 0;
    } else {
      scheduled += credited;
      run += done;
      if (run > bestStreak) bestStreak = run;
    }

    range = periodRange(
      period,
      addDaysToKey(range.to, 1),
      weekStartsOn: weekStartsOn,
    );
  }

  return HabitStat(
    habitId: habit.id,
    fractions: fractions,
    streak: run,
    bestStreak: bestStreak,
    completed: completed,
    scheduled: scheduled,
    streakIsOpen:
        !missed && completed > 0 && created.compareTo(window.from) < 0,
  );
}
