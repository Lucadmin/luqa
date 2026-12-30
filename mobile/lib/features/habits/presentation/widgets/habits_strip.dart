import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/habits/application/habits_controller.dart';
import 'package:luqa/features/habits/domain/habit.dart';
import 'package:luqa/features/habits/domain/habit_day.dart';
import 'package:luqa/features/habits/presentation/habit_formatters.dart';
import 'package:luqa/features/habits/presentation/habit_icons.dart';
import 'package:luqa/features/habits/presentation/widgets/habit_control.dart';
import 'package:luqa/features/habits/presentation/widgets/habit_ring.dart';

/// The habits of the day the timeline is showing, as one scrolling line of
/// rings.
///
/// This is where habits are actually kept up: in the middle of logging the
/// day, not on a screen you have to remember to visit. A ring is a whole
/// interaction — the icon and colour to know which it is, the arc to read how
/// far it has got, a thumb-sized target to move it on — and the row ends with
/// the day's tally, which is also the way through to everything else about
/// them. The names are in the tooltip and the semantics: the row is part of
/// the header, not a second toolbar.
///
/// It belongs to the day on screen behind it. Scroll the timeline back to
/// Tuesday and this is Tuesday's line: what was due then, how it went, and a
/// tap that lands on Tuesday.
class HabitsStrip extends ConsumerStatefulWidget {
  const HabitsStrip({required this.now, super.key});

  /// The screen's clock, which advances once a minute.
  ///
  /// Enough for everything on this row except a running ring, which gets a
  /// faster one of its own below — see [_HabitsStripState._ticking].
  final DateTime now;

  static const height = 48.0;

  @override
  ConsumerState<HabitsStrip> createState() => _HabitsStripState();
}

class _HabitsStripState extends ConsumerState<HabitsStrip> {
  Timer? _ticker;
  late DateTime _now = widget.now;

  @override
  void didUpdateWidget(HabitsStrip old) {
    super.didUpdateWidget(old);
    // The screen's minute is the floor: a second-hand of our own may be ahead
    // of it, but it is never behind.
    if (widget.now.isAfter(_now)) _now = widget.now;
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// Runs a clock only while there is something on the row that moves.
  ///
  /// A duration habit's ring fills continuously, and on the screen's own
  /// minute clock it would sit visibly still for the best part of a minute —
  /// which reads as broken rather than as running. The rest of the time this
  /// row has no business rebuilding sixty times a minute, so it does not.
  void _ticking(bool running) {
    if (running == (_ticker != null)) return;
    if (!running) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(habitsControllerProvider);
    final controller = ref.read(habitsControllerProvider.notifier);
    final days = state.stripDay;

    _ticking(days.any((day) => day.isRunning));

    // The height is held through the first load rather than collapsed, so the
    // timeline underneath does not jump down the moment the cache answers.
    if (state.isLoading && days.isEmpty) {
      return const SizedBox(height: HabitsStrip.height);
    }

    return SizedBox(
      height: HabitsStrip.height,
      child: Row(
        children: [
          Expanded(
            child: days.isEmpty
                ? _NothingDue(hasHabits: state.habits.isNotEmpty)
                : ListView.builder(
                    scrollDirection: Axis.horizontal,
                    // A ring is 40 in a 48 target, so this puts the first one
                    // on the page inset.
                    padding: const EdgeInsets.only(left: LuqaSpacing.md),
                    itemCount: days.length,
                    itemBuilder: (context, index) {
                      final day = days[index];
                      // The day on screen, not today: this line belongs to the
                      // grid behind it, and a tap has to land on the day the
                      // person tapping it can see.
                      final dateKey = state.stripDate;
                      return _HabitMark(
                        key: ValueKey('habit-chip-${day.id}'),
                        day: day,
                        now: _now,
                        actions: HabitActions(
                          onToggle: () =>
                              controller.toggle(day.id, dateKey: dateKey),
                          onIncrement: () =>
                              controller.increment(day.id, dateKey: dateKey),
                          onDecrement: () =>
                              controller.decrement(day.id, dateKey: dateKey),
                          onStart: () =>
                              controller.startTimer(day.id, dateKey: dateKey),
                          onStop: () =>
                              controller.stopTimer(day.id, dateKey: dateKey),
                        ),
                      );
                    },
                  ),
          ),
          // Outside the scroll rather than at the end of it. The tally and the
          // way through to the rest of habits are the two things on this line
          // that have to be reachable without reading it.
          _DayTally(
            done: state.stripDoneCount,
            total: days.length,
            hasHabits: state.habits.isNotEmpty,
            isToday: state.stripIsToday,
          ),
        ],
      ),
    );
  }
}

/// One habit, and the gesture that moves it on.
///
/// Not done, its icon sits in an arc of its own colour showing how far it has
/// got. Done, the disc fills: a change of shape as well as of colour.
class _HabitMark extends StatelessWidget {
  const _HabitMark({
    required this.day,
    required this.now,
    required this.actions,
    super.key,
  });

  final HabitDay day;
  final DateTime now;
  final HabitActions actions;

  static const _ring = 40.0;
  static const _disc = 30.0;

  String get _progress {
    final habit = day.habit;
    return switch (habit.goalType) {
      HabitGoalType.task => day.done ? 'done' : 'not done',
      HabitGoalType.count => '${day.count} of ${habit.targetCount}',
      HabitGoalType.time =>
        '${habitDuration(day.liveSeconds(now))} of '
            '${habitDuration(habit.targetSeconds)}'
            '${day.isRunning ? ', running' : ''}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final action = actions.primaryFor(day);
    final colour = Color(day.habit.colorValue);
    final onLongPress = action.onLongPress;
    final done = day.isDoneAt(now);
    final name = day.habit.name;

    return Semantics(
      button: true,
      label: '$name, $_progress. ${action.label}',
      child: Tooltip(
        message: '$name · $_progress',
        excludeFromSemantics: true,
        child: InkResponse(
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            action.onTap();
          },
          onLongPress: onLongPress == null
              ? null
              : () {
                  unawaited(HapticFeedback.mediumImpact());
                  onLongPress();
                },
          radius: 24,
          child: SizedBox.square(
            dimension: HabitsStrip.height,
            child: Center(
              child: ExcludeSemantics(
                child: KeyedSubtree(
                  key: ValueKey('habit-control-${day.id}'),
                  child: HabitRing(
                    fraction: day.liveFraction(now),
                    color: colour,
                    size: _ring,
                    stroke: 2.5,
                    child: AnimatedContainer(
                      duration: LuqaMotion.state,
                      curve: LuqaMotion.curve,
                      width: _disc,
                      height: _disc,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: done ? colour : colour.withValues(alpha: 0),
                      ),
                      child: Icon(
                        // A running timer says what the tap does to it.
                        day.isRunning
                            ? Icons.pause_rounded
                            : habitIconFor(day.habit.icon),
                        size: 18,
                        color: done ? _inkOn(colour) : colour,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Ink that stays legible on a habit's own colour, whichever was picked.
  static Color _inkOn(Color colour) =>
      ThemeData.estimateBrightnessForColor(colour) == Brightness.dark
      ? Colors.white
      : LuqaColors.lightInk;
}

/// The day with habits but none of them due on it.
class _NothingDue extends StatelessWidget {
  const _NothingDue({required this.hasHabits});

  final bool hasHabits;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(left: LuqaSpacing.lg),
        child: Text(
          // With no habits at all this line is the invitation to make one, so
          // it says what to do rather than reporting that there is nothing.
          hasHabits ? 'Nothing due' : 'Add a habit',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// How the day is going, and the way through to the rest of habits.
///
/// Smaller than the habits beside it and carrying a number, so the tally reads
/// as the sum of the line instead of as one more habit on the end of it.
class _DayTally extends StatelessWidget {
  const _DayTally({
    required this.done,
    required this.total,
    required this.hasHabits,
    required this.isToday,
  });

  final int done;
  final int total;
  final bool hasHabits;

  /// A tally for a day the timeline was scrolled to is drawn muted rather than
  /// in Luqa purple, so a number that is not about today never looks like it
  /// is. The header directly above already names the day; this only has to
  /// avoid contradicting it.
  final bool isToday;

  static const _diameter = 32.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final complete = total > 0 && done == total;
    final muted = theme.colorScheme.onSurfaceVariant;
    final accent = isToday ? theme.colorScheme.primary : muted;

    // Terse on purpose: the full sentence is in the semantics label.
    final Widget centre;
    if (total == 0) {
      centre = Icon(
        hasHabits ? Icons.checklist_rounded : Icons.add_rounded,
        size: 15,
        color: muted,
      );
    } else if (complete) {
      centre = Icon(Icons.check_rounded, size: 16, weight: 700, color: accent);
    } else {
      // The ring does not grow with the text, so the figure inside it only
      // grows as far as it fits.
      centre = MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Text(
          '$done/$total',
          style: theme.textTheme.labelSmall?.copyWith(
            color: accent,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );
    }

    final label = switch ((total, hasHabits)) {
      (0, false) => 'Add a habit',
      (0, true) => 'Habits, nothing due',
      _ => 'Habits, $done of $total done',
    };

    return Semantics(
      button: true,
      label: label,
      child: Padding(
        padding: const EdgeInsets.only(right: LuqaSpacing.sm),
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: InkResponse(
            key: const ValueKey('habits-strip-all'),
            onTap: () => context.push('/habits'),
            radius: 24,
            child: SizedBox.square(
              dimension: HabitsStrip.height,
              child: Center(
                child: ExcludeSemantics(
                  child: HabitRing(
                    fraction: total == 0 ? 0 : done / total,
                    color: accent,
                    size: _diameter,
                    stroke: 2.5,
                    child: centre,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
