import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/habits/application/habits_controller.dart';
import 'package:luqa/features/habits/data/habits_providers.dart';
import 'package:luqa/features/habits/domain/habit.dart';
import 'package:luqa/features/habits/presentation/widgets/habit_row.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/data/today_providers.dart';

import '../../helpers/fake_habits_repository.dart';
import '../../helpers/pump_luqa.dart';

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('habits-strip-all')));
  await tester.pumpAndSettle();
}

Finder _row(String id) => find.byKey(ValueKey('habit-row-$id'));

Finder _control(String id) => find.descendant(
  of: _row(id),
  matching: find.byKey(ValueKey('habit-control-$id')),
);

double _top(WidgetTester tester, String id) => tester.getTopLeft(_row(id)).dy;

/// A sample whose focus timer was started yesterday and never stopped.
Future<FakeHabitsRepository> _leftRunning() async {
  final habits = FakeHabitsRepository.sample(now: fixedNow);
  await habits.writeLog(
    HabitLog(
      habitId: 'focus',
      date: '2026-08-26',
      count: 0,
      seconds: 0,
      runningSince: DateTime.now().subtract(const Duration(minutes: 10)),
      completedAt: null,
    ),
  );
  habits.written.clear();
  return habits;
}

class _Refusing extends FakeHabitsRepository {
  _Refusing({super.habits});

  @override
  Future<Habit> saveHabit(Habit habit) async => throw StateError('full');

  @override
  Future<void> archiveHabit(String id) async => throw StateError('full');
}

void main() {
  testWidgets('a ticked habit stays put until the next visit', (tester) async {
    await pumpLuqa(tester);
    await _open(tester);
    expect(_top(tester, 'read'), lessThan(_top(tester, 'water')));

    await tester.tap(_control('read'));
    await tester.pumpAndSettle(const Duration(seconds: 3));
    // Still where the thumb left it.
    expect(_top(tester, 'read'), lessThan(_top(tester, 'water')));

    await tester.pageBack();
    await tester.pumpAndSettle();
    await _open(tester);
    // Open ones first now.
    expect(_top(tester, 'read'), greaterThan(_top(tester, 'focus')));
  });

  testWidgets('nothing rebuilds by the second while nothing is running', (
    tester,
  ) async {
    await pumpLuqa(tester);
    await _open(tester);

    final before = tester.widget<HabitRow>(_row('read'));
    await tester.pump(const Duration(seconds: 5));
    expect(identical(tester.widget<HabitRow>(_row('read')), before), isTrue);

    await tester.tap(_control('focus'));
    await tester.pump();
    final running = tester.widget<HabitRow>(_row('read'));
    await tester.pump(const Duration(seconds: 1));
    expect(identical(tester.widget<HabitRow>(_row('read')), running), isFalse);
  });

  testWidgets('a timer left running yesterday shows today and stops there', (
    tester,
  ) async {
    final habits = await _leftRunning();
    await pumpLuqa(tester, habitsRepository: habits);
    await _open(tester);

    final carried = find.byKey(const ValueKey('habit-row-carried-focus'));
    expect(carried, findsOneWidget);
    expect(find.text('Since yesterday'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: carried,
        matching: find.byKey(const ValueKey('habit-control-focus')),
      ),
    );
    await tester.pumpAndSettle();

    expect(habits.written.single.date, '2026-08-26');
    expect(habits.written.single.runningSince, isNull);
    expect(carried, findsNothing);
  });

  testWidgets('a refused save keeps the editor open and says why', (
    tester,
  ) async {
    final habits = _Refusing(
      habits: await FakeHabitsRepository.sample().loadHabits(),
    );
    await pumpLuqa(tester, habitsRepository: habits);
    await _open(tester);

    await tester.tap(find.text('Read'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('habit-name')), 'Novel');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save habit'));
    await tester.pumpAndSettle();

    expect(find.text('Edit habit'), findsOneWidget);
    expect(find.textContaining('saving the habit'), findsOneWidget);

    // Typed and unsaved, so closing asks first.
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
  });

  testWidgets('the screen holds at 360 wide with text at double size', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpLuqa(tester, size: const Size(360, 780));
    // Today's own overflows, if any, belong to Today.
    tester.takeException();
    await _open(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('habits-new')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final label in ['Time', 'Interval', 'Times a week', 'Set days']) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
    }
  });

  test('the loaded window reaches the whole look-back', () async {
    final habits = FakeHabitsRepository.sample(now: fixedNow);
    final container = ProviderContainer.test(
      overrides: [
        habitsRepositoryProvider.overrideWithValue(habits),
        habitsOutboxProvider.overrideWithValue(const NullOutbox()),
        habitsDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
        timelineLocalStoreProvider.overrideWithValue(null),
        currentTimeProvider.overrideWithValue(fixedNow),
      ],
    );
    container.listen(habitsControllerProvider, (_, _) {});
    await pumpEventQueue();

    final facts = container.read(habitsControllerProvider).facts;
    // Ten weeks back, well past the four that used to be read.
    expect(facts.logFor('read', '2026-06-18'), isNotNull);
  });
}
