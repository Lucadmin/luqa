import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/domain/category.dart';
import 'package:luqa/features/today/domain/time_entry.dart';
import 'package:luqa/features/today/presentation/widgets/draft_composer.dart';
import 'package:luqa/features/today/presentation/entry_editor_sheet.dart';
import 'package:luqa/features/habits/presentation/habit_editor_sheet.dart';
import '../../helpers/fake_habits_repository.dart';
import '../../helpers/pump_luqa.dart';

ProviderContainer container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(DraftComposer)));

void main() {
  testWidgets(
    'closing a draft while its picker is open does not apply a stale result',
    (tester) async {
      await pumpLuqa(tester);
      await tapTimelineAt(tester, const Offset(220, 520));
      final controller = container(
        tester,
      ).read(timelineControllerProvider.notifier);
      await tester.tap(find.byKey(const ValueKey('draft-people')));
      await tester.pumpAndSettle();
      controller.cancelDraft();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('person-option-mira')));
      await tester.tap(find.byKey(const ValueKey('person-picker-done')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(DraftComposer), findsNothing);
    },
  );

  testWidgets('capture actions keep Android 48dp touch targets', (
    tester,
  ) async {
    await pumpLuqa(tester);
    await tapTimelineAt(tester, const Offset(220, 520));
    for (final target in [
      find.byTooltip('Discard'),
      find.byKey(const ValueKey('save-draft-button')),
      find.byKey(const ValueKey('draft-all-categories')),
      find.byKey(const ValueKey('draft-people')),
    ]) {
      expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
    }
    final timeControl = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          widget.properties.label?.startsWith('Change times.') == true,
    );
    expect(tester.getSize(timeControl).height, greaterThanOrEqualTo(48));
  });

  testWidgets(
    'recent description shortcuts do not reintroduce archived categories',
    (tester) async {
      final repository = await pumpLuqa(tester);
      repository.categories.add(
        const Category(
          id: 'old',
          name: 'Legacy',
          colorValue: 0xff6543e8,
          archived: true,
        ),
      );
      repository.entries.add(
        TimeEntry(
          id: 'legacy',
          description: 'Legacy activity',
          categoryId: 'old',
          start: DateTime(2026, 8, 27, 14),
          end: DateTime(2026, 8, 27, 14, 30),
        ),
      );
      await tapTimelineAt(tester, const Offset(220, 520));
      await container(
        tester,
      ).read(timelineControllerProvider.notifier).refresh();
      await tester.enterText(
        find.byKey(const ValueKey('draft-description')),
        'Legacy',
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(DraftComposer),
          matching: find.text('Legacy activity'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'capture and its pickers remain usable with a keyboard on a narrow large-text phone',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpLuqa(tester, size: const Size(360, 800));
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      scope.read(timelineControllerProvider.notifier)
        ..beginDraft(DateTime(2026, 8, 27, 14), DateTime(2026, 8, 27, 15))
        ..categoriseDraft('master-thesis')
        ..tagDraft(['mira', 'jonas', 'tessa']);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byKey(const ValueKey('draft-category'))).height,
        lessThan(160),
      );
      expect(
        tester.getBottomRight(find.byKey(const ValueKey('draft-people'))).dy,
        lessThanOrEqualTo(tester.getBottomRight(find.byType(DraftComposer)).dy),
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('draft-all-categories')),
      );
      await tester.tap(find.byKey(const ValueKey('draft-all-categories')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final categorySearch = find.widgetWithText(TextField, 'Search or create');
      expect(tester.getBottomRight(categorySearch).dy, lessThanOrEqualTo(520));
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('draft-people')));
      await tester.tap(find.byKey(const ValueKey('draft-people')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester
            .getBottomRight(find.byKey(const ValueKey('person-picker-search')))
            .dy,
        lessThanOrEqualTo(520),
      );
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Discard'));
      await tester.tap(find.byTooltip('Discard'));
      await tester.pumpAndSettle();
      showEntryEditorSheet(
        tester.element(find.byType(Scaffold).first),
        title: 'Edit entry',
        description: 'Dinner together',
        categoryId: 'personal',
        start: DateTime(2026, 8, 27, 14),
        end: DateTime(2026, 8, 27, 15),
        canDelete: true,
        personIds: ['mira', 'jonas'],
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('editor-save-button')),
      );
      expect(
        tester
            .getBottomRight(find.byKey(const ValueKey('editor-save-button')))
            .dy,
        lessThanOrEqualTo(520),
      );
    },
  );

  testWidgets(
    'composer description follows an external draft edit without stale text',
    (tester) async {
      await pumpLuqa(tester);
      await tapTimelineAt(tester, const Offset(220, 520));
      await tester.enterText(
        find.byKey(const ValueKey('draft-description')),
        'First description',
      );
      container(tester)
          .read(timelineControllerProvider.notifier)
          .describeDraft('Changed in full editor');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('draft-description')))
            .controller!
            .text,
        'Changed in full editor',
      );
    },
  );

  testWidgets(
    'habit category linking excludes archives except the existing link',
    (tester) async {
      final repository = await pumpLuqa(tester);
      repository.categories.addAll([
        const Category(
          id: 'old',
          name: 'Legacy',
          colorValue: 0xff6543e8,
          archived: true,
        ),
        const Category(
          id: 'other-old',
          name: 'Other legacy',
          colorValue: 0xff6543e8,
          archived: true,
        ),
      ]);
      final context = tester.element(
        find.byType(DraftComposer).evaluate().isNotEmpty
            ? find.byType(DraftComposer)
            : find.byType(Scaffold).first,
      );
      final scope = ProviderScope.containerOf(context);
      await scope.read(timelineControllerProvider.notifier).refresh();
      await tester.pumpAndSettle();
      final focus = (await FakeHabitsRepository.sample().loadHabits())
          .firstWhere((habit) => habit.id == 'focus');
      showHabitEditorSheet(
        context,
        habit: focus.copyWith(categoryId: () => 'old'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Other legacy'), findsNothing);
      expect(find.text('Legacy'), findsOneWidget);
      expect(find.text('Personal'), findsOneWidget);
    },
  );

  testWidgets(
    'full editor removes named people directly and retains a selected archived category',
    (tester) async {
      final repository = await pumpLuqa(tester);
      repository.categories.addAll([
        const Category(
          id: 'old',
          name: 'Legacy',
          colorValue: 0xff6543e8,
          archived: true,
        ),
        const Category(
          id: 'other-old',
          name: 'Other legacy',
          colorValue: 0xff6543e8,
          archived: true,
        ),
      ]);
      repository.entries[2] = repository.entries[2].copyWith(
        categoryId: 'old',
        personIds: ['mira', 'jonas'],
      );
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      await scope.read(timelineControllerProvider.notifier).refresh();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gym').first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Remove Mira Hensel'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove Mira Hensel'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('editor-all-categories')));
      await tester.pumpAndSettle();
      expect(find.text('Legacy'), findsWidgets);
      expect(find.text('Other legacy'), findsNothing);
      await tester.tap(find.text('Legacy').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('editor-save-button')));
      await tester.pumpAndSettle();
      final saved = repository.entries.firstWhere((entry) => entry.id == 'gym');
      expect(saved.categoryId, 'old');
      expect(saved.personIds, ['jonas']);
    },
  );

  testWidgets('people picker puts recently tagged people before roster order', (
    tester,
  ) async {
    final repository = await pumpLuqa(tester);
    repository.entries[2] = repository.entries[2].copyWith(
      personIds: ['tessa'],
    );
    repository.entries[0] = repository.entries[0].copyWith(
      personIds: ['jonas'],
    );
    await tapTimelineAt(tester, const Offset(220, 520));
    await container(tester).read(timelineControllerProvider.notifier).refresh();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('draft-people')));
    await tester.pumpAndSettle();
    final tessa = tester
        .getTopLeft(find.byKey(const ValueKey('person-option-tessa')))
        .dy;
    final jonas = tester
        .getTopLeft(find.byKey(const ValueKey('person-option-jonas')))
        .dy;
    final mira = tester
        .getTopLeft(find.byKey(const ValueKey('person-option-mira')))
        .dy;
    expect(tessa, lessThan(jonas));
    expect(jonas, lessThan(mira));
  });

  testWidgets(
    'shortcuts rank actual usage and never offer archived or unused categories',
    (tester) async {
      final repository = await pumpLuqa(tester);
      repository.categories.add(
        const Category(
          id: 'old',
          name: 'Legacy',
          colorValue: 0xff6543e8,
          archived: true,
        ),
      );
      repository.entries.addAll([
        for (final id in ['food-2', 'food-3', 'old-1'])
          TimeEntry(
            id: id,
            description: 'Another block',
            categoryId: id == 'old-1' ? 'old' : 'food',
            start: DateTime(2026, 8, 26, 12),
            end: DateTime(2026, 8, 26, 13),
          ),
      ]);
      await tapTimelineAt(tester, const Offset(220, 520));
      await container(
        tester,
      ).read(timelineControllerProvider.notifier).refresh();
      await tester.pumpAndSettle();
      final food = find.byKey(const ValueKey('draft-category-shortcut-food'));
      expect(food, findsOneWidget);
      expect(
        find.byKey(const ValueKey('draft-category-shortcut-old')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('draft-category-shortcut-personal')),
        findsNothing,
      );
      expect(tester.getSize(food).height, greaterThanOrEqualTo(48));
      expect(
        tester.getTopLeft(food).dx,
        lessThan(
          tester
              .getTopLeft(
                find.byKey(const ValueKey('draft-category-shortcut-training')),
              )
              .dx,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('draft-all-categories')));
      await tester.pumpAndSettle();
      expect(find.text('Legacy'), findsNothing);
      expect(find.text('Personal'), findsOneWidget);
    },
  );

  testWidgets(
    'inline capture selects searchable categories and people without losing description',
    (tester) async {
      final repository = await pumpLuqa(tester);
      await tapTimelineAt(tester, const Offset(220, 520));
      await tester.enterText(
        find.byKey(const ValueKey('draft-description')),
        'Dinner together',
      );
      await tester.pumpAndSettle();
      expect(find.text('Category'), findsOneWidget);
      expect(find.text('With'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-all-categories')));
      await tester.pumpAndSettle();
      final search = find.widgetWithText(TextField, 'Search or create');
      expect(tester.widget<TextField>(search).autofocus, isFalse);
      await tester.enterText(search, 'Personal');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal').last);
      await tester.pumpAndSettle();
      expect(find.text('All categories'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-people')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('person-picker-search')),
        'mira',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('person-option-mira')));
      await tester.tap(find.byKey(const ValueKey('person-picker-done')));
      await tester.pumpAndSettle();
      expect(find.text('Mira Hensel'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove Mira Hensel'));
      await tester.pumpAndSettle();
      expect(
        container(tester).read(timelineControllerProvider).draft!.personIds,
        isEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('draft-people')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('person-option-jonas')));
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      expect(
        container(tester).read(timelineControllerProvider).draft!.personIds,
        isEmpty,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('draft-description')))
            .controller!
            .text,
        'Dinner together',
      );
      await tester.tap(find.byKey(const ValueKey('save-draft-button')));
      await tester.pumpAndSettle();
      expect(repository.entries.last.description, 'Dinner together');
      expect(repository.entries.last.categoryId, 'personal');
      expect(repository.entries.last.personIds, isEmpty);
    },
  );
}
