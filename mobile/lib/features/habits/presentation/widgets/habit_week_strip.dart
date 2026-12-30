import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/habits/domain/habit.dart';
import 'package:luqa/features/habits/domain/habit_day.dart';
import 'package:luqa/features/habits/domain/habit_schedule.dart';
import 'package:luqa/features/today/presentation/today_formatters.dart';

/// The selected day, the week around it, and how much of each day was done.
///
/// One small bar a day is the point: a week you can read at a glance is what
/// turns a list of today's habits into a sense of how the week is going,
/// without a chart or a second screen.
class HabitWeekStrip extends StatelessWidget {
  const HabitWeekStrip({
    required this.label,
    required this.selectedDate,
    required this.todayDate,
    required this.habits,
    required this.facts,
    required this.weekStartsOn,
    required this.onSelect,
    required this.onShiftWeek,
    super.key,
  });

  /// What the selected day is called.
  final String label;
  final String selectedDate;
  final String todayDate;
  final List<Habit> habits;
  final HabitDayFacts facts;
  final int weekStartsOn;
  final ValueChanged<String> onSelect;
  final ValueChanged<int> onShiftWeek;

  static const _letters = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];

  @override
  Widget build(BuildContext context) {
    final start = startOfWeek(parseDateKey(selectedDate), weekStartsOn);
    final days = [
      for (var offset = 0; offset < 7; offset++)
        DateTime(start.year, start.month, start.day + offset),
    ];

    return Column(
      children: [
        // The arrows sit above the days rather than beside them, which leaves
        // the seven of them the whole width to be tapped in.
        Padding(
          padding: const EdgeInsets.only(
            left: LuqaSpacing.lg,
            right: LuqaSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(child: LuqaSectionHeader(label)),
              IconButton(
                tooltip: 'Previous week',
                onPressed: () => onShiftWeek(-7),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              IconButton(
                tooltip: 'Next week',
                onPressed: () => onShiftWeek(7),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.sm),
          child: Row(
            children: [for (final date in days) Expanded(child: _cell(date))],
          ),
        ),
      ],
    );
  }

  Widget _cell(DateTime date) {
    final key = dateKeyOf(date);
    // Resolved over all the habits at once: which days a rolling interval is
    // due on depends on the days around it.
    final due = resolveHabitDay(
      habits: habits,
      dateKey: key,
      facts: facts,
      weekStartsOn: weekStartsOn,
    );
    return _DayCell(
      date: date,
      letter: _letters[weekdayIndex(date)],
      selected: key == selectedDate,
      isToday: key == todayDate,
      isFuture: key.compareTo(todayDate) > 0,
      done: due.where((day) => day.done).length,
      due: due.length,
      onTap: () => onSelect(key),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.letter,
    required this.selected,
    required this.isToday,
    required this.isFuture,
    required this.done,
    required this.due,
    required this.onTap,
  });

  final DateTime date;
  final String letter;
  final bool selected;
  final bool isToday;
  final bool isFuture;
  final int done;
  final int due;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final circle = MediaQuery.textScalerOf(context).scale(28);

    return Semantics(
      button: true,
      selected: selected,
      label: [
        fullDate(date),
        if (isToday) 'today',
        if (due == 0)
          'nothing due'
        else if (isFuture)
          '$due planned'
        else
          '$done of $due done',
      ].join(', '),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(LuqaRadii.control),
        child: ExcludeSemantics(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 1),
            padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.sm),
            decoration: BoxDecoration(
              color: selected ? palette.raised : Colors.transparent,
              border: Border.all(
                color: selected
                    ? theme.colorScheme.onSurface
                    : Colors.transparent,
                width: 1.5,
              ),
              borderRadius: BorderRadius.circular(LuqaRadii.control),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  letter,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: LuqaSpacing.xs),
                Container(
                  width: circle,
                  height: circle,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isToday
                        ? theme.colorScheme.primary
                        : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${date.day}',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: isToday
                            ? theme.colorScheme.onPrimary
                            : theme.colorScheme.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: LuqaSpacing.sm),
                // A day still to come has nothing to have missed, so it
                // carries no empty bar.
                SizedBox(
                  width: 24,
                  height: 8,
                  child: due == 0 || isFuture
                      ? null
                      : DayProgressBar(fraction: done / due),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Empty, part full or full, told apart by shape rather than by colour.
class DayProgressBar extends StatelessWidget {
  const DayProgressBar({required this.fraction, super.key});

  final double fraction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.onSurfaceVariant),
        borderRadius: BorderRadius.circular(LuqaRadii.indicator),
      ),
      child: FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: fraction.clamp(0, 1).toDouble(),
        heightFactor: 1,
        child: ColoredBox(color: theme.colorScheme.onSurface),
      ),
    );
  }
}
