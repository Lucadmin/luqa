import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/people/domain/people_math.dart';
import 'package:luqa/features/people/domain/person.dart';

/// Counting days on a calendar rather than in hours.
///
/// These only bite where the clocks change, so they are worth running with
/// `TZ=Europe/Berlin` (which is where the phone is) as well as wherever the
/// machine happens to be. In UTC they pass trivially.
void main() {
  Person person({Birthday? birthday, int? cadenceDays, DateTime? lastSeenAt}) =>
      Person(
        id: 'p',
        name: 'P',
        colorValue: 0xFF2563EB,
        emoji: null,
        defaultPercent: null,
        order: 0,
        archived: false,
        birthday: birthday,
        cadenceDays: cadenceDays,
        lastSeenAt: lastSeenAt,
      );

  int trueDays(DateTime from, DateTime to) => DateTime.utc(
    to.year,
    to.month,
    to.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

  test('a countdown is right on both sides of a clock change', () {
    // The night the clocks go forward is 23 hours long, and 23 hours is zero
    // whole days: "tomorrow" read "today", and every birthday from spring to
    // autumn was a day short when counted from winter.
    for (final from in [
      DateTime(2026, 1, 15),
      DateTime(2026, 3, 28),
      DateTime(2026, 3, 29),
      DateTime(2026, 10, 24),
      DateTime(2026, 12, 30),
    ]) {
      for (var ahead = 0; ahead < 365; ahead += 1) {
        final day = DateTime(from.year, from.month, from.day + ahead);
        if (day.month == 2 && day.day == 29) continue;
        expect(
          Birthday(month: day.month, day: day.day).daysUntil(from),
          trueDays(from, day),
          reason: 'from $from to $day',
        );
      }
    }
  });

  test('elapsed days are right across the same night', () {
    final overdue = overdueContacts([
      person(cadenceDays: 1, lastSeenAt: DateTime(2026, 3, 1, 20)),
    ], DateTime(2026, 4, 1, 9)).single;
    expect(overdue.daysSince, 31);
  });

  group('what the birthday line claims', () {
    test(
      'a 29 February birthday counts to 1 March, and turns the right age',
      () {
        const leapling = Birthday(month: 2, day: 29, year: 2000);
        expect(leapling.daysUntil(DateTime(2027, 2, 28)), 1);
        expect(leapling.daysUntil(DateTime(2027, 3, 1)), 0);
        expect(leapling.ageOnNext(DateTime(2027, 3, 1)), 27);
        expect(leapling.daysUntil(DateTime(2027, 3, 2)), 364);
        expect(leapling.ageOnNext(DateTime(2027, 3, 2)), 28);
      },
    );

    test('the year wraps without losing a day or a year', () {
      const newYear = Birthday(month: 1, day: 1, year: 1990);
      expect(newYear.daysUntil(DateTime(2026, 12, 31, 23, 59)), 1);
      expect(newYear.ageOnNext(DateTime(2026, 12, 31)), 37);
    });

    test('nobody turns zero, or less', () {
      // The day somebody is born, and a year mistyped into the future. Both
      // read as a sum rather than as an age.
      const today = Birthday(month: 8, day: 27, year: 2026);
      expect(today.ageOnNext(DateTime(2026, 8, 27)), isNull);
      expect(today.ageOnNext(DateTime(2026, 8, 28)), 1);
      const future = Birthday(month: 12, day: 31, year: 2027);
      expect(future.ageOnNext(DateTime(2026, 8, 27)), isNull);
    });
  });
}
