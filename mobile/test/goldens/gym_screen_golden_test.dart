import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_gym_repository.dart';
import '../helpers/pump_luqa.dart';

Future<void> _openGym(
  WidgetTester tester, {
  required ThemeMode themeMode,
  bool training = true,
}) async {
  await pumpLuqa(
    tester,
    themeMode: themeMode,
    gymRepository: FakeGymRepository.week(training: training),
  );
  await tester.tap(find.byIcon(Icons.fitness_center_outlined));
  await tester.pumpAndSettle();
}

Future<void> _openWorkout(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) async {
  await _openGym(tester, themeMode: themeMode);
  await tester.tap(find.text('Continue workout'));
  await tester.pumpAndSettle();
}

Future<void> _openHistory(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) => pumpLuqa(
  tester,
  themeMode: themeMode,
  gymRepository: FakeGymRepository.week(),
  initialLocation: '/gym/exercises/lat-pulldown/history',
);

Future<void> _matches(String name) =>
    expectLater(find.byType(MaterialApp), matchesGoldenFile('gym_$name.png'));

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    final theme = mode.name;

    testWidgets('Gym overview $theme', (tester) async {
      await _openGym(tester, themeMode: mode);
      await _matches('overview_$theme');
    });

    testWidgets('Gym start state $theme', (tester) async {
      await _openGym(tester, themeMode: mode, training: false);
      await _matches('start_$theme');
    });

    testWidgets('Active workout $theme', (tester) async {
      await _openWorkout(tester, themeMode: mode);
      await _matches('workout_$theme');
    });

    testWidgets('Exercise history $theme', (tester) async {
      await _openHistory(tester, themeMode: mode);
      await _matches('history_$theme');
    });
  }
}
