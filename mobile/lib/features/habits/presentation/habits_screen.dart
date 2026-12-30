import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/discarded_writes_notice.dart';
import 'package:luqa/design_system/luqa_segments.dart';
import 'package:luqa/design_system/luqa_sync_status.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/habits/application/habits_controller.dart';
import 'package:luqa/features/habits/domain/habit.dart';
import 'package:luqa/features/habits/domain/habit_day.dart';
import 'package:luqa/features/habits/domain/habit_schedule.dart';
import 'package:luqa/features/habits/presentation/habit_editor_sheet.dart';
import 'package:luqa/features/habits/presentation/widgets/habit_insights.dart';
import 'package:luqa/features/habits/presentation/widgets/habit_row.dart';
import 'package:luqa/features/habits/presentation/widgets/habit_week_strip.dart';
import 'package:luqa/features/today/presentation/today_formatters.dart';

/// Everything about habits that does not belong on Today.
///
/// Today carries the check-ins, because that is where they happen. This is the
/// other half: which day you are looking at, the whole list rather than the
/// ones due, how each has been going, and where habits are made and changed.
class HabitsScreen extends ConsumerStatefulWidget {
  const HabitsScreen({super.key});

  @override
  ConsumerState<HabitsScreen> createState() => _HabitsScreenState();
}

enum _Tab { day, insights }

class _HabitsScreenState extends ConsumerState<HabitsScreen> {
  _Tab _tab = _Tab.day;

  @override
  void initState() {
    super.initState();
    // The controller outlives this screen — the strip on Today is built from
    // it — so a day browsed to last time would still be selected. Opening the
    // screen means "how am I doing", and the answer to that starts today.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = ref.read(habitsControllerProvider);
      unawaited(_controller.selectDate(state.todayDate));
    });
  }

  HabitsController get _controller =>
      ref.read(habitsControllerProvider.notifier);

  Future<void> _create() async {
    await showHabitEditorSheet(context);
  }

  Future<void> _edit(Habit habit) async {
    await showHabitEditorSheet(context, habit: habit);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(habitsControllerProvider);
    final todayKey = state.todayDate;
    final hasSyncStatus =
        state.pendingWrites > 0 || state.isOffline || state.isRefreshing;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Habits'),
        actions: [
          if (hasSyncStatus)
            Padding(
              padding: const EdgeInsets.only(right: LuqaSpacing.xs),
              child: LuqaSyncStatus(
                pendingWrites: state.pendingWrites,
                isOffline: state.isOffline,
                isRefreshing: state.isRefreshing,
                onRetry: _controller.refresh,
                controlKey: const ValueKey('habits-pending-chip'),
              ),
            ),
          IconButton(
            key: const ValueKey('habits-new'),
            tooltip: 'New habit',
            onPressed: _create,
            icon: const Icon(Icons.add_rounded),
          ),
          const SizedBox(width: LuqaSpacing.xs),
        ],
      ),
      body: Column(
        children: [
          if (state.discarded.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                LuqaSpacing.lg,
                0,
                LuqaSpacing.lg,
                LuqaSpacing.sm,
              ),
              child: DiscardedWritesNotice(
                discarded: state.discarded,
                onAcknowledge: _controller.acknowledgeDiscarded,
              ),
            ),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.lg),
            child: LuqaSegments<_Tab>(
              segments: const [
                LuqaSegment(value: _Tab.day, label: 'Day'),
                LuqaSegment(value: _Tab.insights, label: 'History'),
              ],
              selected: _tab,
              onChanged: (tab) => setState(() => _tab = tab),
            ),
          ),
          const SizedBox(height: LuqaSpacing.xs),

          // Only the day view has a day to choose; the look-back is always
          // counted from today.
          if (_tab == _Tab.day)
            HabitWeekStrip(
              label: _dayLabel(state.selectedDate, todayKey),
              selectedDate: state.selectedDate,
              todayDate: todayKey,
              habits: state.habits,
              facts: state.facts,
              weekStartsOn: state.weekStartsOn,
              onSelect: _controller.selectDate,
              onShiftWeek: (days) => _controller.selectDate(
                addDaysToKey(state.selectedDate, days),
              ),
            ),
          const SizedBox(height: LuqaSpacing.sm),

          Expanded(
            child: RefreshIndicator(
              onRefresh: _controller.refresh,
              child: switch (_tab) {
                _Tab.insights =>
                  state.isEmpty
                      ? const _Empty(
                          icon: Icons.insights_rounded,
                          title: 'Nothing to look back on yet',
                          message:
                              'Add a habit and this fills in as the days go by.',
                        )
                      : HabitInsights(
                          habits: state.habits,
                          facts: state.facts,
                          todayDate: todayKey,
                          weekStartsOn: state.weekStartsOn,
                        ),
                _Tab.day => _DayList(onEdit: _edit, onCreate: _create),
              },
            ),
          ),
        ],
      ),
    );
  }

  String _dayLabel(String selected, String today) {
    final difference = daysBetweenKeys(today, selected);
    return switch (difference) {
      0 => 'Today',
      -1 => 'Yesterday',
      1 => 'Tomorrow',
      _ => fullDate(parseDateKey(selected)),
    };
  }
}

/// The day's habits, open ones first.
class _DayList extends ConsumerStatefulWidget {
  const _DayList({required this.onEdit, required this.onCreate});

  final ValueChanged<Habit> onEdit;
  final VoidCallback onCreate;

  @override
  ConsumerState<_DayList> createState() => _DayListState();
}

class _DayListState extends ConsumerState<_DayList> {
  /// The order settled on for [_orderDate].
  ///
  /// Settled once per visit and per day, not on every tick: a row that moved
  /// the moment it was done would put a different habit under the thumb.
  List<String> _order = const [];
  String? _orderDate;

  Timer? _ticker;

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// A clock only while something on screen is counting.
  void _ticking(bool running) {
    if (running == (_ticker != null)) return;
    if (!running) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  List<HabitDay> _ordered(String date, List<HabitDay> day) {
    final byId = {for (final entry in day) entry.id: entry};
    if (date != _orderDate ||
        _order.length != byId.length ||
        !_order.every(byId.containsKey)) {
      _orderDate = date;
      _order = [
        for (final entry in day)
          if (!entry.done) entry.id,
        for (final entry in day)
          if (entry.done) entry.id,
      ];
    }
    return [for (final id in _order) byId[id]!];
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(habitsControllerProvider);
    final carried = state.carriedTimers;
    _ticking(carried.isNotEmpty || state.day.any((entry) => entry.isRunning));

    if (state.isLoading && state.habits.isEmpty) {
      return const _DayListSkeleton();
    }
    if (state.habits.isEmpty) {
      return _Empty(
        icon: Icons.auto_awesome_rounded,
        title: 'No habits yet',
        message: 'Something to do, a number to reach, or time to put in.',
        actionLabel: 'New habit',
        onAction: widget.onCreate,
      );
    }
    if (state.day.isEmpty && carried.isEmpty) {
      return const _Empty(
        icon: Icons.event_available_rounded,
        title: 'Nothing due',
        message: 'None of your habits are scheduled for this day.',
      );
    }

    final now = DateTime.now();
    final rows = [
      for (final timer in carried)
        _row(
          timer.day,
          now,
          timer.dateKey,
          key: ValueKey('habit-row-carried-${timer.day.id}'),
          note: daysBetweenKeys(timer.dateKey, state.todayDate) == 1
              ? 'Since yesterday'
              : 'Since ${shortDate(parseDateKey(timer.dateKey))}',
        ),
      for (final day in _ordered(state.selectedDate, state.day))
        _row(
          day,
          now,
          state.selectedDate,
          key: ValueKey('habit-row-${day.id}'),
        ),
    ];

    return ListView.separated(
      padding: const EdgeInsets.only(bottom: LuqaSpacing.section),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const Divider(
        height: 1,
        indent: LuqaSpacing.lg + HabitRow.glyphSize + LuqaSpacing.md,
        endIndent: LuqaSpacing.lg,
      ),
      itemBuilder: (context, index) => rows[index],
    );
  }

  Widget _row(
    HabitDay day,
    DateTime now,
    String dateKey, {
    required Key key,
    String? note,
  }) {
    final controller = ref.read(habitsControllerProvider.notifier);
    return HabitRow(
      key: key,
      day: day,
      now: now,
      note: note,
      onEdit: () => widget.onEdit(day.habit),
      onToggle: () => controller.toggle(day.id, dateKey: dateKey),
      onIncrement: () => controller.increment(day.id, dateKey: dateKey),
      onDecrement: () => controller.decrement(day.id, dateKey: dateKey),
      onStart: () => controller.startTimer(day.id, dateKey: dateKey),
      onStop: () => controller.stopTimer(day.id, dateKey: dateKey),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Scrollable so pull-to-refresh still works on an empty screen, which is
    // exactly where someone is most likely to try it.
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        LuqaSpacing.xl,
        LuqaSpacing.section,
        LuqaSpacing.xl,
        LuqaSpacing.xl,
      ),
      children: [
        Icon(icon, size: 28, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(height: LuqaSpacing.md),
        Text(
          title,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: LuqaSpacing.sm),
        Text(
          message,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: LuqaSpacing.xl),
          Center(
            child: FilledButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(actionLabel!),
            ),
          ),
        ],
      ],
    );
  }
}

class _DayListSkeleton extends StatelessWidget {
  const _DayListSkeleton();

  @override
  Widget build(BuildContext context) {
    final palette = LuqaPalette.of(context);
    return ExcludeSemantics(
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.lg),
        children: [
          for (var index = 0; index < 4; index++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.md),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.raised,
                  borderRadius: BorderRadius.circular(LuqaRadii.control),
                ),
                child: const SizedBox(height: 40, width: double.infinity),
              ),
            ),
        ],
      ),
    );
  }
}
