import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/habits/application/habits_controller.dart'
    show habitLookBackWeeks;
import 'package:luqa/features/habits/domain/habit.dart';
import 'package:luqa/features/habits/domain/habit_day.dart';
import 'package:luqa/features/habits/domain/habit_schedule.dart';
import 'package:luqa/features/habits/presentation/widgets/habit_glyph.dart';
import 'package:luqa/features/today/presentation/today_formatters.dart';

/// How each habit has actually been going.
///
/// A calendar per habit — weeks across, weekdays down — so a weekend that
/// keeps slipping is a visible row rather than something to work out. Days the
/// habit was not due are a dot rather than a miss: a habit due on Mondays has
/// not failed on a Tuesday.
class HabitInsights extends StatelessWidget {
  const HabitInsights({
    required this.habits,
    required this.facts,
    required this.todayDate,
    required this.weekStartsOn,
    super.key,
  });

  final List<Habit> habits;
  final HabitDayFacts facts;
  final String todayDate;
  final int weekStartsOn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final thisWeek = startOfWeek(parseDateKey(todayDate), weekStartsOn);
    final from = addDaysToKey(
      dateKeyOf(thisWeek),
      -7 * (habitLookBackWeeks - 1),
    );
    final stats = resolveHabitStats(
      habits: habits,
      from: from,
      to: todayDate,
      facts: facts,
      weekStartsOn: weekStartsOn,
    );
    final byHabit = {for (final stat in stats) stat.habitId: stat};
    const padding = EdgeInsets.fromLTRB(
      LuqaSpacing.lg,
      LuqaSpacing.sm,
      LuqaSpacing.lg,
      LuqaSpacing.section,
    );

    // Said once for the page. A column of habits each reporting nothing is
    // the same sentence repeated, and reads as a reproach.
    if (!stats.any((stat) => stat.fractions.values.any((f) => f > 0))) {
      return ListView(
        padding: padding,
        children: [
          Text(
            'Nothing logged yet.',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    }

    return ListView(
      padding: padding,
      children: [
        const LuqaSectionHeader('Last $habitLookBackWeeks weeks'),
        const _Legend(),
        for (var index = 0; index < habits.length; index++) ...[
          if (index > 0)
            const Divider(height: LuqaSpacing.xl)
          else
            const SizedBox(height: LuqaSpacing.xl),
          _HabitHistory(
            key: ValueKey('habit-history-${habits[index].id}'),
            habit: habits[index],
            stat: byHabit[habits[index].id]!,
            from: from,
            todayDate: todayDate,
          ),
        ],
      ],
    );
  }
}

class _HabitHistory extends StatelessWidget {
  const _HabitHistory({
    required this.habit,
    required this.stat,
    required this.from,
    required this.todayDate,
    super.key,
  });

  final Habit habit;
  final HabitStat stat;
  final String from;
  final String todayDate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // Nothing asked for yet is not "0 of 0".
    final done = stat.scheduled == 0
        ? null
        : '${stat.completed} of ${stat.scheduled}';
    // Only a run is worth naming. One day is not one, and a zero is a scold.
    final current = stat.streak >= 2
        ? '${stat.streak}${stat.streakIsOpen ? '+' : ''} in a row'
        : null;
    final runs = [
      ?current,
      if (stat.bestStreak >= 2 && stat.bestStreak > stat.streak)
        current == null
            ? 'Best run ${stat.bestStreak}'
            : 'best ${stat.bestStreak}',
    ].join(' · ');

    return Semantics(
      container: true,
      label: [
        habit.name,
        if (done != null) '$done done in the last $habitLookBackWeeks weeks',
        if (runs.isNotEmpty) runs,
      ].join(', '),
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HabitGlyph(habit: habit, size: 32),
              const SizedBox(width: LuqaSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      habit.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge,
                    ),
                    if (runs.isNotEmpty) Text(runs, style: quiet),
                  ],
                ),
              ),
              if (done != null) ...[
                const SizedBox(width: LuqaSpacing.sm),
                Text(
                  done,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: LuqaSpacing.sm),
          _Heatmap(
            habit: habit,
            fractions: stat.fractions,
            from: from,
            todayDate: todayDate,
          ),
        ],
      ),
    );
  }
}

/// What a square says, drawn the same way in the grid and in its key.
enum _Mark { done, part, open, notDue }

void _paintMark(
  Canvas canvas,
  Rect rect,
  _Mark mark, {
  required Color color,
  required Color ink,
  required Color muted,
  double fraction = 1,
}) {
  final shape = RRect.fromRectAndRadius(
    rect,
    const Radius.circular(LuqaRadii.indicator),
  );
  // Pale identity colours vanish on white, so the edge leans toward the ink.
  final edge = Paint()
    ..color = Color.lerp(color, ink, 0.3)!
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1;
  switch (mark) {
    case _Mark.done:
      canvas.drawRRect(shape, Paint()..color = color);
      canvas.drawRRect(shape.deflate(0.5), edge);
    case _Mark.part:
      // Filled from the bottom as far as the day got, which is readable
      // without telling two strengths of one colour apart.
      final height = rect.height * fraction.clamp(0.2, 0.8);
      canvas
        ..save()
        ..clipRRect(shape)
        ..drawRect(
          Rect.fromLTRB(
            rect.left,
            rect.bottom - height,
            rect.right,
            rect.bottom,
          ),
          Paint()..color = color,
        )
        ..restore()
        ..drawRRect(shape.deflate(0.5), edge);
    case _Mark.open:
      canvas.drawRRect(
        shape.deflate(0.5),
        Paint()
          ..color = muted.withValues(alpha: 0.6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    case _Mark.notDue:
      canvas.drawCircle(rect.center, 1.5, Paint()..color = muted);
  }
}

class _Heatmap extends StatelessWidget {
  const _Heatmap({
    required this.habit,
    required this.fractions,
    required this.from,
    required this.todayDate,
  });

  final Habit habit;
  final Map<String, double> fractions;
  final String from;
  final String todayDate;

  static const _initials = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
  static const _gap = 2.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final label = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 11,
      height: 1.1,
      color: theme.colorScheme.onSurfaceVariant,
    );
    // Rows grow with the text that names them.
    final row = math.max(12.0, scaler.scale(10) * 1.2);
    final gutter = scaler.scale(11) + LuqaSpacing.sm;
    final start = parseDateKey(from);
    final weeks = [
      for (var week = 0; week < habitLookBackWeeks; week++)
        DateTime(start.year, start.month, start.day + week * 7),
    ];
    // A month is named over the week its first day falls in. The first column
    // is named too, unless the next name would run into it.
    final months = <int, String>{
      for (var week = 0; week < weeks.length; week++)
        if (DateTime(
              weeks[week].year,
              weeks[week].month,
              weeks[week].day + 6,
            ).day <=
            7)
          week: shortDate(
            DateTime(weeks[week].year, weeks[week].month, weeks[week].day + 6),
          ).split(' ').last,
    };
    if (!months.keys.any((week) => week < 3)) {
      months[0] = shortDate(weeks.first).split(' ').last;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final column = (constraints.maxWidth - gutter) / weeks.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: row,
              width: double.infinity,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final month in months.entries)
                    Positioned(
                      left: gutter + month.key * column,
                      child: Text(month.value, style: label),
                    ),
                ],
              ),
            ),
            const SizedBox(height: LuqaSpacing.xxs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: gutter,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var day = 0; day < 7; day++)
                        SizedBox(
                          height: row + (day == 6 ? 0 : _gap),
                          child: day.isOdd
                              ? null
                              : Text(
                                  _initials[(weekdayIndex(start) + day) % 7],
                                  style: label,
                                ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: CustomPaint(
                    size: Size.fromHeight(7 * row + 6 * _gap),
                    painter: _HeatmapPainter(
                      start: start,
                      weeks: weeks.length,
                      row: row,
                      todayDate: todayDate,
                      created: dateKeyOf(habit.createdAt),
                      fractions: fractions,
                      color: Color(habit.colorValue),
                      ink: theme.colorScheme.onSurface,
                      muted: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _HeatmapPainter extends CustomPainter {
  const _HeatmapPainter({
    required this.start,
    required this.weeks,
    required this.row,
    required this.todayDate,
    required this.created,
    required this.fractions,
    required this.color,
    required this.ink,
    required this.muted,
  });

  final DateTime start;
  final int weeks;
  final double row;
  final String todayDate;
  final String created;
  final Map<String, double> fractions;
  final Color color;
  final Color ink;
  final Color muted;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = _Heatmap._gap;
    final column = size.width / weeks;
    for (var week = 0; week < weeks; week++) {
      for (var day = 0; day < 7; day++) {
        final key = dateKeyOf(
          DateTime(start.year, start.month, start.day + week * 7 + day),
        );
        if (key.compareTo(todayDate) > 0) continue;
        final fraction = fractions[key];
        // Before the habit existed there is nothing to say about a day.
        if (fraction == null && key.compareTo(created) < 0) continue;
        final rect = Rect.fromLTWH(
          week * column,
          day * (row + gap),
          // Weeks stand further apart than days, so a column reads as one.
          column - gap * 2,
          row,
        );
        _paintMark(
          canvas,
          rect,
          switch (fraction) {
            null => _Mark.notDue,
            >= 1 => _Mark.done,
            > 0 => _Mark.part,
            _ => _Mark.open,
          },
          color: color,
          ink: ink,
          muted: muted,
          fraction: fraction ?? 0,
        );
        if (key == todayDate) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              rect,
              const Radius.circular(LuqaRadii.indicator),
            ),
            Paint()
              ..color = ink
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_HeatmapPainter old) =>
      old.fractions != fractions ||
      old.todayDate != todayDate ||
      old.row != row ||
      old.color != color ||
      old.ink != ink;
}

/// The key to the four marks, once for every grid under it.
class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final muted = theme.colorScheme.onSurfaceVariant;
    return Wrap(
      spacing: LuqaSpacing.lg,
      runSpacing: LuqaSpacing.xs,
      children: [
        for (final (mark, name) in const [
          (_Mark.done, 'Done'),
          (_Mark.part, 'Part'),
          (_Mark.open, 'Not done'),
          (_Mark.notDue, 'Not due'),
        ])
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CustomPaint(
                size: const Size.square(12),
                painter: _LegendPainter(mark: mark, ink: ink, muted: muted),
              ),
              const SizedBox(width: LuqaSpacing.xs),
              Text(
                name,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 13,
                  color: muted,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _LegendPainter extends CustomPainter {
  const _LegendPainter({
    required this.mark,
    required this.ink,
    required this.muted,
  });

  final _Mark mark;
  final Color ink;
  final Color muted;

  @override
  void paint(Canvas canvas, Size size) => _paintMark(
    canvas,
    Offset.zero & size,
    mark,
    color: muted,
    ink: ink,
    muted: muted,
    fraction: 0.5,
  );

  @override
  bool shouldRepaint(_LegendPainter old) =>
      old.mark != mark || old.ink != ink || old.muted != muted;
}
