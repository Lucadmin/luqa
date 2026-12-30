import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/features/people/domain/calendar_days.dart';

/// The time, asked for rather than remembered.
final peopleClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// "Now" as the People tab sees it, so a test can pin the day a birthday is
/// counted down from.
///
/// Good for the day, not for the minute. A provider is evaluated once and kept
/// for the life of the process, and a phone keeps a process for days: the
/// countdown stood still, and "saw them today" recorded the day the app was
/// started. So it is asked again at midnight — and on coming back to the
/// foreground, because a sleeping phone does not run timers.
final peopleNowProvider = Provider<DateTime>((ref) {
  final clock = ref.watch(peopleClockProvider);
  final now = clock();

  final midnight = Timer(
    DateTime(now.year, now.month, now.day + 1).difference(now),
    ref.invalidateSelf,
  );
  final lifecycle = AppLifecycleListener(
    onResume: () {
      if (calendarDaysBetween(now, clock()) != 0) ref.invalidateSelf();
    },
  );
  ref.onDispose(() {
    midnight.cancel();
    lifecycle.dispose();
  });
  return now;
});
