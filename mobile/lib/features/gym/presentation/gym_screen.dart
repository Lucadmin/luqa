import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/app/top_level_header.dart';
import 'package:luqa/design_system/discarded_writes_notice.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_sync_status.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/gym/application/gym_overview_controller.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';
import 'package:luqa/features/gym/domain/gym_summary.dart';
import 'package:luqa/features/gym/presentation/gym_formatters.dart';
import 'package:luqa/features/gym/presentation/gym_picker_sheet.dart';
import 'package:luqa/features/gym/presentation/widgets/gym_session_row.dart';

class GymScreen extends ConsumerStatefulWidget {
  const GymScreen({super.key});

  @override
  ConsumerState<GymScreen> createState() => _GymScreenState();
}

class _GymScreenState extends ConsumerState<GymScreen> {
  late DateTime _now = ref.read(gymClockProvider)();
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    // Whether a workout is still open is a question about elapsed time, so the
    // answer goes stale on its own. A minute is far finer than the idle window
    // needs and cheap enough not to matter.
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;
      setState(() => _now = ref.read(gymClockProvider)());
      unawaited(
        ref.read(gymOverviewControllerProvider.notifier).closeIdleSessions(),
      );
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(gymOverviewControllerProvider);
    final controller = ref.read(gymOverviewControllerProvider.notifier);
    final overview = state.overview;
    final now = _now;

    if (state.isLoading && overview == null) {
      return const SafeArea(child: _GymSkeleton());
    }
    if (overview == null) {
      return SafeArea(
        child: _GymLoadError(
          message: state.error ?? 'Could not load gym data.',
          onRetry: controller.load,
        ),
      );
    }

    final theme = Theme.of(context);
    final gymCount = overview.locations.where((item) => !item.archived).length;
    final current = state.currentSession(now);
    final recent = overview.sessions
        .where((session) => session.id != current?.id)
        .take(3)
        .toList(growable: false);
    final exercises = recentExercises(overview);
    final hasLibrary = overview.exercises.any((item) => !item.archived);
    final monthCount = recentWorkoutCount(overview, now);

    Future<void> startWorkout() async {
      final activeLocations = overview.locations
          .where((location) => !location.archived)
          .toList(growable: false);
      final open = {for (final location in activeLocations) location.id};
      // Never one that has been archived since. The sheet would offer it as
      // the gym this workout is at.
      final previousLocation = overview.sessions
          .map((session) => session.locationId)
          .where(open.contains)
          .firstOrNull;
      final defaultLocation =
          previousLocation ??
          (activeLocations.isEmpty ? null : activeLocations.first.id);
      final selection = await showGymPickerSheet(
        context,
        locations: overview.locations,
        selectedId: defaultLocation,
      );
      if (selection == null || !context.mounted) return;
      if (selection.manage) {
        context.push('/gym/locations');
        return;
      }
      final session = await controller.startWorkout(
        locationId: selection.locationId,
      );
      if (session != null && context.mounted) {
        context.push('/gym/workouts/${session.id}');
      }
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
                primary: Text('Gym', style: theme.textTheme.headlineLarge),
                status: state.pendingWrites > 0 || state.isRefreshing
                    ? LuqaSyncStatus(
                        pendingWrites: state.pendingWrites,
                        isRefreshing: state.isRefreshing,
                        onRetry: controller.refresh,
                        controlKey: const ValueKey('gym-pending-writes'),
                      )
                    : null,
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                LuqaSpacing.lg,
                0,
                LuqaSpacing.lg,
                LuqaSpacing.section,
              ),
              sliver: SliverList.list(
                children: [
                  if (state.discarded.isNotEmpty) ...[
                    const SizedBox(height: LuqaSpacing.xl),
                    DiscardedWritesNotice(
                      discarded: state.discarded,
                      onAcknowledge: controller.acknowledgeDiscarded,
                    ),
                  ],
                  const SizedBox(height: LuqaSpacing.xl),
                  if (current != null)
                    _WorkoutAction(
                      title: 'Continue workout',
                      detail: _currentDetail(
                        current,
                        overview.locationById(current.locationId),
                        now,
                      ),
                      onTap: () => context.push('/gym/workouts/${current.id}'),
                    )
                  else
                    // No busy state: the workout exists on the phone the
                    // moment this is tapped, and its screen opens at once.
                    _WorkoutAction(title: 'Start workout', onTap: startWorkout),
                  if (state.error != null) ...[
                    const SizedBox(height: LuqaSpacing.md),
                    _InlineError(
                      message: state.error!,
                      onRetry: controller.refresh,
                    ),
                  ],
                  const SizedBox(height: LuqaSpacing.xl),
                  LuqaSectionHeader(
                    'Recent workouts',
                    key: const ValueKey('recent-workouts'),
                    // Unbreakable, so large text moves the whole count down
                    // rather than splitting it.
                    detail: monthCount == null || monthCount == 0
                        ? null
                        : '$monthCount\u00a0in\u00a04\u00a0weeks',
                    actionLabel: 'All',
                    onAction: overview.sessions.isEmpty
                        ? null
                        : () => context.push('/gym/history'),
                  ),
                  if (recent.isEmpty)
                    _QuietLine(
                      current == null
                          ? 'Your workouts will collect here.'
                          : 'This is your first recorded workout.',
                    )
                  else
                    for (var index = 0; index < recent.length; index += 1) ...[
                      GymSessionRow(
                        session: recent[index],
                        location: overview.locationById(
                          recent[index].locationId,
                        ),
                        now: now,
                        onTap: () =>
                            context.push('/gym/workouts/${recent[index].id}'),
                      ),
                      if (index < recent.length - 1) const Divider(),
                    ],
                  const SizedBox(height: LuqaSpacing.xl),
                  LuqaSectionHeader(
                    'Exercises',
                    key: const ValueKey('recent-exercises'),
                    actionLabel: 'All',
                    onAction: () => context.push('/gym/exercises'),
                  ),
                  if (exercises.isEmpty)
                    _QuietLine(
                      hasLibrary ? 'Nothing logged yet.' : 'No exercises yet.',
                    )
                  else
                    for (
                      var index = 0;
                      index < exercises.length;
                      index += 1
                    ) ...[
                      _ExerciseRow(item: exercises[index], now: now),
                      if (index < exercises.length - 1) const Divider(),
                    ],
                  const SizedBox(height: LuqaSpacing.xl),
                  const Divider(),
                  _GymsLink(
                    count: gymCount,
                    onTap: () => context.push('/gym/locations'),
                  ),
                  const Divider(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _currentDetail(
    GymSession session,
    GymLocation? location,
    DateTime now,
  ) {
    final elapsed = now.difference(session.createdAt);
    return [
      if (location != null) location.name,
      // A finished workout can be resumed days later, and the time since it
      // was first started says nothing about this sitting.
      if (elapsed < const Duration(hours: 12)) gymElapsedLabel(elapsed),
      gymExerciseCount(session.exercises.length),
    ].join(' · ');
  }
}

/// The one thing to do next. The only ink on the tab.
class _WorkoutAction extends StatelessWidget {
  const _WorkoutAction({required this.title, required this.onTap, this.detail});

  final String title;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onInk = theme.colorScheme.surface;
    return Semantics(
      button: true,
      child: Material(
        color: theme.colorScheme.onSurface,
        borderRadius: BorderRadius.circular(LuqaRadii.control),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(LuqaRadii.control),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 96),
            child: Padding(
              padding: const EdgeInsets.all(LuqaSpacing.lg),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: onInk,
                          ),
                        ),
                        if (detail != null) ...[
                          const SizedBox(height: LuqaSpacing.sm),
                          Text(
                            detail!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: onInk,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: LuqaSpacing.md),
                  Icon(Icons.arrow_forward_rounded, color: onInk),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An exercise with what was on it last, one tap from its history.
class _ExerciseRow extends StatelessWidget {
  const _ExerciseRow({required this.item, required this.now});

  final RecentExercise item;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reference = item.reference;
    final top = reference == null ? null : topSet(reference.sets);
    return InkWell(
      onTap: () {
        final locationId = reference?.locationId;
        final query = locationId == null
            ? ''
            : '?locationId=${Uri.encodeQueryComponent(locationId)}';
        context.push('/gym/exercises/${item.exercise.id}/history$query');
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.sm),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.exercise.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge,
                    ),
                    Text(
                      gymDayLabel(context, item.dateKey, now),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (top != null) ...[
                const SizedBox(width: LuqaSpacing.md),
                Text(
                  formatGymSet(top),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Gyms are set up once and then left alone, so they take one quiet line.
class _GymsLink extends StatelessWidget {
  const _GymsLink({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Row(
          children: [
            Expanded(child: Text('Gyms', style: theme.textTheme.bodyLarge)),
            Text(
              '$count ${count == 1 ? 'location' : 'locations'}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: LuqaSpacing.xs),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }
}

class _QuietLine extends StatelessWidget {
  const _QuietLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.md),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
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
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.cloud_off_outlined,
          color: Theme.of(context).colorScheme.error,
        ),
        const SizedBox(width: LuqaSpacing.sm),
        Expanded(child: Text(message)),
        TextButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    );
  }
}

class _GymSkeleton extends StatelessWidget {
  const _GymSkeleton();

  @override
  Widget build(BuildContext context) {
    final color = LuqaPalette.of(context).raised;
    Widget block(double height, {double? width}) => Container(
      height: height,
      width: width,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(LuqaRadii.compact),
      ),
    );
    return Padding(
      padding: const EdgeInsets.all(LuqaSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          block(32, width: 100),
          const SizedBox(height: LuqaSpacing.xl),
          block(96),
          const SizedBox(height: LuqaSpacing.xl),
          block(24, width: 170),
          const SizedBox(height: LuqaSpacing.lg),
          block(96),
          const SizedBox(height: LuqaSpacing.sm),
          block(96),
        ],
      ),
    );
  }
}

class _GymLoadError extends StatelessWidget {
  const _GymLoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(LuqaSpacing.xl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.cloud_off_outlined, size: 32),
          const SizedBox(height: LuqaSpacing.lg),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: LuqaSpacing.lg),
          FilledButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}
