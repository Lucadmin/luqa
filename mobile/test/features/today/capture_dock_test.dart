import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/design_system/luqa_theme.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:luqa/features/today/domain/category.dart';
import 'package:luqa/features/today/presentation/category_picker_sheet.dart';
import 'package:luqa/features/today/presentation/widgets/capture_dock.dart';
import 'package:luqa/features/today/presentation/widgets/draft_composer.dart';
import 'package:luqa/features/today/presentation/widgets/timeline_view.dart';

import '../../helpers/fake_habits_repository.dart';
import '../../helpers/fake_timeline_repository.dart';
import '../../helpers/pump_luqa.dart';

class _FullDisk extends FakeTimelineRepository {
  _FullDisk() : super(today: fixedNow);

  @override
  Future<Category> addCategory(String name) async =>
      throw StateError('disk full');
}

ProviderContainer _scope(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(TimelineView)));

TimelineController _controller(WidgetTester tester) =>
    _scope(tester).read(timelineControllerProvider.notifier);

TimelineState _state(WidgetTester tester) =>
    _scope(tester).read(timelineControllerProvider);

Finder _onGrid(String text) =>
    find.descendant(of: find.byType(TimelineView), matching: find.text(text));

/// A running timer never lets the screen settle.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  test('a corrected start is the nearest one that is not in the future', () {
    DateTime at(DateTime current, int hour, int minute, DateTime now) =>
        runningStartAt(current, hour: hour, minute: minute, now: now);

    final afternoon = DateTime(2026, 8, 27, 14);
    expect(
      at(afternoon, 13, 30, DateTime(2026, 8, 27, 15)),
      DateTime(2026, 8, 27, 13, 30),
    );
    // Started before midnight, really started after it.
    expect(
      at(DateTime(2026, 8, 26, 23), 0, 15, DateTime(2026, 8, 27, 1)),
      DateTime(2026, 8, 27, 0, 15),
    );
    // Started just after midnight, really started before it.
    expect(
      at(DateTime(2026, 8, 27, 0, 10), 23, 50, DateTime(2026, 8, 27, 0, 30)),
      DateTime(2026, 8, 26, 23, 50),
    );
  });

  testWidgets('capture is docked under the day, within reach', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpLuqa(tester, size: const Size(360, 800));

    final dock = tester.getRect(find.byType(CaptureDock));
    final grid = tester.getRect(find.byType(TimelineView));
    expect(dock.top, greaterThanOrEqualTo(grid.bottom));
    expect(dock.bottom, tester.getRect(find.byType(NavigationBar)).top);
    final log = find.byKey(const ValueKey('log-recent-button'));
    expect(tester.getSize(log).height, greaterThanOrEqualTo(48));
    expect(
      tester.getSize(find.byKey(const ValueKey('habit-chip-read'))),
      const Size(48, 48),
    );
    // Whole hour labels, not the clipped slivers that read as dashes.
    expect(
      tester.getSize(_onGrid('13:00').first).height,
      greaterThanOrEqualTo(12),
    );

    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.tap(find.text('Start a timer'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byType(CaptureDock)).bottom,
      lessThanOrEqualTo(520),
    );
    // The now-line follows the room that is left.
    final now = tester.getRect(_onGrid('15:00').last);
    expect(
      now.bottom,
      lessThan(tester.getRect(find.byType(TimelineView)).bottom),
    );
  });

  testWidgets('text typed for a timer survives a tap on the grid', (
    tester,
  ) async {
    await pumpLuqa(tester);
    await tester.tap(find.text('Start a timer'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('timer-description')),
      'Half a thought',
    );

    await tapTimelineAt(tester, const Offset(220, 300));
    expect(find.byType(CaptureDock), findsNothing);
    await tester.tap(find.byTooltip('Discard'));
    await tester.pumpAndSettle();

    expect(find.text('Half a thought'), findsOneWidget);
  });

  testWidgets('opening or deleting another entry keeps a draft with work', (
    tester,
  ) async {
    final repository = await pumpLuqa(tester);
    await tapTimelineAt(tester, const Offset(220, 520));
    await tester.enterText(
      find.byKey(const ValueKey('draft-description')),
      'Dinner together',
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(_onGrid('Gym'));
    await tester.pumpAndSettle();
    await tester.tap(_onGrid('Gym'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete entry'));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();

    expect(repository.entries.any((entry) => entry.id == 'gym'), isFalse);
    expect(_state(tester).draft?.description, 'Dinner together');
    // The undo floats above what is docked, not on it.
    expect(
      tester.getRect(find.byType(SnackBar)).bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(DraftComposer)).bottom),
    );
  });

  testWidgets('lifting another block asks before it replaces a draft', (
    tester,
  ) async {
    await pumpLuqa(tester);
    await tapTimelineAt(tester, const Offset(220, 520));
    _controller(tester).categoriseDraft('food');
    await tester.pumpAndSettle();
    await tester.ensureVisible(_onGrid('Gym'));
    await tester.pumpAndSettle();

    await tester.longPress(_onGrid('Gym'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(_state(tester).draft?.categoryId, 'food');
    expect(_state(tester).draft?.isNew, isTrue);

    await tester.longPress(_onGrid('Gym'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(_state(tester).draft?.entryId, 'gym');
  });

  testWidgets('a running timer has its start corrected without stopping', (
    tester,
  ) async {
    captureClock = () => fixedNow;
    addTearDown(() => captureClock = DateTime.now);
    final repository = await pumpLuqa(tester);
    await _controller(
      tester,
    ).startTimer(description: 'Thesis', at: DateTime(2026, 8, 27, 14, 20));
    await _settle(tester);
    expect(find.text('from 14:20'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('running-start')));
    await _settle(tester);
    expect(find.text('Started at'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await _settle(tester);
    final fields = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, '2');
    await tester.enterText(fields.last, '00');
    await tester.tap(find.text('PM'));
    await tester.tap(find.text('OK'));
    await _settle(tester);

    expect(repository.entries.last.start, DateTime(2026, 8, 27, 14));
    expect(repository.entries.last.isRunning, isTrue);
    expect(find.text('from 14:00'), findsOneWidget);
    expect(find.text('1:00:00'), findsOneWidget);
  });

  testWidgets('a wrapped end says +1 day, and leaving an edit asks first', (
    tester,
  ) async {
    await pumpLuqa(tester);
    await tapTimelineAt(tester, const Offset(220, 520));
    _controller(
      tester,
    ).moveDraft(DateTime(2026, 8, 27, 23, 30), DateTime(2026, 8, 28, 0, 15));
    await tester.pumpAndSettle();
    expect(find.text('23:30 – 00:15'), findsOneWidget);
    expect(find.text('+1 day'), findsOneWidget);

    await tester.tap(find.text('23:30 – 00:15'));
    await tester.pumpAndSettle();
    // Once in the composer behind, once beside the End field.
    expect(find.text('+1 day'), findsNWidgets(2));

    // Unchanged, it closes without a question.
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('New entry'), findsNothing);

    await tester.tap(find.text('23:30 – 00:15'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('editor-description')),
      'Night train',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
  });

  testWidgets('a habit ring keeps its name, progress and gestures', (
    tester,
  ) async {
    final habits = FakeHabitsRepository.sample(now: fixedNow);
    await pumpLuqa(tester, habitsRepository: habits);
    final water = find.byKey(const ValueKey('habit-chip-water'));

    expect(tester.getSemantics(water).label, 'Water, 2 of 4. Add one');
    expect(find.byTooltip('Water · 2 of 4'), findsOneWidget);
    // A long press still takes one off a count; on the others it names them.
    await tester.longPress(water);
    await tester.pumpAndSettle();
    expect(habits.written.single.count, 1);
    await tester.longPress(find.byKey(const ValueKey('habit-chip-read')));
    await tester.pumpAndSettle();
    expect(find.text('Read · not done'), findsOneWidget);
    expect(habits.written, hasLength(1));
  });

  testWidgets('a category that cannot be created says so in the picker', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          todayRepositoryProvider.overrideWithValue(_FullDisk()),
          timelineLocalStoreProvider.overrideWithValue(null),
          outboxProvider.overrideWithValue(const NullOutbox()),
          discardLogProvider.overrideWithValue(const NullDiscardLog()),
          currentTimeProvider.overrideWithValue(fixedNow),
        ],
        child: MaterialApp(
          theme: LuqaTheme.light,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                // Kept alive the way the timeline keeps it.
                final error = ref.watch(timelineControllerProvider).error;
                return TextButton(
                  onPressed: () =>
                      showCategoryPickerSheet(context, selectedId: null),
                  child: Text(error ?? 'open'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Search or create'),
      'Admin',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('category-error')), findsOneWidget);
    // Said once, where it happened: nothing is left for the screen behind.
    expect(find.text('open'), findsOneWidget);
  });
}
