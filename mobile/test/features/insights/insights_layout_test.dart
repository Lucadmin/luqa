import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/insights/presentation/widgets/rhythm_wall.dart';
import 'package:luqa/features/today/domain/time_entry.dart';

import '../../helpers/pump_luqa.dart';

Future<void> _openTab(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.bar_chart_outlined));
  await tester.pumpAndSettle();
}

Future<void> _leaveForToday(WidgetTester tester) async {
  await tester.tap(find.text('Today').last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a block written without a signal is there on return', (
    tester,
  ) async {
    final timeline = await pumpLuqa(tester);
    await _openTab(tester);
    await tester.tap(find.byKey(rhythmColumnKey(DateTime(2026, 8, 24))));
    await tester.pumpAndSettle();
    expect(find.text('Nothing recorded'), findsOneWidget);

    await _leaveForToday(tester);
    // As an offline write leaves it: in the device's rows, with no sync round.
    timeline.entries.add(
      TimeEntry(
        id: 'offline',
        description: 'Written underground',
        categoryId: null,
        start: DateTime(2026, 8, 24, 9),
        end: DateTime(2026, 8, 24, 11, 7),
        personIds: const [],
      ),
    );
    await _openTab(tester);

    expect(find.text('Nothing recorded'), findsNothing);
    expect(find.text('2h 7m'), findsWidgets);
  });

  testWidgets('a habit ticked since is counted on return', (tester) async {
    await pumpLuqa(tester, historyDays: 10);
    await _openTab(tester);
    final read = find.bySemanticsLabel(RegExp(r'^Read, \d+ of \d+ done'));
    await tester.scrollUntilVisible(
      read,
      320,
      scrollable: find.byType(Scrollable),
    );
    final before = tester.getSemantics(read).label;

    await _leaveForToday(tester);
    await tester.tap(find.byKey(const ValueKey('habit-control-read')));
    await tester.pumpAndSettle();
    await _openTab(tester);

    expect(tester.getSemantics(read).label, isNot(before));
  });

  testWidgets('the hint goes once a day has been read', (tester) async {
    await pumpLuqa(tester, historyDays: 10);
    await _openTab(tester);
    expect(find.text('Tap a day'), findsOneWidget);

    await tester.tap(find.byKey(rhythmColumnKey(DateTime(2026, 8, 25))));
    await tester.pumpAndSettle();
    expect(find.text('Tap a day'), findsNothing);

    await tester.tap(find.text('Whole week'));
    await tester.pumpAndSettle();
    expect(find.text('Tracked'), findsOneWidget);
    expect(find.text('Tap a day'), findsNothing);
  });

  testWidgets('a finished week is compared with the week before', (
    tester,
  ) async {
    await pumpLuqa(tester, historyDays: 40);
    await _openTab(tester);
    await tester.tap(find.byKey(const ValueKey('insights-previous')));
    await tester.pumpAndSettle();

    expect(find.textContaining('by now'), findsNothing);
    expect(find.textContaining('the week before'), findsWidgets);
  });

  testWidgets('the tab holds at 360 wide with text at double size', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpLuqa(tester, size: const Size(360, 780), historyDays: 70);
    // Today's own overflows, if any, belong to Today.
    tester.takeException();
    await _openTab(tester);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('12 weeks'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (var page = 0; page < 6; page++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
