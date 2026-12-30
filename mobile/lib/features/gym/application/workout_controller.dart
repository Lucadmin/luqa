import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/core/network/network_failure.dart';
import 'package:luqa/features/gym/application/gym_overview_controller.dart';
import 'package:luqa/features/gym/application/gym_sync_engine.dart';
import 'package:luqa/features/gym/data/gym_providers.dart';
import 'package:luqa/features/gym/data/gym_repository.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';

final workoutControllerProvider =
    NotifierProvider.family<WorkoutController, WorkoutState, String>(
      (sessionId) => WorkoutController(sessionId),
    );

class WorkoutSetDraft {
  const WorkoutSetDraft({this.weight = '', this.reps = '', this.note = ''});

  final String weight;
  final String reps;
  final String note;

  bool get hasContent =>
      weight.trim().isNotEmpty ||
      reps.trim().isNotEmpty ||
      note.trim().isNotEmpty;

  WorkoutSetDraft copyWith({String? weight, String? reps, String? note}) =>
      WorkoutSetDraft(
        weight: weight ?? this.weight,
        reps: reps ?? this.reps,
        note: note ?? this.note,
      );
}

class WorkoutExerciseDraft {
  const WorkoutExerciseDraft({
    required this.exerciseId,
    required this.name,
    required this.notes,
    required this.sets,
  });

  final String? exerciseId;
  final String name;
  final String notes;
  final List<WorkoutSetDraft> sets;

  int get completedSetCount => sets.where((set) => set.hasContent).length;

  /// Whether this is the exercise [other] is, going by the name while either
  /// of them has no id yet.
  bool isSameAs(WorkoutExerciseDraft other) =>
      exerciseId != null && other.exerciseId != null
      ? exerciseId == other.exerciseId
      : _nameKey(name) == _nameKey(other.name);

  WorkoutExerciseDraft copyWith({
    String? exerciseId,
    String? name,
    String? notes,
    List<WorkoutSetDraft>? sets,
  }) => WorkoutExerciseDraft(
    exerciseId: exerciseId ?? this.exerciseId,
    name: name ?? this.name,
    notes: notes ?? this.notes,
    sets: sets ?? this.sets,
  );
}

/// How the server decides that two spellings are the same exercise.
String _nameKey(String name) =>
    name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

class WorkoutDraft {
  const WorkoutDraft({
    required this.id,
    required this.dateKey,
    required this.locationId,
    required this.notes,
    required this.exercises,
    required this.endedAt,
  });

  factory WorkoutDraft.fromSession(GymSession session) => WorkoutDraft(
    id: session.id,
    dateKey: session.dateKey,
    locationId: session.locationId,
    notes: session.notes,
    endedAt: session.endedAt,
    exercises: [
      for (final exercise in session.exercises)
        WorkoutExerciseDraft(
          exerciseId: _knownId(exercise.exerciseId),
          name: exercise.name,
          notes: exercise.notes,
          sets: exercise.sets.isEmpty
              ? const [WorkoutSetDraft()]
              : [
                  for (final set in exercise.sets)
                    WorkoutSetDraft(
                      weight: set.weight == null
                          ? ''
                          : formatGymNumber(set.weight!),
                      reps: set.reps?.toString() ?? '',
                      note: set.note ?? '',
                    ),
                ],
        ),
    ],
  );

  final String id;
  final String dateKey;
  final String? locationId;
  final String notes;
  final List<WorkoutExerciseDraft> exercises;

  /// When the workout was finished, or null while it is still going. Editing
  /// a finished workout is allowed and does not reopen it — only the user
  /// saying so does, which is why [toWrite] leaves this out.
  final DateTime? endedAt;

  bool get isFinished => endedAt != null;

  WorkoutDraft copyWith({
    String? dateKey,
    Object? locationId = _unset,
    String? notes,
    List<WorkoutExerciseDraft>? exercises,
    Object? endedAt = _unset,
  }) => WorkoutDraft(
    id: id,
    dateKey: dateKey ?? this.dateKey,
    locationId: identical(locationId, _unset)
        ? this.locationId
        : locationId as String?,
    notes: notes ?? this.notes,
    exercises: exercises ?? this.exercises,
    endedAt: identical(endedAt, _unset) ? this.endedAt : endedAt as DateTime?,
  );

  GymSessionWrite toWrite() => GymSessionWrite(
    dateKey: dateKey,
    locationId: locationId,
    notes: notes,
    exercises: [
      for (final exercise in exercises)
        GymExerciseWrite(
          exerciseId: exercise.exerciseId,
          name: exercise.name,
          notes: exercise.notes,
          sets: [
            for (final set in exercise.sets)
              GymSetWrite(
                weight: parseGymWeight(set.weight),
                reps: parseGymReps(set.reps),
                note: set.note.trim().isEmpty ? null : set.note.trim(),
              ),
          ],
        ),
    ],
  );
}

/// An exercise typed by name is kept under a blank id until the server gives
/// it one. In the editor that is no id at all: sending the blank one back is
/// refused, and the whole workout is refused with it.
String? _knownId(String id) => id.isEmpty ? null : id;

const _unset = Object();

class WorkoutState {
  const WorkoutState({
    required this.sessionId,
    this.draft,
    this.overview,
    this.activeExerciseIndex = 0,
    this.activeHistory,
    this.isLoading = true,
    this.isLoadingHistory = false,
    this.isSaving = false,
    this.pendingWrites = 0,
    this.revision = 0,
    this.persistedRevision = 0,
    this.loadError,
    this.saveError,
  });

  final String sessionId;
  final WorkoutDraft? draft;
  final GymOverview? overview;
  final int activeExerciseIndex;
  final GymExerciseHistory? activeHistory;
  final bool isLoading;

  final bool isLoadingHistory;

  /// True only while the draft is being written to the device, which is
  /// measured in milliseconds. Reaching the server is [pendingWrites].
  final bool isSaving;

  /// Changes recorded on this device that the server has not acknowledged.
  final int pendingWrites;

  final int revision;
  final int persistedRevision;
  final String? loadError;
  final String? saveError;

  /// Edits not yet written to the device. Distinct from [pendingWrites],
  /// which is about the server.
  bool get hasUnsavedChanges => revision > persistedRevision;

  /// Everything the user typed is on the phone and, eventually, on the server.
  bool get isFullySynced =>
      !hasUnsavedChanges && !isSaving && pendingWrites == 0;

  WorkoutExerciseDraft? get activeExercise {
    final exercises = draft?.exercises;
    if (exercises == null || exercises.isEmpty) return null;
    final index = activeExerciseIndex.clamp(0, exercises.length - 1);
    return exercises[index];
  }

  GymLocation? get location => overview?.locationById(draft?.locationId);

  WorkoutState copyWith({
    WorkoutDraft? draft,
    GymOverview? overview,
    int? activeExerciseIndex,
    Object? activeHistory = _unset,
    bool? isLoading,
    bool? isLoadingHistory,
    bool? isSaving,
    int? pendingWrites,
    int? revision,
    int? persistedRevision,
    Object? loadError = _unset,
    Object? saveError = _unset,
  }) => WorkoutState(
    sessionId: sessionId,
    draft: draft ?? this.draft,
    overview: overview ?? this.overview,
    activeExerciseIndex: activeExerciseIndex ?? this.activeExerciseIndex,
    activeHistory: identical(activeHistory, _unset)
        ? this.activeHistory
        : activeHistory as GymExerciseHistory?,
    isLoading: isLoading ?? this.isLoading,
    isLoadingHistory: isLoadingHistory ?? this.isLoadingHistory,
    isSaving: isSaving ?? this.isSaving,
    pendingWrites: pendingWrites ?? this.pendingWrites,
    revision: revision ?? this.revision,
    persistedRevision: persistedRevision ?? this.persistedRevision,
    loadError: identical(loadError, _unset)
        ? this.loadError
        : loadError as String?,
    saveError: identical(saveError, _unset)
        ? this.saveError
        : saveError as String?,
  );
}

class WorkoutController extends Notifier<WorkoutState> {
  WorkoutController(this._sessionId);

  late GymRepository _repository;
  final String _sessionId;
  Timer? _autosaveTimer;
  Future<void>? _saveFuture;
  int _loadGeneration = 0;
  int _historyGeneration = 0;

  /// Set once the workout has been thrown away. Autosave outlives the screen
  /// — it runs on a timer and again as the app goes to the background — so
  /// without this a save could arrive after the delete and bring it back.
  bool _abandoned = false;

  static const autosaveDelay = Duration(milliseconds: 600);

  @override
  WorkoutState build() {
    _repository = ref.watch(gymRepositoryProvider);
    ref.onDispose(() => _autosaveTimer?.cancel());

    ref.listen(gymSyncEngineProvider, (previous, next) {
      if (!ref.mounted || next.pending == state.pendingWrites) return;
      state = state.copyWith(pendingWrites: next.pending);
    });

    Future<void>.microtask(load);
    // Listening reports what changes from here on, and a queue already
    // waiting when the workout is opened would read as fully synced.
    return WorkoutState(
      sessionId: _sessionId,
      pendingWrites: ref.read(gymSyncEngineProvider).pending,
    );
  }

  Future<void> load() async {
    final generation = ++_loadGeneration;
    state = state.copyWith(isLoading: true, loadError: null);

    // The two are loaded independently on purpose. The workout is the screen;
    // the overview only supplies gym names and exercise suggestions, and a
    // phone that has never loaded one must still be able to log a session.
    final overview = _repository
        .loadOverview()
        .then<GymOverview?>((value) => value)
        .catchError((Object _) => null);

    try {
      final session = await _repository.loadSession(_sessionId);
      final names = await overview;
      if (!ref.mounted || generation != _loadGeneration) return;
      state = state.copyWith(
        overview: names,
        draft: WorkoutDraft.fromSession(session),
        activeExerciseIndex: 0,
        activeHistory: null,
        isLoading: false,
        loadError: null,
        saveError: null,
      );
      await _loadActiveHistory();
    } on Object catch (error) {
      final names = await overview;
      if (!ref.mounted || generation != _loadGeneration) return;
      state = state.copyWith(
        overview: names,
        isLoading: false,
        loadError: describeNetworkFailure(
          error,
          whileDoing: 'opening the workout',
        ),
      );
    }
  }

  /// Catches up with the device when the workout's screen is opened again.
  ///
  /// This controller outlives the screen, so that a save still running when it
  /// closes is not cut off. That also means it is holding the workout as it
  /// was when the screen was last open, and a sync, a merge or the idle window
  /// may have changed it since. A save sends the whole workout, so typing one
  /// set into that old copy would undo all of it.
  Future<void> reopen() async {
    if (state.isLoading || _abandoned) return;
    if (state.draft == null || state.loadError != null) return load();
    // Something typed here never made it to the device. That copy is the
    // newer one; what is owed is another attempt at saving it.
    if (state.hasUnsavedChanges || state.isSaving) return flush();

    final revision = state.revision;
    final GymSession session;
    final GymOverview overview;
    try {
      session = await _repository.loadSession(_sessionId);
      overview = await _repository.loadOverview();
    } on Object {
      if (ref.mounted && revision == state.revision) await load();
      return;
    }
    if (!ref.mounted || revision != state.revision) return;

    final active = state.activeExercise;
    final draft = WorkoutDraft.fromSession(session);
    final index = active == null
        ? -1
        : draft.exercises.indexWhere((item) => item.isSameAs(active));
    state = state.copyWith(
      draft: draft,
      overview: overview,
      activeExerciseIndex: index < 0 ? 0 : index,
    );
    await _loadActiveHistory();
  }

  void selectExercise(int index) {
    final exercises = state.draft?.exercises ?? const <WorkoutExerciseDraft>[];
    if (index < 0 ||
        index >= exercises.length ||
        index == state.activeExerciseIndex) {
      return;
    }
    state = state.copyWith(
      activeExerciseIndex: index,
      activeHistory: null,
      isLoadingHistory: true,
    );
    unawaited(_loadActiveHistory());
  }

  void changeLocation(String? locationId) {
    final draft = state.draft;
    if (draft == null || draft.locationId == locationId) return;
    _edit(draft.copyWith(locationId: locationId));
    state = state.copyWith(activeHistory: null, isLoadingHistory: true);
    unawaited(_loadActiveHistory());
  }

  void addExercise({GymExercise? exercise, required String name}) {
    final draft = state.draft;
    if (draft == null) return;
    final added = WorkoutExerciseDraft(
      exerciseId: exercise?.id,
      name: exercise?.name ?? name.trim(),
      notes: exercise?.notes ?? '',
      sets: const [WorkoutSetDraft()],
    );
    // By name as well as by id: one typed a minute ago has no id yet and is
    // not in the library either, so it is still offered as a new exercise.
    final existing = draft.exercises.indexWhere((item) => item.isSameAs(added));
    if (existing >= 0) {
      selectExercise(existing);
      return;
    }
    if (exercise != null && exercise.archived) {
      unawaited(_restoreExercise(exercise.id));
    }
    final exercises = [...draft.exercises, added];
    _edit(draft.copyWith(exercises: exercises));
    state = state.copyWith(
      activeExerciseIndex: exercises.length - 1,
      activeHistory: null,
      isLoadingHistory: exercise != null,
    );
    if (exercise != null) unawaited(_loadActiveHistory());
  }

  /// Puts an exercise that was taken out of the library back in, because it
  /// is being trained again.
  Future<void> _restoreExercise(String id) async {
    try {
      await _repository.updateExercise(id: id, archived: false);
      await refreshOverview();
    } on Object {
      // The workout has it either way. It only stays out of the library.
    }
  }

  void removeActiveExercise() {
    final draft = state.draft;
    if (draft == null || draft.exercises.isEmpty) return;
    final exercises = [...draft.exercises]..removeAt(state.activeExerciseIndex);
    final nextIndex = exercises.isEmpty
        ? 0
        : state.activeExerciseIndex.clamp(0, exercises.length - 1);
    _edit(draft.copyWith(exercises: exercises));
    state = state.copyWith(
      activeExerciseIndex: nextIndex,
      activeHistory: null,
      isLoadingHistory: exercises.isNotEmpty,
    );
    if (exercises.isNotEmpty) unawaited(_loadActiveHistory());
  }

  void addSet() {
    final active = state.activeExercise;
    if (active == null) return;
    _replaceActive(
      active.copyWith(sets: [...active.sets, const WorkoutSetDraft()]),
    );
  }

  void updateSet(int index, {String? weight, String? reps, String? note}) {
    final active = state.activeExercise;
    if (active == null || index < 0 || index >= active.sets.length) return;
    final sets = [...active.sets];
    sets[index] = sets[index].copyWith(weight: weight, reps: reps, note: note);
    _replaceActive(active.copyWith(sets: sets));
  }

  void removeSet(int index) {
    final active = state.activeExercise;
    if (active == null || active.sets.length <= 1) return;
    final sets = [...active.sets]..removeAt(index);
    _replaceActive(active.copyWith(sets: sets));
  }

  void updateExerciseNotes(String notes) {
    final active = state.activeExercise;
    if (active != null) _replaceActive(active.copyWith(notes: notes));
  }

  void updateWorkoutNotes(String notes) {
    final draft = state.draft;
    if (draft != null) _edit(draft.copyWith(notes: notes));
  }

  void _replaceActive(WorkoutExerciseDraft exercise) {
    final draft = state.draft;
    if (draft == null) return;
    final exercises = [...draft.exercises];
    exercises[state.activeExerciseIndex] = exercise;
    _edit(draft.copyWith(exercises: exercises));
  }

  /// Finishes the workout, or reopens a finished one.
  ///
  /// Everything typed goes in first: the last set is usually entered seconds
  /// before the button is pressed, and it belongs inside the workout rather
  /// than after the end of it.
  Future<bool> setFinished(bool finished) async {
    final draft = state.draft;
    if (draft == null || _abandoned) return false;
    await flush();
    if (!ref.mounted) return false;
    // The save failed and has said so. Finishing closes the screen, and with
    // it the only place those sets still exist.
    if (state.hasUnsavedChanges) return false;
    final endedAt = finished ? ref.read(gymClockProvider)() : null;
    // On screen straight away; the workout is over whether or not the server
    // has been told, which is the same promise every other write here makes.
    state = state.copyWith(
      draft: state.draft?.copyWith(endedAt: endedAt),
      saveError: null,
    );
    try {
      await _repository.endSession(draft.id, endedAt);
      return true;
    } on Object catch (error) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        draft: state.draft?.copyWith(endedAt: draft.endedAt),
        saveError: describeNetworkFailure(
          error,
          whileDoing: finished ? 'finishing the workout' : 'reopening it',
        ),
      );
      return false;
    }
  }

  /// Stops autosaving for good, because the workout is being deleted.
  void abandon() {
    _abandoned = true;
    _autosaveTimer?.cancel();
    _autosaveTimer = null;
  }

  /// Takes [abandon] back: the workout could not be deleted, so it is still
  /// here and what is typed into it still counts.
  void keep() {
    _abandoned = false;
    if (state.hasUnsavedChanges) unawaited(flush());
  }

  void _edit(WorkoutDraft draft) {
    if (_abandoned) return;
    state = state.copyWith(
      draft: draft,
      revision: state.revision + 1,
      saveError: null,
    );
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(autosaveDelay, () => unawaited(flush()));
  }

  Future<void> _loadActiveHistory() async {
    final exercise = state.activeExercise;
    final draft = state.draft;
    final exerciseId = exercise?.exerciseId;
    if (exerciseId == null || draft == null) {
      if (ref.mounted) {
        state = state.copyWith(activeHistory: null, isLoadingHistory: false);
      }
      return;
    }
    final generation = ++_historyGeneration;
    state = state.copyWith(isLoadingHistory: true);
    try {
      final history = await _repository.loadExerciseHistory(
        exerciseId,
        locationId: draft.locationId,
        beforeSessionId: draft.id,
      );
      if (!ref.mounted || generation != _historyGeneration) return;
      if (state.activeExercise?.exerciseId != exerciseId) return;
      state = state.copyWith(activeHistory: history, isLoadingHistory: false);
    } on Object {
      if (!ref.mounted || generation != _historyGeneration) return;
      state = state.copyWith(activeHistory: null, isLoadingHistory: false);
    }
  }

  Future<void> flush() {
    _autosaveTimer?.cancel();
    if (_abandoned) return Future<void>.value();
    final existing = _saveFuture;
    if (existing != null) return existing;
    final future = _drainSaves();
    _saveFuture = future;
    return future.whenComplete(() {
      if (identical(_saveFuture, future)) _saveFuture = null;
    });
  }

  Future<void> retrySave() => flush();

  Future<void> refreshOverview() async {
    try {
      final overview = await _repository.loadOverview();
      if (ref.mounted) state = state.copyWith(overview: overview);
    } on Object {
      // The workout draft remains fully usable with the gyms/exercises already
      // loaded. The next explicit retry or screen open will refresh them.
    }
  }

  Future<void> _drainSaves() async {
    while (ref.mounted && state.hasUnsavedChanges) {
      final draft = state.draft;
      if (draft == null) return;
      final revision = state.revision;
      state = state.copyWith(isSaving: true, saveError: null);
      try {
        final saved = await _repository.saveSession(draft.id, draft.toWrite());
        if (!ref.mounted) return;
        final local = state.draft;
        state = state.copyWith(
          draft: local == null ? null : _adoptIds(local, draft, saved),
          persistedRevision: revision,
          isSaving: false,
          saveError: null,
        );
        // The gym goes by another id than the one that was picked, so the
        // list this screen reads its name from is out of date.
        if (saved.locationId != null && state.location == null) {
          unawaited(refreshOverview());
        }
      } on Object catch (error) {
        if (!ref.mounted) return;
        state = state.copyWith(
          isSaving: false,
          saveError: describeNetworkFailure(
            error,
            whileDoing: 'saving the workout',
          ),
        );
        return;
      }
    }
    if (ref.mounted && state.isSaving) {
      state = state.copyWith(isSaving: false);
    }
  }
}

/// Takes over the ids [saved] came back with, leaving everything typed since
/// [sent] alone.
WorkoutDraft _adoptIds(
  WorkoutDraft local,
  WorkoutDraft sent,
  GymSession saved,
) {
  final exercises = <WorkoutExerciseDraft>[];
  for (var index = 0; index < local.exercises.length; index += 1) {
    final exercise = local.exercises[index];
    if (exercise.exerciseId != null) {
      exercises.add(exercise);
      continue;
    }
    GymSessionExercise? match;
    if (index < saved.exercises.length &&
        saved.exercises[index].name.toLowerCase() ==
            exercise.name.toLowerCase()) {
      match = saved.exercises[index];
    } else {
      for (final candidate in saved.exercises) {
        if (candidate.name.toLowerCase() == exercise.name.toLowerCase()) {
          match = candidate;
          break;
        }
      }
    }
    exercises.add(
      match == null
          ? exercise
          : exercise.copyWith(exerciseId: _knownId(match.exerciseId)),
    );
  }
  return local.copyWith(
    exercises: exercises,
    // Only while it is still the gym that was sent; one picked in the
    // meantime is the newer answer.
    locationId: local.locationId == sent.locationId
        ? saved.locationId
        : local.locationId,
  );
}
