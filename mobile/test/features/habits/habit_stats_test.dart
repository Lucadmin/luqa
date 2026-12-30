import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/habits/data/tracked_time.dart';
import 'package:luqa/features/habits/domain/habit.dart';
import 'package:luqa/features/habits/domain/habit_day.dart';
import 'package:luqa/features/habits/domain/habit_schedule.dart';
import 'package:luqa/features/today/domain/time_entry.dart';

import 'habit_day_test.dart' show factsWith, log, named;

/// [habit], as if it had been made on [day] rather than on the first of the
/// year.
Habit _createdOn(Habit habit, DateTime day) => Habit(
  id: habit.id,
  name: habit.name,
  icon: habit.icon,
  colorValue: habit.colorValue,
  order: habit.order,
  goalType: habit.goalType,
  goalPeriod: habit.goalPeriod,
  targetCount: habit.targetCount,
  targetSeconds: habit.targetSeconds,
  categoryId: habit.categoryId,
  scheduleType: habit.scheduleType,
  weekdays: habit.weekdays,
  weekInterval: habit.weekInterval,
  intervalDays: habit.intervalDays,
  intervalFromLastDone: habit.intervalFromLastDone,
  timesPerPeriod: habit.timesPerPeriod,
  anchorDate: habit.anchorDate,
  dates: habit.dates,
  excludedDates: habit.excludedDates,
  archived: habit.archived,
  createdAt: day,
);

HabitStat _stat(
  Habit habit, {
  required String from,
  required String to,
  required HabitDayFacts facts,
}) =>
    resolveHabitStats(habits: [habit], from: from, to: to, facts: facts).single;

TimeEntry _block(String id, DateTime start, DateTime? end) => TimeEntry(
  id: id,
  description: 'Deep work',
  categoryId: 'deep-work',
  start: start,
  end: end,
);

void main() {
  group('a day that is not over', () {
    test('is not counted as missed', () {
      final stat = _stat(
        named('read'),
        from: '2026-03-09',
        to: '2026-03-11',
        facts: factsWith([
          log('read', '2026-03-09', count: 1),
          log('read', '2026-03-10', count: 1),
        ]),
      );

      expect(stat.completed, 2);
      expect(stat.scheduled, 2);
      expect(stat.rate, 1);
      // Still drawn: it is due, and so far nothing has happened.
      expect(stat.fractions['2026-03-11'], 0);
    });

    test('counts as soon as it is done', () {
      final stat = _stat(
        named('read'),
        from: '2026-03-10',
        to: '2026-03-11',
        facts: factsWith([log('read', '2026-03-11', count: 1)]),
      );
      expect(stat.completed, 1);
      expect(stat.scheduled, 2);
    });
  });

  group('days before the habit existed', () {
    test('are not misses', () {
      final stat = _stat(
        _createdOn(named('read'), DateTime(2026, 3, 10, 9)),
        from: '2026-02-12',
        to: '2026-03-11',
        facts: factsWith([
          log('read', '2026-03-10', count: 1),
          log('read', '2026-03-11', count: 1),
        ]),
      );

      expect(stat.completed, 2);
      expect(stat.scheduled, 2);
      expect(stat.streak, 2);
      expect(stat.fractions.keys, ['2026-03-10', '2026-03-11']);
    });

    test('count from the first one that was filled in afterwards', () {
      // Made on the 10th, then paged back to tick the 7th: the owner is
      // saying it began then, and the 8th and 9th are inside that claim.
      final stat = _stat(
        _createdOn(named('read'), DateTime(2026, 3, 10, 9)),
        from: '2026-03-01',
        to: '2026-03-11',
        facts: factsWith([
          log('read', '2026-03-07', count: 1),
          log('read', '2026-03-10', count: 1),
          log('read', '2026-03-11', count: 1),
        ]),
      );
      expect(stat.completed, 3);
      expect(stat.scheduled, 5);
      expect(stat.streak, 2);
    });

    test('are not charged to a habit linked to an older category', () {
      final focus = _createdOn(
        named(
          'focus',
          goalType: HabitGoalType.time,
          targetSeconds: 7200,
          categoryId: 'deep-work',
        ),
        DateTime(2026, 3, 11, 8),
      );
      final stat = _stat(
        focus,
        from: '2026-03-01',
        to: '2026-03-11',
        facts: habitDayFacts(
          logs: const [],
          // An hour a day on a category that long predates the habit. None of
          // these days was ever asked for two.
          entries: [
            for (var day = 1; day <= 10; day++)
              _block(
                'e$day',
                DateTime(2026, 3, day, 9),
                DateTime(2026, 3, day, 10),
              ),
          ],
          dayStartHour: 3,
        ),
      );
      expect(stat.scheduled, 0);
      expect(stat.completed, 0);
    });
  });

  group('a quota', () {
    final gym = named(
      'gym',
      scheduleType: HabitScheduleType.timesPerWeek,
      timesPerPeriod: 3,
    );

    test('kept exactly is a hundred percent, not three sevenths', () {
      // Two whole weeks and the first two days of a third. 2026-03-16 is a
      // Monday.
      final stat = _stat(
        gym,
        from: '2026-03-02',
        to: '2026-03-17',
        facts: factsWith([
          for (final day in ['02', '04', '06', '09', '12', '15', '16'])
            log('gym', '2026-03-$day', count: 1),
        ]),
      );

      expect(stat.completed, 7);
      expect(stat.scheduled, 7);
      expect(stat.streak, 7);
      expect(stat.bestStreak, 7);
    });

    test('missed is charged what was missed, once the week is over', () {
      final stat = _stat(
        gym,
        from: '2026-03-02',
        to: '2026-03-17',
        facts: factsWith([
          for (final day in ['02', '04', '06', '09', '16'])
            log('gym', '2026-03-$day', count: 1),
        ]),
      );
      // Three of three, one of three, and one so far this week.
      expect(stat.completed, 5);
      expect(stat.scheduled, 7);
      expect(stat.streak, 1);
      expect(stat.bestStreak, 3);
    });

    test('does not bank a fourth session against a week with none', () {
      final stat = _stat(
        gym,
        from: '2026-03-02',
        to: '2026-03-15',
        facts: factsWith([
          for (final day in ['02', '03', '04', '05', '06'])
            log('gym', '2026-03-$day', count: 1),
        ]),
      );
      // The fifteenth is a Sunday and today, so the second week is still open.
      expect(stat.completed, 3);
      expect(stat.scheduled, 3);
    });

    test('leaves the days it did not need undrawn rather than failed', () {
      final stat = _stat(
        gym,
        from: '2026-03-09',
        to: '2026-03-15',
        facts: factsWith([log('gym', '2026-03-10', count: 1)]),
      );
      expect(stat.fractions.keys, ['2026-03-10']);
    });

    test('judges a week that began before the window by all of it', () {
      // The window opens on a Friday; the week it opens in was already done.
      final stat = _stat(
        gym,
        from: '2026-03-06',
        to: '2026-03-10',
        facts: factsWith([
          for (final day in ['02', '03', '04'])
            log('gym', '2026-03-$day', count: 1),
        ]),
      );
      expect(stat.rate, 1);
    });
  });

  group('a weekly duration goal', () {
    final exercise = named(
      'exercise',
      goalType: HabitGoalType.time,
      goalPeriod: HabitGoalPeriod.week,
      targetSeconds: 3 * 3600,
    );

    test('is judged by the week, never by the day', () {
      final stat = _stat(
        exercise,
        from: '2026-03-02',
        to: '2026-03-17',
        facts: factsWith([
          // Three hours, an hour at a time.
          for (final day in ['02', '04', '06'])
            log('exercise', '2026-03-$day', seconds: 3600),
          // An hour short.
          for (final day in ['09', '11'])
            log('exercise', '2026-03-$day', seconds: 3600),
          log('exercise', '2026-03-16', seconds: 3600),
        ]),
      );
      expect(stat.completed, 1);
      expect(stat.scheduled, 2);
      expect(stat.streak, 0);
      expect(stat.bestStreak, 1);
      // A third of the week's total is what that day put in.
      expect(stat.fractions['2026-03-02'], closeTo(1 / 3, 0.001));
    });

    test('is done as soon as the running week gets there', () {
      final stat = _stat(
        exercise,
        from: '2026-03-09',
        to: '2026-03-11',
        facts: factsWith([
          log('exercise', '2026-03-09', seconds: 2 * 3600),
          log('exercise', '2026-03-10', seconds: 2 * 3600),
        ]),
      );
      expect(stat.completed, 1);
      expect(stat.scheduled, 1);
      expect(stat.streak, 1);
    });
  });

  group('a timer that is running', () {
    final focus = named(
      'focus',
      goalType: HabitGoalType.time,
      targetSeconds: 1800,
      categoryId: 'deep-work',
    );
    final started = DateTime(2026, 3, 11, 9);
    final facts = habitDayFacts(
      logs: const [],
      entries: [_block('e1', started, null)],
      dayStartHour: 3,
    );
    final now = started.add(const Duration(minutes: 45));

    test('runs on the day it was started and on no other', () {
      HabitDay on(String key) => resolveHabitDay(
        habits: [focus],
        dateKey: key,
        facts: facts,
        now: now,
      ).single;

      expect(on('2026-03-11').isRunning, isTrue);
      expect(on('2026-03-11').done, isTrue);
      // Looking back at Tuesday must not find Wednesday's timer finishing it.
      expect(on('2026-03-10').isRunning, isFalse);
      expect(on('2026-03-10').done, isFalse);
      expect(on('2026-03-12').isRunning, isFalse);
    });

    test('counts toward its own week and not the one before', () {
      final weekly = focus.copyWith(goalPeriod: HabitGoalPeriod.week);
      HabitDay on(String key) => resolveHabitDay(
        habits: [weekly],
        dateKey: key,
        facts: facts,
        now: now,
      ).single;

      expect(on('2026-03-13').isRunning, isTrue);
      expect(on('2026-03-06').isRunning, isFalse);
      expect(on('2026-03-06').done, isFalse);
    });
  });

  group('logicalDateKey across a clock change', () {
    // Berlin. Anywhere without the change these hold trivially.
    test('three in the morning starts the day the clocks went forward', () {
      expect(logicalDateKey(DateTime(2026, 3, 29, 3, 30), 3), '2026-03-29');
    });

    test('the repeated hour still belongs to the evening before', () {
      final second = DateTime(
        2026,
        10,
        25,
        1,
        30,
      ).add(const Duration(hours: 2));
      expect(second.hour < 3, isTrue);
      expect(logicalDateKey(second, 3), '2026-10-24');
    });
  });
}
