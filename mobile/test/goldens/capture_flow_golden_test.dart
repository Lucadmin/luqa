import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/domain/category.dart';
import 'package:luqa/features/today/presentation/entry_editor_sheet.dart';
import '../helpers/pump_luqa.dart';

// Account-specific example data, not a default taxonomy in the product.
const _names = [
  'Arbeit & Karriere',
  'Eigene Projekte',
  'Studium & Lernen',
  'Sport & Bewegung',
  'Haushalt & Organisation',
  'Kochen & Essen',
  'Routine & Körperpflege',
  'Unterwegs',
  'Gespräche & Zusammensein',
  'Freizeit & Hobbys',
  'Medien & Scrollen',
  'Ruhe & Erholung',
];

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final narrow in [false, true]) {
      final variant = '${mode.name}${narrow ? '_narrow_large_text' : ''}';
      testWidgets('Capture selections $variant', (tester) async {
        if (narrow) {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        final repository = await pumpLuqa(
          tester,
          themeMode: mode,
          size: narrow ? const Size(360, 800) : const Size(412, 915),
        );
        repository.categories
          ..clear()
          ..addAll([
            for (var i = 0; i < _names.length; i++)
              Category(
                id: 'category-$i',
                name: _names[i],
                colorValue: 0xff6543e8,
              ),
          ]);
        repository.entries[0] = repository.entries[0].copyWith(
          categoryId: 'category-5',
        );
        repository.entries[1] = repository.entries[1].copyWith(
          categoryId: 'category-0',
        );
        repository.entries[2] = repository.entries[2].copyWith(
          categoryId: 'category-3',
        );
        final scope = ProviderScope.containerOf(
          tester.element(find.byType(MaterialApp)),
        );
        final controller = scope.read(timelineControllerProvider.notifier);
        await controller.refresh();
        controller
          ..beginDraft(DateTime(2026, 8, 27, 14), DateTime(2026, 8, 27, 15))
          ..describeDraft('Abendessen nach der Arbeit')
          ..categoriseDraft('category-8')
          ..tagDraft(['mira', 'jonas']);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('capture_selections_$variant.png'),
        );
      });
    }
    testWidgets('Full capture editor ${mode.name}', (tester) async {
      await pumpLuqa(tester, themeMode: mode);
      final context = tester.element(find.byType(Scaffold).first);
      showEntryEditorSheet(
        context,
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
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('capture_editor_${mode.name}.png'),
      );
    });
  }
}
