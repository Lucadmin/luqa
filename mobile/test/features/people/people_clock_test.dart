import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/people/application/people_clock.dart';

void main() {
  late DateTime time;

  ProviderContainer open() {
    final container = ProviderContainer(
      overrides: [peopleClockProvider.overrideWithValue(() => time)],
    );
    container.listen(peopleNowProvider, (_, _) {});
    return container;
  }

  testWidgets('today becomes tomorrow at midnight', (tester) async {
    // The process outlives the day. "In 8 days" stayed eight, and "saw them
    // today" wrote down the day the app happened to have been started.
    time = DateTime(2026, 8, 27, 23, 59);
    final container = open();
    expect(container.read(peopleNowProvider).day, 27);

    time = DateTime(2026, 8, 28, 0, 0, 1);
    await tester.pump(const Duration(minutes: 1, seconds: 1));
    expect(container.read(peopleNowProvider).day, 28);

    container.dispose();
  });

  testWidgets('and on coming back to an app that slept through it', (
    tester,
  ) async {
    time = DateTime(2026, 8, 27, 9);
    final container = open();
    expect(container.read(peopleNowProvider).day, 27);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    time = DateTime(2026, 8, 30, 9);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(container.read(peopleNowProvider).day, 30);

    container.dispose();
  });
}
