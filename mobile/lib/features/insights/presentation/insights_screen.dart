import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/app/top_level_header.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_sync_status.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/habits/application/habits_controller.dart'
    show habitsClockProvider;
import 'package:luqa/design_system/luqa_segments.dart';
import 'package:luqa/features/insights/application/insights_controller.dart';
import 'package:luqa/features/insights/application/insights_habits_provider.dart';
import 'package:luqa/features/insights/domain/insights_math.dart';
import 'package:luqa/features/insights/domain/insights_models.dart';
import 'package:luqa/features/insights/presentation/insights_formatters.dart';
import 'package:luqa/features/insights/presentation/insights_readings.dart';
import 'package:luqa/features/insights/presentation/widgets/category_ranking.dart';
import 'package:luqa/features/insights/presentation/widgets/habit_consistency_list.dart';
import 'package:luqa/features/insights/presentation/widgets/readings_list.dart';
import 'package:luqa/features/insights/presentation/widgets/rhythm_wall.dart';
import 'package:luqa/features/today/presentation/today_formatters.dart';

/// The Insights tab.
///
/// One focal object: the rhythm wall, and the single number above it that the
/// wall is the shape of. Tapping a column moves that number onto one day and
/// everything below it follows, so the same screen answers "how was this year"
/// and "what happened on the ninth" without becoming two screens.
///
/// Everything here is computed from rows this device already holds, which is
/// why the span control is instant and why a year of history reads the same on
/// a train as it does on wifi.
class InsightsScreen extends ConsumerWidget {
  const InsightsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => _OnReturn(
    // Blocks logged and habits ticked elsewhere since the tab was last seen.
    onReturn: () {
      unawaited(ref.read(insightsControllerProvider.notifier).reload());
      ref.invalidate(insightsHabitsProvider);
    },
    child: _screen(context, ref),
  );

  Widget _screen(BuildContext context, WidgetRef ref) {
    final state = ref.watch(insightsControllerProvider);
    final controller = ref.read(insightsControllerProvider.notifier);
    final report = state.report;

    if (state.isLoading && report == null) {
      return const SafeArea(child: _InsightsSkeleton());
    }
    if (report == null) {
      return SafeArea(
        child: _LoadError(
          message: state.error ?? 'Could not read your history.',
          onRetry: controller.refresh,
        ),
      );
    }

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: controller.refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: LuqaTopLevelHeader(
                primary: Text(
                  'Insights',
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                status: state.isRefreshing || state.isOffline
                    ? LuqaSyncStatus(
                        isRefreshing: state.isRefreshing,
                        isOffline: state.isOffline,
                        onRetry: controller.refresh,
                        controlKey: const ValueKey('insights-sync-status'),
                      )
                    : null,
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                LuqaSpacing.lg,
                LuqaSpacing.sm,
                LuqaSpacing.lg,
                LuqaSpacing.section,
              ),
              sliver: SliverList.list(
                children: _body(context, ref, state, controller, report),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _body(
    BuildContext context,
    WidgetRef ref,
    InsightsState state,
    InsightsController controller,
    InsightsReport report,
  ) {
    final theme = Theme.of(context);
    final selection = state.selection;
    final now = ref.read(habitsClockProvider)();
    final showsHint = ref.watch(insightsDayHintProvider);

    final standings = selection == null
        ? report.standings
        : standingsForDay(selection, report.standings);
    final total = selection?.trackedMinutes ?? report.trackedMinutes;
    final readings = buildInsightsReadings(report);
    // Watched whether or not it is on screen: let go while a day is selected,
    // it would be counted all over again on the way back.
    final habits = report.isEmpty
        ? const <Widget>[]
        : _habits(context, ref, from: report.from, to: report.to);

    return [
      LuqaSegments<InsightsSpan>.from(
        values: InsightsSpan.values,
        selected: state.span,
        labelOf: (span) => span.label,
        onChanged: controller.setSpan,
      ),
      const SizedBox(height: LuqaSpacing.xs),
      _RangeBar(
        state: state,
        report: report,
        onStep: controller.step,
        onNow: controller.toNow,
      ),
      if (state.error != null) ...[
        const SizedBox(height: LuqaSpacing.md),
        _InlineError(message: state.error!, onRetry: controller.refresh),
      ],
      const SizedBox(height: LuqaSpacing.sm),
      _Headline(
        report: report,
        selection: selection,
        isCurrent: state.isCurrent,
        onClear: () => controller.select(null),
      ),
      const SizedBox(height: LuqaSpacing.lg),
      RhythmWall(
        days: report.days,
        selected: state.selectedDay,
        now: now,
        onSelect: (day) {
          HapticFeedback.selectionClick();
          ref.read(insightsDayHintProvider.notifier).dismiss();
          controller.select(day);
        },
      ),
      if (showsHint && !report.isEmpty) ...[
        const SizedBox(height: LuqaSpacing.sm),
        Text(
          'Tap a day',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
      if (report.isEmpty) ...[
        const SizedBox(height: LuqaSpacing.section),
        _EmptySpan(isCurrent: state.isCurrent),
      ] else ...[
        const SizedBox(height: LuqaSpacing.xl),
        LuqaSectionHeader(
          selection == null
              ? 'Where it went'
              : relativeDayLabel(selection.day, now),
        ),
        CategoryRanking(
          standings: standings,
          total: total,
          // With nothing at all before this span there is no change to
          // report, only the same "new" on every row.
          versus: selection == null && !standings.every((s) => s.isNew)
              ? _versus(report.span, state.isCurrent)
              : null,
        ),
        if (selection == null && readings.isNotEmpty) ...[
          const SizedBox(height: LuqaSpacing.xl),
          const LuqaSectionHeader('Patterns'),
          ReadingsList(readings: readings),
        ],
        if (selection == null) ...habits,
      ],
    ];
  }

  List<Widget> _habits(
    BuildContext context,
    WidgetRef ref, {
    required DateTime from,
    required DateTime to,
  }) {
    final habits = ref
        .watch(insightsHabitsProvider((from: from, to: to)))
        .value;
    if (habits == null || habits.isEmpty) return const [];
    return [
      const SizedBox(height: LuqaSpacing.xl),
      LuqaSectionHeader(
        'Habits',
        actionLabel: 'Open',
        onAction: () => context.push('/habits'),
      ),
      HabitConsistencyList(entries: habits),
    ];
  }
}

/// What a span is compared with, in words.
String _versus(InsightsSpan span, bool isCurrent) => switch (span) {
  InsightsSpan.week => isCurrent ? 'last week' : 'the week before',
  _ => 'the ${span.label} before',
};

/// Calls [onReturn] when this comes back on screen: from another tab, or from
/// a route that covered it.
class _OnReturn extends StatefulWidget {
  const _OnReturn({required this.onReturn, required this.child});

  final VoidCallback onReturn;
  final Widget child;

  @override
  State<_OnReturn> createState() => _OnReturnState();
}

class _OnReturnState extends State<_OnReturn> {
  bool? _visible;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A hidden branch has its tickers off, which is the one signal it gets.
    final visible = TickerMode.valuesOf(context).enabled;
    if (_visible == false && visible) {
      // Providers may not be changed while the tree is being built.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onReturn();
      });
    }
    _visible = visible;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The number the wall is the shape of.
///
/// A selected day takes the same place and the same number of lines, so the
/// wall does not move under the thumb that is reading it.
class _Headline extends StatelessWidget {
  const _Headline({
    required this.report,
    required this.selection,
    required this.isCurrent,
    required this.onClear,
  });

  final InsightsReport report;
  final RhythmDay? selection;
  final bool isCurrent;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final day = selection;
    final minutes = day?.trackedMinutes ?? report.trackedMinutes;
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          day == null ? 'Tracked' : fullDate(day.day),
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // One line at any text size: a total broken in two reads as
              // two numbers.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedSwitcher(
                  duration: LuqaMotion.state,
                  switchInCurve: LuqaMotion.curve,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.centerLeft,
                    children: [...previous, ?current],
                  ),
                  child: Text(
                    compactDuration(Duration(minutes: minutes.round())),
                    key: ValueKey(
                      '${day?.day.toIso8601String() ?? 'span'}|$minutes',
                    ),
                    style: theme.textTheme.displaySmall?.copyWith(
                      color: minutes == 0
                          ? theme.colorScheme.onSurfaceVariant
                          : null,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              if (day != null)
                TextButton(
                  onPressed: onClear,
                  child: Text('Whole ${report.span.label.toLowerCase()}'),
                ),
            ],
          ),
        ),
        for (final (index, line) in _supporting().indexed)
          Text(
            line,
            // The comparison is the one that says something, so it is inked.
            style: index == 0 && day == null && report.delta != null
                ? quiet?.copyWith(color: theme.colorScheme.onSurface)
                : quiet,
          ),
      ],
    );
  }

  List<String> _supporting() {
    final day = selection;
    final sleep = day?.sleepMinutes ?? report.sleepMinutes;
    final asleep = sleep > 0
        ? '${compactDuration(Duration(minutes: sleep.round()))} asleep'
        : null;
    final delta = report.delta;

    if (day != null) {
      // A day compares against nothing: the honest supporting fact is what
      // else is known about it, not a delta invented for symmetry.
      final facts = [?asleep, if (day.hasCompany) 'time with someone'];
      return [
        facts.isNotEmpty
            ? facts.join('  ·  ')
            : day.trackedMinutes == 0
            ? 'Nothing recorded'
            : 'Tracked time',
        if (delta != null) '',
      ];
    }

    return [
      if (delta != null) _comparison(delta),
      [
        '${compactDuration(Duration(minutes: report.averagePerDay.round()))} a day',
        ?asleep,
      ].join('  ·  '),
    ];
  }

  /// A span still under way is measured against the one before up to the same
  /// moment, and says so.
  String _comparison(double delta) {
    final versus = _versus(report.span, isCurrent);
    final sameMoment = isCurrent ? ' by now' : '';
    final minutes = delta.abs().round();
    if (minutes == 0) return 'Same as $versus$sameMoment';
    return '${compactDuration(Duration(minutes: minutes))} '
        '${delta > 0 ? 'more' : 'less'} than $versus$sameMoment';
  }
}

/// The period on screen, with the way to the ones either side of it.
class _RangeBar extends StatelessWidget {
  const _RangeBar({
    required this.state,
    required this.report,
    required this.onStep,
    required this.onNow,
  });

  final InsightsState state;
  final InsightsReport report;
  final ValueChanged<int> onStep;
  final VoidCallback onNow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        IconButton(
          key: const ValueKey('insights-previous'),
          tooltip: 'Previous ${state.span.label.toLowerCase()}',
          onPressed: () => onStep(-1),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: Text(
            insightsRangeLabel(report.from, report.to),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('insights-next'),
          tooltip: 'Next ${state.span.label.toLowerCase()}',
          onPressed: state.isCurrent ? null : () => onStep(1),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
        if (!state.isCurrent)
          TextButton(
            key: const ValueKey('insights-now'),
            onPressed: onNow,
            child: const Text('Now'),
          ),
      ],
    );
  }
}

class _EmptySpan extends StatelessWidget {
  const _EmptySpan({required this.isCurrent});

  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      isCurrent
          ? 'Nothing here yet. Track a block on Today.'
          : 'Nothing was recorded in this stretch.',
      style: theme.textTheme.bodyLarge?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(LuqaSpacing.lg),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Insights', style: theme.textTheme.headlineLarge),
          const SizedBox(height: LuqaSpacing.md),
          Text(message, style: theme.textTheme.bodyLarge),
          const SizedBox(height: LuqaSpacing.lg),
          FilledButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}

class _InsightsSkeleton extends StatelessWidget {
  const _InsightsSkeleton();

  @override
  Widget build(BuildContext context) {
    final palette = LuqaPalette.of(context);
    Widget block(double height, {double width = double.infinity}) => Container(
      height: height,
      width: width,
      decoration: BoxDecoration(
        color: palette.raised,
        borderRadius: BorderRadius.circular(LuqaRadii.compact),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        LuqaSpacing.lg,
        LuqaSpacing.xl,
        LuqaSpacing.lg,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          block(44, width: 180),
          const SizedBox(height: LuqaSpacing.xl),
          block(48),
          const SizedBox(height: LuqaSpacing.xl),
          block(52, width: 220),
          const SizedBox(height: LuqaSpacing.xl),
          block(264),
        ],
      ),
    );
  }
}
