import 'package:flutter/material.dart';
import 'package:luqa/features/habits/presentation/widgets/habit_glyph.dart';
import 'package:luqa/features/insights/application/insights_habits_provider.dart';
import 'package:luqa/features/insights/presentation/insights_formatters.dart';
import 'package:luqa/features/insights/presentation/widgets/insight_row.dart';

/// How the habits held up, against what the schedule actually asked for.
///
/// The denominator is the days a habit was due, not the days in the span. A
/// habit due on Mondays has not failed on a Tuesday, and a bar that said
/// otherwise would be inventing misses.
class HabitConsistencyList extends StatelessWidget {
  const HabitConsistencyList({required this.entries, super.key});

  final List<HabitConsistency> entries;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final HabitConsistency(:habit, :stat) in entries)
          InsightRow(
            leading: HabitGlyph(habit: habit, size: 32),
            name: habit.name,
            value: '${stat.completed} of ${stat.scheduled}',
            fraction: stat.rate,
            color: Color(habit.colorValue),
            detail: stat.streak > 1 ? '${stat.streak} in a row' : null,
            semanticsLabel:
                '${habit.name}, ${stat.completed} of ${stat.scheduled} done, '
                '${percent(stat.rate)}'
                '${stat.streak > 1 ? ', ${stat.streak} in a row' : ''}',
          ),
      ],
    );
  }
}
