import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/habits/domain/habit_day.dart';
import 'package:luqa/features/habits/presentation/habit_formatters.dart';
import 'package:luqa/features/habits/presentation/widgets/habit_control.dart';
import 'package:luqa/features/habits/presentation/widgets/habit_glyph.dart';

/// One habit on the habits screen: what it is, where it has got to, and the
/// control to move it on.
///
/// The name opens the editor; only the control on the right changes anything.
/// Keeping those apart is what lets the whole row be a comfortable target for
/// the thing you came to do without a mis-tap costing you a check-in.
///
/// A plain row rather than a card: the list is one surface, and the right
/// edge is the one place that says how far along the day is.
class HabitRow extends StatelessWidget {
  const HabitRow({
    required this.day,
    required this.now,
    required this.onEdit,
    required this.onToggle,
    required this.onIncrement,
    required this.onDecrement,
    required this.onStart,
    required this.onStop,
    this.note,
    super.key,
  });

  final HabitDay day;
  final DateTime now;
  final VoidCallback onEdit;
  final VoidCallback onToggle;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;
  final VoidCallback onStart;
  final VoidCallback onStop;

  /// Said instead of the schedule, for a row that is not this day's own.
  final String? note;

  static const glyphSize = 40.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final subline = note ?? habitScheduleLine(day);
    final value = habitTimeValue(day, now);
    // At large text the time goes under the name, or the name has no room.
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: muted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Row(
      children: [
        Expanded(
          child: Semantics(
            button: true,
            label: [
              'Edit ${day.habit.name}',
              habitProgressSpoken(day, now),
              ?subline,
            ].join(', '),
            child: InkWell(
              onTap: onEdit,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 64),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    LuqaSpacing.lg,
                    LuqaSpacing.sm,
                    LuqaSpacing.sm,
                    LuqaSpacing.sm,
                  ),
                  child: ExcludeSemantics(
                    child: Row(
                      children: [
                        HabitGlyph(
                          habit: day.habit,
                          size: glyphSize,
                          faded: day.done,
                        ),
                        const SizedBox(width: LuqaSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                day.habit.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  // Done is quieter, so open ones are found
                                  // first.
                                  color: day.done
                                      ? muted
                                      : theme.colorScheme.onSurface,
                                  fontWeight: day.done
                                      ? FontWeight.w400
                                      : FontWeight.w600,
                                ),
                              ),
                              if (subline != null) Text(subline, style: quiet),
                              if (stacked && value != null)
                                Text(value, style: quiet),
                            ],
                          ),
                        ),
                        if (!stacked && value != null) ...[
                          const SizedBox(width: LuqaSpacing.sm),
                          Text(value, style: quiet),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: LuqaSpacing.md),
          child: HabitControl(
            day: day,
            now: now,
            actions: HabitActions(
              onToggle: onToggle,
              onIncrement: onIncrement,
              onDecrement: onDecrement,
              onStart: onStart,
              onStop: onStop,
            ),
          ),
        ),
      ],
    );
  }
}
