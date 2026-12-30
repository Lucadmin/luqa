import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/design_system/luqa_theme.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/domain/time_entry.dart';
import 'package:luqa/features/today/domain/timeline_geometry.dart';
import 'package:luqa/features/today/presentation/category_picker_sheet.dart';
import 'package:luqa/features/today/presentation/entry_editor_sheet.dart';
import 'package:luqa/features/today/presentation/widgets/draft_composer.dart';
import 'package:luqa/features/today/presentation/widgets/timeline_day_pane.dart';
import 'package:luqa/features/today/presentation/widgets/timeline_metrics.dart';
import 'package:luqa/features/today/presentation/widgets/timeline_view.dart';

import '../../helpers/pump_luqa.dart';

const _metrics = TimelineMetrics();

ProviderContainer _scope(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(TimelineView)));

TimelineController _controller(WidgetTester tester) =>
    _scope(tester).read(timelineControllerProvider.notifier);

TimelineDraft? _draft(WidgetTester tester) =>
    _scope(tester).read(timelineControllerProvider).draft;

double _scrollOffset(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(TimelineView),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position
    .pixels;

/// The block being composed, which is the one drawn selected.
Finder _draftBlock() => find.byWidgetPredicate(
  (widget) => widget is TimelineEntrySurface && widget.selected,
);

/// The grid alone, for a clock the whole app cannot be booted at.
Widget _grid({
  required DateTime openedAt,
  DateTime? now,
  TimelineDraft? draft,
  List<TimeEntry> entries = const [],
  void Function(DateTime)? onDay,
}) => MaterialApp(
  theme: LuqaTheme.light,
  home: Scaffold(
    body: TimelineView(
      metrics: _metrics,
      entries: entries,
      sleep: const [],
      categories: const [],
      names: (_) => '',
      draft: draft,
      now: now ?? openedAt,
      openedAt: openedAt,
      onVisibleDayChanged: onDay ?? (_) {},
      onCreateAt: (_, _) {},
      onDraftChanged: (_, _) {},
      onOpenEntry: (_) {},
      onReshapeEntry: (_) {},
      onOpenSleep: (_) {},
      onExpandDraft: () {},
      showEmptyHint: false,
    ),
  ),
);

Future<List<DateTime>> _pumpGrid(
  WidgetTester tester, {
  required DateTime openedAt,
  TimelineDraft? draft,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(412, 600);
  addTearDown(tester.view.reset);
  final days = <DateTime>[];
  await tester.pumpWidget(
    _grid(openedAt: openedAt, draft: draft, onDay: days.add),
  );
  await tester.pumpAndSettle();
  return days;
}

void main() {
  group('the draft on the grid', () {
    testWidgets('shows the time under the finger while an edge is dragged', (
      tester,
    ) async {
      await pumpLuqa(tester);
      await tapTimelineAt(tester, const Offset(220, 470));
      final end = _draft(tester)!.end;

      final handle = find.byKey(const ValueKey('draft-end-handle'));
      final drag = await tester.startGesture(tester.getCenter(handle));
      await drag.moveBy(const Offset(0, 30));
      await drag.moveBy(Offset(0, _metrics.hourHeight - 30));
      await tester.pump();

      final moved = _draft(tester)!.end;
      expect(moved, isNot(end));
      expect(
        find.descendant(
          of: handle,
          matching: find.text(
            '${moved.hour.toString().padLeft(2, '0')}:'
            '${moved.minute.toString().padLeft(2, '0')}',
          ),
        ),
        findsOneWidget,
      );
      await drag.up();
      await tester.pumpAndSettle();
    });

    testWidgets('lands a dragged edge on a five-minute step', (tester) async {
      await pumpLuqa(tester);
      _controller(tester).beginReshaping(
        TimeEntry(
          id: 'timed',
          description: 'Timed',
          categoryId: null,
          start: DateTime(2026, 8, 27, 14, 2),
          end: DateTime(2026, 8, 27, 14, 47),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('draft-end-handle')),
        Offset(0, _metrics.yForMinutes(30)),
      );
      await tester.pumpAndSettle();

      expect(_draft(tester)!.start, DateTime(2026, 8, 27, 14, 2));
      expect(_draft(tester)!.end.minute % 5, 0);
    });

    testWidgets('keeps what was typed when a gap is filled', (tester) async {
      await pumpLuqa(tester);
      await tapTimelineAt(tester, const Offset(220, 520));
      await tester.enterText(
        find.byKey(const ValueKey('draft-description')),
        'Dinner together',
      );
      _controller(tester)
        ..categoriseDraft('food')
        ..tagDraft(['mira']);
      await tester.pumpAndSettle();

      final fill = find.text('Fill 45m');
      await tester.ensureVisible(fill);
      await tester.pumpAndSettle();
      await tester.tap(fill);
      await tester.pumpAndSettle();

      final draft = _draft(tester)!;
      expect(draft.start, DateTime(2026, 8, 27, 11, 45));
      expect(draft.end, DateTime(2026, 8, 27, 12, 30));
      expect(draft.description, 'Dinner together');
      expect(draft.categoryId, 'food');
      expect(draft.personIds, ['mira']);
    });

    testWidgets('stays in view when the keyboard opens', (tester) async {
      await pumpLuqa(tester);
      await tapTimelineAt(tester, const Offset(220, 520));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();

      final grid = tester.getRect(find.byType(TimelineView));
      final block = tester.getRect(_draftBlock());
      expect(block.bottom, lessThanOrEqualTo(grid.bottom));
      expect(block.top, greaterThanOrEqualTo(grid.top));
    });

    testWidgets('stops pulling the timeline along once it is gone', (
      tester,
    ) async {
      await pumpLuqa(tester);
      await tapTimelineAt(tester, const Offset(220, 470));
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('draft-end-handle'))),
      );
      final grid = tester.getRect(find.byType(TimelineView));
      await drag.moveTo(Offset(220, grid.bottom - 30));
      await drag.moveTo(Offset(220, grid.bottom - 4));
      await tester.pump(const Duration(milliseconds: 50));

      _controller(tester).cancelDraft();
      await tester.pump();
      final rested = _scrollOffset(tester);
      await tester.pump(const Duration(milliseconds: 500));

      expect(_scrollOffset(tester), rested);
      await drag.up();
      await tester.pumpAndSettle();
    });

    testWidgets('is as tall as the hours it covers when the clocks change', (
      tester,
    ) async {
      await _pumpGrid(
        tester,
        openedAt: DateTime(2026, 3, 29, 4),
        draft: TimelineDraft(
          start: DateTime(2026, 3, 29, 1),
          end: DateTime(2026, 3, 29, 5),
        ),
      );

      expect(
        tester.getSize(_draftBlock()).height,
        moreOrLessEquals(_metrics.yForMinutes(4 * 60)),
      );
    });
  });

  group('getting around', () {
    testWidgets('two quick taps on the chevron are two days', (tester) async {
      await pumpLuqa(tester);
      final before = _scrollOffset(tester);

      await tester.tap(find.byTooltip('Previous day'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pumpAndSettle();

      expect(
        _scrollOffset(tester),
        moreOrLessEquals(before - 2 * _metrics.dayHeight, epsilon: 1),
      );
    });

    testWidgets('early in the morning it is still today', (tester) async {
      final days = await _pumpGrid(
        tester,
        openedAt: DateTime(2026, 8, 27, 6, 30),
      );
      await tester.drag(find.byType(TimelineView), const Offset(0, -30));
      await tester.pumpAndSettle();
      expect(days.last, DateTime(2026, 8, 27));

      await tester.drag(
        find.byType(TimelineView),
        Offset(0, _metrics.dayHeight),
      );
      await tester.pumpAndSettle();
      expect(days.last, DateTime(2026, 8, 26));

      tester.state<TimelineViewState>(find.byType(TimelineView)).goToNow();
      await tester.pumpAndSettle();
      expect(days.last, DateTime(2026, 8, 27));
    });

    testWidgets('no day can be picked that the timeline does not reach', (
      tester,
    ) async {
      await pumpLuqa(tester);
      await tester.tap(find.byKey(const ValueKey('visible-day-label')));
      await tester.pumpAndSettle();
      final last = tester
          .widget<CalendarDatePicker>(find.byType(CalendarDatePicker))
          .lastDate;
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      tester.state<TimelineViewState>(find.byType(TimelineView)).goToDay(last);
      await tester.pumpAndSettle();
      expect(
        _scope(tester).read(timelineControllerProvider).visibleDay,
        startOfDay(last),
      );
    });

    testWidgets('coming back to the app catches up with it', (tester) async {
      final repository = await pumpLuqa(tester);
      repository.entries.add(
        TimeEntry(
          id: 'browser',
          description: 'From the browser',
          categoryId: null,
          start: DateTime(2026, 8, 27, 14),
          end: DateTime(2026, 8, 27, 14, 45),
        ),
      );
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();

      expect(
        _scope(
          tester,
        ).read(timelineControllerProvider).entries.map((entry) => entry.id),
        contains('browser'),
      );
    });

    testWidgets('the now-line reads the minute the clock does', (tester) async {
      await _pumpGrid(tester, openedAt: DateTime(2026, 8, 27, 15, 0, 40));

      expect(find.text('15:01'), findsNothing);
      // Twice: the hour rule underneath says it too.
      expect(find.text('15:00'), findsNWidgets(2));
    });
  });

  testWidgets('an end past midnight is the hour that was picked', (
    tester,
  ) async {
    await pumpLuqa(tester);
    EntryEdit? result;
    showEntryEditorSheet(
      tester.element(find.byType(TimelineView)),
      title: 'Edit entry',
      description: 'Night train',
      categoryId: null,
      start: DateTime(2026, 3, 28, 23),
      end: DateTime(2026, 3, 28, 23, 30),
      canDelete: false,
    ).then((edit) => result = edit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('23:30'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, '8');
    await tester.enterText(fields.last, '00');
    await tester.tap(find.text('AM'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add entry'));
    await tester.pumpAndSettle();

    expect(result!.end, DateTime(2026, 3, 29, 8));
  });

  testWidgets('a category name is held to what the server will take', (
    tester,
  ) async {
    final repository = await pumpLuqa(tester);
    showCategoryPickerSheet(
      tester.element(find.byType(TimelineView)),
      selectedId: null,
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Search or create'),
      'x' * 80,
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(repository.categories.last.name, 'x' * 60);
  });

  testWidgets('a running block does not pile up animations as it redraws', (
    tester,
  ) async {
    final alive = <Object>{};
    void track(ObjectEvent event) {
      if (event.object is! CurvedAnimation) return;
      if (event is ObjectCreated) alive.add(event.object);
      if (event is ObjectDisposed) alive.remove(event.object);
    }

    FlutterMemoryAllocations.instance.addListener(track);
    addTearDown(() => FlutterMemoryAllocations.instance.removeListener(track));

    Future<void> redraw(int minute) => tester.pumpWidget(
      _grid(
        openedAt: DateTime(2026, 8, 27, 15),
        now: DateTime(2026, 8, 27, 15, minute),
        entries: [
          TimeEntry(
            id: 'running',
            description: 'Thesis',
            categoryId: null,
            start: DateTime(2026, 8, 27, 14),
            end: null,
          ),
        ],
      ),
    );

    await redraw(0);
    final first = alive.length;
    for (var minute = 1; minute <= 5; minute++) {
      await redraw(minute);
    }

    expect(alive.length, first);
  });

  testWidgets('a form only writes back what it changed', (tester) async {
    final repository = await pumpLuqa(tester);
    final before = repository.entries.firstWhere((entry) => entry.id == 'gym');
    await tester.tap(
      find.descendant(
        of: find.byType(TimelineView),
        matching: find.text('Gym'),
      ),
    );
    await tester.pumpAndSettle();
    // Tagged from elsewhere while the form was open.
    final index = repository.entries.indexOf(before);
    repository.entries[index] = before.copyWith(personIds: ['mira']);
    await tester.enterText(
      find.byKey(const ValueKey('editor-description')),
      'Climbing',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save changes'));
    await tester.pumpAndSettle();

    expect(repository.entries[index].description, 'Climbing');
    expect(repository.entries[index].personIds, ['mira']);
    expect(find.byType(DraftComposer), findsNothing);
  });
}
