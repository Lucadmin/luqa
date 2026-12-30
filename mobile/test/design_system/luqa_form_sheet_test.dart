import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/design_system/luqa_form_sheet.dart';
import 'package:luqa/design_system/luqa_theme.dart';

Future<void> _open(WidgetTester tester, {required bool isDirty}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: LuqaTheme.light,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showLuqaFormSheet<void>(
            context,
            builder: (_) => LuqaFormSheet(
              title: 'New thing',
              actionLabel: 'Add',
              onAction: () {},
              isDirty: isDirty,
              child: const TextField(),
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  for (final (name, leave) in <(String, Future<void> Function(WidgetTester))>[
    ('the close button', (tester) => tester.tap(find.byTooltip('Close'))),
    ('a tap outside', (tester) => tester.tapAt(const Offset(20, 20))),
    ('Back', (tester) => tester.binding.handlePopRoute()),
  ]) {
    testWidgets('$name asks before losing what was typed', (tester) async {
      await _open(tester, isDirty: true);

      await leave(tester);
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('New thing'), findsOneWidget);

      await leave(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('New thing'), findsNothing);
    });
  }

  testWidgets('dragging it does not throw it away', (tester) async {
    await _open(tester, isDirty: true);
    await tester.drag(find.text('New thing'), const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(find.text('New thing'), findsOneWidget);
  });

  testWidgets('an untouched sheet closes without a question', (tester) async {
    await _open(tester, isDirty: false);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('New thing'), findsNothing);
    expect(find.text('Discard changes?'), findsNothing);
  });
}
