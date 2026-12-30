import 'package:flutter/material.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';

/// A workout's day, as short as it can be without becoming ambiguous.
///
/// The year is only dropped for the year we are in. A log that goes back
/// years otherwise reads as though every entry happened this season, which is
/// exactly what makes an old set impossible to place.
String gymDayLabel(BuildContext context, String dateKey, DateTime now) {
  final date = DateTime.tryParse(dateKey);
  if (date == null) return dateKey;
  final day = DateTime(date.year, date.month, date.day);
  // Counted in UTC, where every day is 24 hours. Local midnights are 23 apart
  // on the night the clocks go forward, and the day before would be "Today".
  final difference = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(date.year, date.month, date.day)).inDays;
  if (difference == 0) return 'Today';
  if (difference == 1) return 'Yesterday';
  final label = MaterialLocalizations.of(context).formatMediumDate(day);
  return day.year == now.year ? label : '$label, ${day.year}';
}

/// The same day with the year always shown, for lists that are read as
/// history rather than as recent activity.
String gymDatedLabel(BuildContext context, DateTime date) {
  final day = DateTime(date.year, date.month, date.day);
  return '${MaterialLocalizations.of(context).formatMediumDate(day)}, '
      '${day.year}';
}

/// The time of day a workout ended, in the reader's own clock format.
String gymTimeLabel(BuildContext context, DateTime at) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(at),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

/// How long a workout has been going, to the minute.
String gymElapsedLabel(Duration elapsed) {
  final minutes = elapsed.isNegative ? 0 : elapsed.inMinutes;
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60} h ${minutes % 60} min';
}

String gymExerciseCount(int count) =>
    '$count ${count == 1 ? 'exercise' : 'exercises'}';

String gymSetCount(int count) => '$count ${count == 1 ? 'set' : 'sets'}';

String gymReferenceSummary(GymExercisePoint? point) =>
    point == null ? '' : gymSetsSummary(point.sets);

/// Sets on one line. [raw], the way they were once typed, only stands in where
/// it could not be read as sets.
String gymSetsSummary(List<GymSet> sets, {String raw = ''}) =>
    sets.isEmpty ? raw : sets.map(formatGymSet).join(' · ');
