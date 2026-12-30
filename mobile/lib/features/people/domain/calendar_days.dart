/// How many calendar days lie between two dates, whatever the clock does.
///
/// Counted on UTC midnights rather than local ones. Subtracting local dates
/// measures hours, and the night the clocks go forward is only 23 of them —
/// zero whole days, which made every count that crossed it one short.
int calendarDaysBetween(DateTime earlier, DateTime later) => DateTime.utc(
  later.year,
  later.month,
  later.day,
).difference(DateTime.utc(earlier.year, earlier.month, earlier.day)).inDays;
