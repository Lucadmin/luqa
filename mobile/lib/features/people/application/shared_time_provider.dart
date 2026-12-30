import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/people/application/people_clock.dart';
import 'package:luqa/features/people/domain/calendar_days.dart';
import 'package:luqa/features/people/domain/people_math.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/data/remote_today_repository.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:luqa/features/today/domain/time_entry.dart';

/// Every block of time anybody was ever tagged on, as far as this device has
/// it.
///
/// The timeline screen only holds the three weeks around wherever it is
/// scrolled to. Reading "last seen" out of that made a dinner four weeks ago
/// count for nothing, and made the answer change when somebody scrolled.
final _taggedHistoryProvider = FutureProvider.autoDispose<List<TimeEntry>>((
  ref,
) async {
  final repository = ref.watch(todayRepositoryProvider);
  // Watched as the sign that something may have changed, whatever it was.
  final onScreen = ref.watch(
    timelineControllerProvider.select((state) => state.entries),
  );
  final now = ref.watch(peopleNowProvider);
  // Signed out there are no rows here, and a decade of somebody's timeline is
  // not worth asking the network for.
  if (repository is RemoteTodayRepository) return onScreen;
  try {
    final window = await repository.loadWindow(
      DateTime(now.year - 10),
      DateTime(now.year, now.month, now.day + 1),
    );
    return [
      for (final entry in window.entries)
        if (entry.hasPeople) entry,
    ];
  } on Object {
    return onScreen;
  }
});

/// The blocks that have actually happened: a dinner planned for Friday is not
/// a dinner yet.
final _togetherProvider = Provider<List<TimeEntry>>((ref) {
  final now = ref.watch(peopleNowProvider);
  final entries = {
    for (final entry
        in ref.watch(_taggedHistoryProvider).value ?? const <TimeEntry>[])
      entry.id: entry,
    // Laid over the top, so a tag just added counts at once.
    for (final entry in ref.watch(
      timelineControllerProvider.select((state) => state.entries),
    ))
      entry.id: entry,
  };
  return [
    for (final entry in entries.values)
      if (entry.hasPeople && calendarDaysBetween(now, entry.start) <= 0) entry,
  ];
});

/// The blocks of time somebody was tagged on, newest first.
///
/// Read from rows the device already holds, so this works offline.
final sharedEntriesProvider = Provider<List<TimeEntry> Function(String)>((ref) {
  final entries = ref.watch(_togetherProvider);
  return (personId) => [
    for (final entry in entries)
      if (entry.personIds.contains(personId)) entry,
  ]..sort((a, b) => b.start.compareTo(a.start));
});

/// When each person was really last seen.
///
/// The newest of: a date set by hand, the end of a timeline entry they were
/// tagged on, and the day of a bill shared with them. Money already knows you
/// had dinner together; it should not have to be typed twice.
final lastSeenProvider = Provider<DateTime? Function(Person)>((ref) {
  final now = ref.watch(peopleNowProvider);
  final entries = ref.watch(_togetherProvider);
  final overview = ref.watch(
    moneyControllerProvider.select((state) => state.overview),
  );

  bool hasHappened(DateTime day) => calendarDaysBetween(now, day) <= 0;

  final taggedAt = <String, DateTime>{};
  for (final entry in entries) {
    final end = entry.end;
    // Something under way that ends tomorrow has them seen today.
    final at = end != null && hasHappened(end) ? end : entry.start;
    for (final personId in entry.personIds) {
      final known = taggedAt[personId];
      if (known == null || at.isAfter(known)) taggedAt[personId] = at;
    }
  }

  final sharedAt = <String, DateTime>{};
  for (final balance in overview?.people ?? const []) {
    final day = balance.lastActivity;
    if (day == null) continue;
    final parsed = DateTime.tryParse(day);
    // A bill can be dated ahead, too: rent, a trip already booked.
    if (parsed != null && hasHappened(parsed)) sharedAt[balance.id] = parsed;
  }

  return (person) => effectiveLastSeen(
    person,
    taggedAt: taggedAt[person.id],
    sharedAt: sharedAt[person.id],
  );
});
