import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/gym/application/gym_overview_controller.dart';
import 'package:luqa/features/gym/application/workout_controller.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';
import 'package:luqa/features/gym/presentation/exercise_picker_sheet.dart';
import 'package:luqa/features/gym/presentation/gym_formatters.dart';
import 'package:luqa/features/gym/presentation/gym_picker_sheet.dart';
import 'package:luqa/features/gym/presentation/widgets/progress_sparkline.dart';
import 'package:luqa/features/gym/presentation/widgets/workout_set_row.dart';

class WorkoutScreen extends ConsumerStatefulWidget {
  const WorkoutScreen({required this.sessionId, super.key});

  final String sessionId;

  @override
  ConsumerState<WorkoutScreen> createState() => _WorkoutScreenState();
}

class _WorkoutScreenState extends ConsumerState<WorkoutScreen>
    with WidgetsBindingObserver {
  bool _showExerciseNotes = false;

  /// The set that "Add set" has asked for and that is not on screen yet.
  int? _newSet;
  final _scroll = ScrollController();

  WorkoutController get _controller =>
      ref.read(workoutControllerProvider(widget.sessionId).notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // After the first frame: the controller may already exist, and changing
    // its state while the tree is being built is not allowed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_controller.reopen());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        unawaited(_controller.flush());
    }
  }

  void _addSet() {
    setState(() => _newSet = _setCount);
    _controller.addSet();
    // Only for the frame it appears in. Kept, it would pull the keyboard up
    // again when this exercise is next returned to.
    WidgetsBinding.instance.addPostFrameCallback((_) => _newSet = null);
  }

  int? get _setCount => ref
      .read(workoutControllerProvider(widget.sessionId))
      .activeExercise
      ?.sets
      .length;

  Future<void> _pickGym(WorkoutState state) async {
    final overview = state.overview;
    if (overview == null) return;
    final result = await showGymPickerSheet(
      context,
      locations: overview.locations,
      selectedId: state.draft?.locationId,
    );
    if (result == null || !mounted) return;
    if (result.manage) {
      await context.push('/gym/locations');
      await _controller.refreshOverview();
      return;
    }
    _controller.changeLocation(result.locationId);
  }

  Future<void> _addExercise(WorkoutState state) async {
    final overview = state.overview;
    if (overview == null) return;
    final selection = await showExercisePickerSheet(
      context,
      overview: overview,
      locationId: state.draft?.locationId,
    );
    if (selection == null || !mounted) return;
    _controller.addExercise(exercise: selection.exercise, name: selection.name);
    unawaited(HapticFeedback.selectionClick());
  }

  /// Throws the whole workout away — the one being logged right now included.
  ///
  /// The autosave is stopped before anything else, or the flush that runs as
  /// this screen closes would queue a save for a workout that is already
  /// gone.
  Future<void> _deleteWorkout(WorkoutState state) async {
    final draft = state.draft;
    final logged = draft?.exercises.length ?? 0;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this workout?'),
        content: Text(
          logged == 0
              ? 'Nothing has been logged in it yet.'
              : 'Its ${gymExerciseCount(logged)} and '
                    'every set in them go with it. Your exercise list is not '
                    'touched. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm-workout-delete'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    _controller.abandon();
    final deleted = await ref
        .read(gymOverviewControllerProvider.notifier)
        .deleteSession(widget.sessionId);
    if (!mounted) return;
    if (!deleted) {
      _controller.keep();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              ref.read(gymOverviewControllerProvider).error ??
                  'Could not delete the workout.',
            ),
          ),
        );
      return;
    }
    if (context.canPop()) context.pop();
  }

  /// Ends the workout and leaves. The Gym tab stops offering to continue it,
  /// and the idle window never has to guess.
  Future<void> _finishWorkout() async {
    final finished = await _controller.setFinished(true);
    if (!finished || !mounted) return;
    unawaited(HapticFeedback.selectionClick());
    if (context.canPop()) context.pop();
  }

  Future<void> _resumeWorkout() async {
    await _controller.setFinished(false);
  }

  void _openHistory(WorkoutState state) {
    final exercise = state.activeExercise;
    if (exercise?.exerciseId == null) return;
    final locationId = state.draft?.locationId;
    final query = locationId == null
        ? ''
        : '?locationId=${Uri.encodeQueryComponent(locationId)}';
    context.push('/gym/exercises/${exercise!.exerciseId}/history$query');
  }

  @override
  Widget build(BuildContext context) {
    final provider = workoutControllerProvider(widget.sessionId);
    final state = ref.watch(provider);
    final theme = Theme.of(context);

    ref.listen(provider, (previous, next) {
      // Another exercise starts at its name, not wherever the list that led
      // to it had been scrolled to.
      if (previous != null &&
          previous.activeExerciseIndex != next.activeExerciseIndex &&
          _scroll.hasClients) {
        _scroll.jumpTo(0);
      }
      final error = next.saveError;
      if (error == null || error == previous?.saveError) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(error),
            action: SnackBarAction(
              label: 'Retry',
              onPressed: _controller.retrySave,
            ),
          ),
        );
    });

    final ready =
        !state.isLoading && state.loadError == null && state.draft != null;
    Widget focused({required double inset, required bool withQueue}) =>
        ListView(
          controller: _scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            inset,
            LuqaSpacing.md,
            inset,
            LuqaSpacing.xl,
          ),
          children: [
            ..._focusedExerciseChildren(
              context,
              state: state,
              showExerciseNotes: _showExerciseNotes,
              newSet: _newSet,
              onAddSet: _addSet,
              onShowNotes: () => setState(() => _showExerciseNotes = true),
              onOpenHistory: () => _openHistory(state),
              controller: _controller,
            ),
            if (withQueue && state.activeExercise != null) ...[
              const SizedBox(height: LuqaSpacing.xl),
              const Divider(),
              _ExerciseQueue(
                state: state,
                controller: _controller,
                onAdd: () => _addExercise(state),
              ),
            ],
          ],
        );

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        final controller = _controller;
        final overview = ref.read(gymOverviewControllerProvider.notifier);
        unawaited(controller.flush().whenComplete(overview.refresh));
      },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          toolbarHeight: 64,
          title: ready
              ? _WorkoutContext(state: state, onPickGym: () => _pickGym(state))
              : const Text('Workout'),
          actions: [
            if (state.saveError != null)
              IconButton(
                tooltip: 'Retry save',
                onPressed: _controller.retrySave,
                color: theme.colorScheme.error,
                icon: const Icon(Icons.refresh_rounded),
              ),
            if (state.draft case final draft?)
              draft.isFinished
                  ? TextButton(
                      key: const ValueKey('resume-workout'),
                      onPressed: () => unawaited(_resumeWorkout()),
                      style: _inkButton(context),
                      child: const Text('Resume'),
                    )
                  : TextButton(
                      key: const ValueKey('finish-workout'),
                      onPressed: () => unawaited(_finishWorkout()),
                      style: _inkButton(context),
                      child: const Text('Finish'),
                    ),
            PopupMenuButton<String>(
              tooltip: 'Workout options',
              onSelected: (value) {
                if (value == 'remove') _controller.removeActiveExercise();
                if (value == 'notes') {
                  setState(() => _showExerciseNotes = true);
                }
                if (value == 'delete') unawaited(_deleteWorkout(state));
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'notes',
                  child: Text('Exercise note'),
                ),
                if (state.activeExercise != null)
                  const PopupMenuItem(
                    value: 'remove',
                    child: Text('Remove exercise'),
                  ),
                if (state.draft != null)
                  const PopupMenuItem(
                    key: ValueKey('delete-workout'),
                    value: 'delete',
                    child: Text('Delete workout'),
                  ),
              ],
            ),
          ],
        ),
        body: state.isLoading
            ? const _WorkoutSkeleton()
            : !ready
            ? _WorkoutLoadError(
                message: state.loadError ?? 'Workout not found.',
                onRetry: _controller.load,
              )
            : Column(
                children: [
                  const Divider(),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final expanded =
                            constraints.maxWidth >= 720 &&
                            state.draft!.exercises.length > 1;
                        if (!expanded) {
                          return focused(
                            inset: LuqaSpacing.lg,
                            withQueue: true,
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              flex: 3,
                              child: focused(
                                inset: LuqaSpacing.xl,
                                withQueue: false,
                              ),
                            ),
                            const VerticalDivider(),
                            SizedBox(
                              width: 300,
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(LuqaSpacing.lg),
                                child: _ExerciseQueue(
                                  state: state,
                                  controller: _controller,
                                  onAdd: () => _addExercise(state),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  // Only an empty workout has one thing to do. After that,
                  // adding is a row in the list and nothing floats over the
                  // fields.
                  if (state.activeExercise == null)
                    SafeArea(
                      top: false,
                      minimum: const EdgeInsets.fromLTRB(
                        LuqaSpacing.lg,
                        LuqaSpacing.sm,
                        LuqaSpacing.lg,
                        LuqaSpacing.sm,
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () => _addExercise(state),
                          child: const Text('Add exercise'),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// A text button that is not asking to be looked at. Purple is for state.
ButtonStyle _inkButton(BuildContext context) => TextButton.styleFrom(
  foregroundColor: Theme.of(context).colorScheme.onSurface,
);

/// Where this workout is and whether it is safe, in the bar it shares with
/// the way out.
class _WorkoutContext extends StatelessWidget {
  const _WorkoutContext({required this.state, required this.onPickGym});

  final WorkoutState state;
  final VoidCallback onPickGym;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final location = state.location;
    // "Saved" means saved on this phone, which is the promise the app can
    // actually keep in a basement. Reaching the server is reported separately
    // and never as a failure the user has to act on.
    final endedAt = state.draft?.endedAt;
    final status = state.saveError != null
        ? 'Save failed'
        : state.hasUnsavedChanges || state.isSaving
        ? 'Saving…'
        : state.pendingWrites > 0
        ? 'Saved · syncing'
        : endedAt != null
        ? 'Finished ${gymTimeLabel(context, endedAt)}'
        : 'Saved';
    return InkWell(
      onTap: onPickGym,
      borderRadius: BorderRadius.circular(LuqaRadii.compact),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: location == null
                        ? theme.colorScheme.outline
                        : Color(location.colorValue),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: LuqaSpacing.sm),
                Flexible(
                  child: Text(
                    location?.name ?? 'Choose gym',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Icon(Icons.expand_more_rounded, size: 20),
              ],
            ),
            Text(
              status,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: state.saveError == null
                    ? theme.colorScheme.onSurfaceVariant
                    : theme.colorScheme.error,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

List<Widget> _focusedExerciseChildren(
  BuildContext context, {
  required WorkoutState state,
  required bool showExerciseNotes,
  required int? newSet,
  required VoidCallback onAddSet,
  required VoidCallback onShowNotes,
  required VoidCallback onOpenHistory,
  required WorkoutController controller,
}) {
  final theme = Theme.of(context);
  final exercise = state.activeExercise;
  if (exercise == null) {
    return [
      const SizedBox(height: LuqaSpacing.xl),
      Text('No exercises yet', style: theme.textTheme.headlineLarge),
    ];
  }

  final lastPoint = state.activeHistory?.lastPoint;
  final referenceSets = lastPoint?.sets ?? const <GymSet>[];
  final summary = gymReferenceSummary(lastPoint);
  final hasOtherGymHistory =
      state.activeHistory?.points.isEmpty != false &&
      exercise.exerciseId != null &&
      state.overview?.recentReferences.any(
            (reference) =>
                reference.exerciseId == exercise.exerciseId &&
                reference.sessionId != state.sessionId &&
                reference.locationId != state.draft?.locationId,
          ) ==
          true;
  final label = theme.textTheme.labelMedium?.copyWith(
    color: theme.colorScheme.onSurfaceVariant,
  );

  return [
    Text(
      exercise.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.headlineLarge,
    ),
    // The height is there before the history is, so the fields below do not
    // move under a thumb when it arrives.
    ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Text(
              state.isLoadingHistory
                  ? ''
                  : summary.isNotEmpty
                  ? 'Last time · $summary'
                  : hasOtherGymHistory
                  ? 'No history at this gym · available elsewhere'
                  : 'No history at this gym',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (exercise.exerciseId != null)
            // Pulled out by its own padding, so the word ends where the
            // table does.
            Transform.translate(
              offset: const Offset(LuqaSpacing.md, 0),
              child: TextButton(
                onPressed: onOpenHistory,
                style: _inkButton(context),
                child: const Text('History'),
              ),
            ),
        ],
      ),
    ),
    const SizedBox(height: LuqaSpacing.xs),
    WorkoutSetColumns(
      set: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text('set', style: label),
      ),
      weight: Text('kg', textAlign: TextAlign.center, style: label),
      reps: Text('reps', textAlign: TextAlign.center, style: label),
    ),
    const SizedBox(height: LuqaSpacing.xs),
    // "Next" on the keyboard walks this group: kg, reps, the next set.
    for (var index = 0; index < exercise.sets.length; index += 1)
      WorkoutSetRow(
        // Not the id: a new exercise is given one while its first set is being
        // typed, and a changed key takes the field and its keyboard away.
        key: ValueKey('${state.activeExerciseIndex}-${exercise.name}-$index'),
        index: index,
        set: exercise.sets[index],
        reference: index < referenceSets.length ? referenceSets[index] : null,
        canRemove: exercise.sets.length > 1,
        isLast: index == exercise.sets.length - 1,
        takesFocus: index == newSet,
        onChanged: ({weight, reps}) =>
            controller.updateSet(index, weight: weight, reps: reps),
        onRemove: () => controller.removeSet(index),
      ),
    _QuietRow(icon: Icons.add_rounded, label: 'Add set', onTap: onAddSet),
    if (showExerciseNotes || exercise.notes.isNotEmpty) ...[
      const SizedBox(height: LuqaSpacing.sm),
      _ExerciseNotesField(
        key: ValueKey('notes-${state.activeExerciseIndex}-${exercise.name}'),
        notes: exercise.notes,
        onChanged: (notes) {
          // Clearing a note to write another must not close the field.
          if (notes.isEmpty) onShowNotes();
          controller.updateExerciseNotes(notes);
        },
      ),
    ] else
      _QuietRow(
        icon: Icons.notes_rounded,
        label: 'Add note',
        onTap: onShowNotes,
      ),
    ProgressSparkline(points: state.activeHistory?.points ?? const []),
  ];
}

/// A full-width action that reads as one more line of the table above it.
class _QuietRow extends StatelessWidget {
  const _QuietRow({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(LuqaRadii.compact),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              SizedBox(
                width: 32,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Icon(
                    icon,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(child: Text(label, style: theme.textTheme.labelLarge)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The rest of the workout, one tap from being the set table above.
class _ExerciseQueue extends StatelessWidget {
  const _ExerciseQueue({
    required this.state,
    required this.controller,
    required this.onAdd,
  });

  final WorkoutState state;
  final WorkoutController controller;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final exercises = state.draft!.exercises;
    Widget row(int index) {
      final exercise = exercises[index];
      final reference = exercise.exerciseId == null
          ? null
          : state.overview?.referenceFor(
              exercise.exerciseId!,
              state.draft!.locationId,
            );
      final detail = exercise.completedSetCount > 0
          ? gymSetCount(exercise.completedSetCount)
          : reference?.sets.isNotEmpty == true &&
                reference!.sessionId != state.sessionId
          ? 'Last here · ${reference.sets.map(formatGymSet).join(' · ')}'
          : 'Not started';
      return InkWell(
        onTap: () => controller.selectExercise(index),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.sm),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  exercise.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge,
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < exercises.length; index += 1)
          if (index != state.activeExerciseIndex) ...[
            row(index),
            const Divider(),
          ],
        _QuietRow(icon: Icons.add_rounded, label: 'Add exercise', onTap: onAdd),
      ],
    );
  }
}

class _ExerciseNotesField extends StatefulWidget {
  const _ExerciseNotesField({
    required this.notes,
    required this.onChanged,
    super.key,
  });

  final String notes;
  final ValueChanged<String> onChanged;

  @override
  State<_ExerciseNotesField> createState() => _ExerciseNotesFieldState();
}

class _ExerciseNotesFieldState extends State<_ExerciseNotesField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.notes,
  );

  @override
  void didUpdateWidget(covariant _ExerciseNotesField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text == widget.notes) return;
    _controller.value = TextEditingValue(
      text: widget.notes,
      selection: TextSelection.collapsed(offset: widget.notes.length),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      maxLength: 2000,
      minLines: 1,
      maxLines: 4,
      decoration: const InputDecoration(
        labelText: 'Exercise note',
        hintText: 'Seat, grip, cue…',
      ),
      onChanged: widget.onChanged,
    );
  }
}

class _WorkoutSkeleton extends StatelessWidget {
  const _WorkoutSkeleton();

  @override
  Widget build(BuildContext context) {
    final raised = LuqaPalette.of(context).raised;
    return Padding(
      padding: const EdgeInsets.all(LuqaSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(width: 220, height: 32, color: raised),
          const SizedBox(height: LuqaSpacing.xxl),
          Container(height: 56, color: raised),
          const SizedBox(height: LuqaSpacing.sm),
          Container(height: 56, color: raised),
          const SizedBox(height: LuqaSpacing.sm),
          Container(height: 56, color: raised),
        ],
      ),
    );
  }
}

class _WorkoutLoadError extends StatelessWidget {
  const _WorkoutLoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(LuqaSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: LuqaSpacing.lg),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
