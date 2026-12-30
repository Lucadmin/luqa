import 'package:flutter/material.dart';
import 'package:luqa/features/money/domain/money_models.dart';

/// Asks which day a bill or a payback happened on, starting from the one it
/// has. Null when the user backs out.
///
/// The range is five years back and the end of this one, stretched to take in
/// the day already on the bill: the picker refuses to open on a date outside
/// its range, and an old bill is still one that can be opened and corrected.
Future<String?> pickMoneyDate(
  BuildContext context, {
  required String dateKey,
  required DateTime now,
}) async {
  final current = moneyDateFromKey(dateKey);
  final earliest = DateTime(now.year - 5);
  final latest = DateTime(now.year + 1);
  final picked = await showDatePicker(
    context: context,
    initialDate: current,
    firstDate: current.isBefore(earliest) ? current : earliest,
    lastDate: current.isAfter(latest) ? current : latest,
  );
  return picked == null ? null : moneyDateKey(picked);
}
