import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/presentation/widgets/capture_dock.dart';
import 'package:luqa/features/today/presentation/widgets/timeline_view.dart';

import '../helpers/pump_luqa.dart';

void main() {
  testWidgets('Timeline light', (tester) async {
    await pumpLuqa(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('today_light.png'),
    );
  });

  testWidgets('Timeline dark', (tester) async {
    await pumpLuqa(tester, themeMode: ThemeMode.dark);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('today_dark.png'),
    );
  });

  testWidgets('Composing a block on the grid', (tester) async {
    await pumpLuqa(tester);
    await tapTimelineAt(tester, const Offset(200, 560));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('draft_composer_light.png'),
    );
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('Running timer ${mode.name}', (tester) async {
      captureClock = () => fixedNow;
      addTearDown(() => captureClock = DateTime.now);
      await pumpLuqa(tester, themeMode: mode);
      await ProviderScope.containerOf(tester.element(find.byType(TimelineView)))
          .read(timelineControllerProvider.notifier)
          .startTimer(
            description: 'Reviewing the draft',
            categoryId: 'master-thesis',
            at: DateTime(2026, 8, 27, 14, 19),
          );
      // The live block breathes for ever, so this never settles.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1400));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('today_running_${mode.name}.png'),
      );
    });

    testWidgets('Narrow large text ${mode.name}', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpLuqa(tester, themeMode: mode, size: const Size(360, 800));
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('today_narrow_large_text_${mode.name}.png'),
      );
    });
  }
}
