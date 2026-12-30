import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/today/domain/time_entry.dart';
import 'package:luqa/features/today/domain/timeline_geometry.dart';

TimeEntry _entry(DateTime start, DateTime? end) => TimeEntry(
  id: '$start',
  description: 'Work',
  categoryId: null,
  start: start,
  end: end,
);

/// Dart takes its time zone from the machine, so these say something only
/// where the clocks change on these dates. Elsewhere they still have to hold.
void main() {
  final spring = DateTime(2026, 3, 29); // 02:00 becomes 03:00
  final autumn = DateTime(2026, 10, 25); // 03:00 becomes 02:00

  for (final (name, day) in [
    ('the 23-hour day', spring),
    ('the 25-hour day', autumn),
    ('an ordinary day', DateTime(2026, 8, 27)),
  ]) {
    group('on $name', () {
      test('a block sits at the hour its clock says', () {
        final laidOut = layOutEntries(
          [
            _entry(
              DateTime(day.year, day.month, day.day, 10),
              DateTime(day.year, day.month, day.day, 11, 30),
            ),
          ],
          day,
          day,
        ).single;

        expect(laidOut.startMin, 10 * 60);
        expect(laidOut.endMin, 11 * 60 + 30);
      });

      test('a block ending at midnight fills the day and stays in it', () {
        final block = _entry(
          DateTime(day.year, day.month, day.day, 22),
          addDays(day, 1),
        );

        final laidOut = layOutEntries([block], day, day).single;
        expect(laidOut.endMin, minutesPerDay);
        expect(laidOut.clippedBottom, isFalse);
        expect(layOutEntries([block], addDays(day, 1), day), isEmpty);
      });

      test('a gap filled covers the hours it was drawn over', () {
        DateTime at(int hour) => DateTime(day.year, day.month, day.day, hour);
        final gap = computeGaps(
          [_entry(at(8), at(9)), _entry(at(12), at(13))],
          const [],
          day,
          day,
          isToday: false,
        ).single;

        expect(minutesToDate(day, gap.startMin), at(9));
        expect(minutesToDate(day, gap.endMin), at(12));
      });

      test('an instant and its place on the grid agree', () {
        for (final hour in [0, 1, 4, 9, 15, 23]) {
          final at = DateTime(day.year, day.month, day.day, hour, 20);
          expect(minutesSinceMidnight(at), hour * 60 + 20);
          expect(minutesToDate(day, minutesSinceMidnight(at)), at);
        }
      });

      test('the logical day turns when the clock says three', () {
        expect(
          startOfLogicalDay(DateTime(day.year, day.month, day.day, 3, 10)),
          day,
        );
        // The later 02:30 on the long night, the only one elsewhere.
        final early = DateTime(
          day.year,
          day.month,
          day.day,
          4,
        ).subtract(const Duration(minutes: 90));
        if (early.hour < 3) expect(startOfLogicalDay(early), addDays(day, -1));
      });
    });
  }

  group('the stretch nobody logged', () {
    DateTime at(int hour, int minute) => DateTime(2026, 8, 27, hour, minute);

    test('runs from the last block to now', () {
      final stretch = unloggedStretch([
        _entry(at(9, 0), at(10, 0)),
        _entry(at(12, 0), at(13, 40)),
      ], at(15, 2));

      expect(stretch, (start: at(13, 40), end: at(15, 0)));
    });

    test('never reaches back across the block that just ended', () {
      final stretch = unloggedStretch([
        _entry(at(12, 0), at(13, 0)),
        // Stopped a minute ago, which is after "now" once that is rounded.
        _entry(at(13, 0), at(15, 1)),
      ], at(15, 2));

      expect(stretch, (start: at(14, 30), end: at(15, 0)));
    });

    test('is the last half hour when the last block is long gone', () {
      final stretch = unloggedStretch([_entry(at(6, 0), at(7, 0))], at(15, 2));

      expect(stretch, (start: at(14, 30), end: at(15, 0)));
    });

    test('ignores a block planned for later', () {
      final stretch = unloggedStretch([
        _entry(at(13, 0), at(14, 0)),
        _entry(at(18, 0), at(19, 0)),
      ], at(15, 2));

      expect(stretch.start, at(14, 0));
    });
  });
}
