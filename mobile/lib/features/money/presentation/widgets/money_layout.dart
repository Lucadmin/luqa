import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/presentation/money_formatters.dart';

/// The few layout pieces every money screen shares.

/// Past this text size a row stops fitting side by side on a phone, and what
/// sat beside a name goes under it instead.
bool moneyStacked(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.3;

/// The month above the first row that belongs to it, so a history reads as one
/// continuous record rather than a series of blocks.
class MoneyMonthHeading extends StatelessWidget {
  const MoneyMonthHeading(this.label, {this.first = false, super.key});

  final String label;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        top: first ? LuqaSpacing.xs : LuqaSpacing.xl,
        bottom: LuqaSpacing.xs,
      ),
      child: Semantics(
        header: true,
        child: Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// The day of a row. The month is the heading above it, so only the day and
/// the weekday are left to say.
class MoneyDateColumn extends StatelessWidget {
  const MoneyDateColumn({required this.dateKey, required this.now, super.key});

  final String dateKey;
  final DateTime now;

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = DateTime.tryParse(dateKey);
    return SizedBox(
      width: MediaQuery.textScalerOf(context).scale(32),
      child: date == null
          ? null
          : Semantics(
              label: moneyDayLabel(context, dateKey, now),
              excludeSemantics: true,
              child: Column(
                children: [
                  Text(
                    '${date.day}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    _weekdays[date.weekday - 1],
                    maxLines: 1,
                    softWrap: false,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
