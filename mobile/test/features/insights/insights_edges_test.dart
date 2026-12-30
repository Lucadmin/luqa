import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/habits/application/habits_controller.dart';
import 'package:luqa/features/habits/data/habits_providers.dart';
import 'package:luqa/features/habits/domain/habit.dart';
import 'package:luqa/features/insights/application/insights_controller.dart';
import 'package:luqa/features/insights/application/insights_habits_provider.dart';
import 'package:luqa/features/insights/domain/insights_math.dart';
import 'package:luqa/features/insights/domain/insights_models.dart';
import 'package:luqa/features/insights/presentation/widgets/rhythm_wall.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/data/local_first_today_repository.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:luqa/features/today/domain/time_entry.dart';

import '../../helpers/fake_habits_repository.dart';
import '../../helpers/fake_timeline_repository.dart';
import '../../helpers/pump_luqa.dart';
import '../habits/local_first_habits_test.dart' show draft;

/// Thursday, mid-afternoon.
final _now = DateTime(2026, 8, 27, 15);

TimeEntry _entry(DateTime start, Duration? length, {String? categoryId}) =>
    TimeEntry(
      id: 'e-${start.toIso8601String()}',
      description: 'Work',
      categoryId: categoryId ?? 'work',
      start: start,
      end: length == null ? null : start.add(length),
      personIds: const [],
    );

InsightsReport _report(List<TimeEntry> entries, {DateTime? now}) {
  final at = now ?? _now;
  final range = insightsRange(span: InsightsSpan.week, now: at);
  return buildInsightsReport(
    span: InsightsSpan.week,
    from: range.from,
    to: range.to,
    entries: entries,
    sleep: const [],
    categories: const [],
    now: at,
  );
}

class _CountingHabits extends FakeHabitsRepository {
  _CountingHabits({super.habits});

  var reads = 0;

  @override
  Future<List<Habit>> loadHabits() {
    reads++;
    return super.loadHabits();
  }
}

class _SlowPull implements LocalFirstTodayRepository {
  final gate = Completer<void>();

  @override
  Future<void> pull() => gate.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

HabitLog _done(String habitId, String date) => HabitLog(
  habitId: habitId,
  date: date,
  count: 1,
  seconds: 0,
  runningSince: null,
  completedAt: null,
);

Habit _habit(HabitScheduleType schedule) => draft(
  scheduleType: schedule,
).toHabit(id: 'read', order: 0, createdAt: DateTime(2026));

ProviderContainer _container({
  required FakeTimelineRepository timeline,
  FakeHabitsRepository? habits,
  DateTime Function()? clock,
  LocalFirstTodayRepository? localFirst,
}) => ProviderContainer.test(
  overrides: [
    currentTimeProvider.overrideWithValue(_now),
    if (clock != null) habitsClockProvider.overrideWithValue(clock),
    todayRepositoryProvider.overrideWithValue(timeline),
    localFirstTodayRepositoryProvider.overrideWithValue(localFirst),
    outboxProvider.overrideWithValue(const NullOutbox()),
    discardLogProvider.overrideWithValue(const NullDiscardLog()),
    timelineLocalStoreProvider.overrideWithValue(null),
    habitsRepositoryProvider.overrideWithValue(
      habits ?? FakeHabitsRepository(),
    ),
    habitsOutboxProvider.overrideWithValue(const NullOutbox()),
    habitsDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
  ],
);

void main() {
  // Both of these only bite where the clocks change; Europe/Berlin does.
  test('a block on the morning the clocks go forward is not lost', () {
    final report = _report([
      _entry(DateTime(2027, 3, 28, 3, 30), const Duration(minutes: 20)),
    ], now: DateTime(2027, 3, 28, 12));

    expect(report.trackedMinutes, 20);
  });

  test('a block in the repeated hour of autumn is not lost', () {
    final report = _report([
      _entry(
        DateTime.utc(2027, 10, 31, 1, 30).toLocal(),
        const Duration(minutes: 20),
      ),
    ], now: DateTime(2027, 10, 31, 12));

    expect(report.trackedMinutes, 20);
  });

  test('a week under way is compared with last week up to the same hour', () {
    final report = _report([
      _entry(DateTime(2026, 8, 17, 9), const Duration(hours: 1)),
      _entry(DateTime(2026, 8, 21, 9), const Duration(hours: 5)),
      _entry(DateTime(2026, 8, 24, 9), const Duration(hours: 2)),
    ]);

    expect(report.previousTrackedMinutes, 60);
    expect(report.delta, 60);
  });

  test('a category tracked late last week is not called new', () {
    final report = _report([
      _entry(
        DateTime(2026, 8, 21, 9),
        const Duration(hours: 5),
        categoryId: 'food',
      ),
      _entry(
        DateTime(2026, 8, 24, 9),
        const Duration(hours: 2),
        categoryId: 'food',
      ),
    ]);

    expect(report.standings.single.isNew, isFalse);
  });

  test('a block planned for later is not time already accounted for', () {
    final report = _report([
      _entry(DateTime(2026, 8, 27, 16), const Duration(hours: 4)),
    ]);

    expect(report.facts.accountedFraction, 0);
  });

  test('seconds are not dropped from one side of a comparison', () {
    const length = Duration(minutes: 10, seconds: 30);
    final report = _report([
      _entry(DateTime(2026, 8, 24, 9), length),
      _entry(DateTime(2026, 8, 24, 10), length),
    ]);

    expect(report.trackedMinutes, 21);
  });

  test('a timer started after launch is counted', () async {
    final timeline = FakeTimelineRepository(today: _now);
    timeline.entries
      ..clear()
      ..add(_entry(DateTime(2026, 8, 27, 16), null));
    final container = _container(
      timeline: timeline,
      clock: () => DateTime(2026, 8, 27, 17),
    );
    container.listen(insightsControllerProvider, (_, _) {});
    await pumpEventQueue();

    final report = container.read(insightsControllerProvider).report!;
    expect(report.trackedMinutes, 60);
  });

  test('changing the span mid-refresh does not leave it refreshing', () async {
    final pull = _SlowPull();
    final container = _container(
      timeline: FakeTimelineRepository(today: _now),
      localFirst: pull,
    );
    container.listen(insightsControllerProvider, (_, _) {});
    final controller = container.read(insightsControllerProvider.notifier);
    await pumpEventQueue();

    final refresh = controller.refresh();
    await pumpEventQueue();
    await controller.setSpan(InsightsSpan.fourWeeks);
    pull.gate.complete();
    await refresh;

    expect(container.read(insightsControllerProvider).isRefreshing, isFalse);
  });

  test('closing the tab before the first read is quiet', () async {
    final container = _container(timeline: FakeTimelineRepository(today: _now));
    container.read(insightsControllerProvider);
    container.dispose();

    await pumpEventQueue();
  });

  test('habit consistency does not count days still to come', () async {
    final habits = FakeHabitsRepository(
      habits: [_habit(HabitScheduleType.daily)],
      logs: [
        for (final day in [24, 25, 26]) _done('read', '2026-08-$day'),
      ],
    );
    final container = _container(
      timeline: FakeTimelineRepository(today: _now),
      habits: habits,
    );
    final range = insightsRange(span: InsightsSpan.week, now: _now);
    final provider = insightsHabitsProvider(range);
    container.listen(provider, (_, _) {});

    final stat = (await container.read(provider.future)).single.stat;

    expect((stat.completed, stat.scheduled), (3, 3));
  });

  test('a month already under way is judged by all of it', () async {
    final habits = FakeHabitsRepository(
      habits: [_habit(HabitScheduleType.timesPerMonth)],
      logs: [
        for (final day in ['01', '02', '03']) _done('read', '2026-07-$day'),
      ],
    );
    final container = _container(
      timeline: FakeTimelineRepository(today: _now),
      habits: habits,
    );
    // Four weeks ending in August, which begin partway through July.
    final range = insightsRange(span: InsightsSpan.fourWeeks, now: _now);
    final provider = insightsHabitsProvider((
      from: DateTime(2026, 7, 13),
      to: range.to,
    ));
    container.listen(provider, (_, _) {});

    final entries = await container.read(provider.future);

    // July's three were all done, so nothing was missed.
    expect(entries.where((e) => e.stat.completed < e.stat.scheduled), isEmpty);
  });

  test('the habits tab loads the whole of a month it has to judge', () async {
    final habits = FakeHabitsRepository(
      habits: [_habit(HabitScheduleType.timesPerMonth)],
      logs: [_done('read', '2026-12-02')],
    );
    final container = ProviderContainer.test(
      overrides: [
        habitsRepositoryProvider.overrideWithValue(habits),
        habitsOutboxProvider.overrideWithValue(const NullOutbox()),
        habitsDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
        timelineLocalStoreProvider.overrideWithValue(null),
        currentTimeProvider.overrideWithValue(DateTime(2027, 1, 20, 12)),
      ],
    );
    container.listen(habitsControllerProvider, (_, _) {});
    await pumpEventQueue();

    final facts = container.read(habitsControllerProvider).facts;
    expect(facts.logFor('read', '2026-12-02'), isNotNull);
  });

  testWidgets('reading one day does not recount the habits afterwards', (
    tester,
  ) async {
    final sample = FakeHabitsRepository.sample(now: fixedNow);
    final habits = _CountingHabits(habits: await sample.loadHabits());
    await pumpLuqa(tester, historyDays: 40, habitsRepository: habits);
    await tester.tap(find.byIcon(Icons.bar_chart_outlined));
    await tester.pumpAndSettle();
    final before = habits.reads;

    for (var tap = 0; tap < 2; tap++) {
      await tester.tap(find.byKey(rhythmColumnKey(DateTime(2026, 8, 25))));
      await tester.pumpAndSettle();
    }

    expect(habits.reads, before);
  });
}
