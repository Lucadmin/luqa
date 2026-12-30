import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/core/network/network_failure.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/today/application/sync_engine.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:luqa/features/today/data/today_repository.dart';
import 'package:luqa/features/today/domain/category.dart';
import 'package:luqa/features/today/domain/sleep_entry.dart';
import 'package:luqa/features/today/domain/time_entry.dart';
import 'package:luqa/features/today/domain/timeline_geometry.dart';

/// The clock the screen opens on. Overridden in tests so every date-dependent
/// widget is deterministic.
///
/// To be read, not watched: nothing keeps it alive, so whatever opens later
/// asks again instead of being handed the moment the app was started.
final currentTimeProvider = Provider.autoDispose<DateTime>(
  (ref) => DateTime.now(),
);

final timelineControllerProvider =
    NotifierProvider.autoDispose<TimelineController, TimelineState>(
      TimelineController.new,
    );

/// The start a running timer is given when somebody types [hour]:[minute]: the
/// day nearest the one it has now that does not put it in the future. By the
/// calendar rather than by 24 hours, so a clock change does not move it.
DateTime runningStartAt(
  DateTime current, {
  required int hour,
  required int minute,
  required DateTime now,
}) {
  DateTime on(int offset) =>
      DateTime(current.year, current.month, current.day + offset, hour, minute);
  Duration distance(DateTime value) => value.difference(current).abs();
  final past = [on(-1), on(0), on(1)].where((value) => !value.isAfter(now));
  return past.isEmpty
      ? on(-1)
      : past.reduce((a, b) => distance(b) < distance(a) ? b : a);
}

/// A block being created or reshaped directly on the grid. It floats above the
/// timeline until it is saved, so dragging it never disturbs the entries
/// underneath.
class TimelineDraft {
  const TimelineDraft({
    required this.start,
    required this.end,
    this.original,
    this.description = '',
    this.categoryId,
    this.personIds = const [],
  });

  /// The entry being reshaped, as it was when it was picked up. Null for a
  /// new block.
  ///
  /// Kept whole rather than by id: the timeline can scroll weeks away from the
  /// entry and unload it, and saving has to know what was changed and what was
  /// merely carried along.
  final TimeEntry? original;
  final DateTime start;
  final DateTime end;
  final String description;
  final String? categoryId;

  /// Who was there, complete.
  final List<String> personIds;

  String? get entryId => original?.id;

  bool get isNew => original == null;

  Duration get duration => end.difference(start);

  /// Whether throwing this draft away would lose something somebody did: text,
  /// a category or people on a new block, any change to a reshaped one. A tap
  /// elsewhere may replace a draft without asking only while this is false.
  bool get hasUnsavedWork {
    final original = this.original;
    if (original == null) {
      return description.trim().isNotEmpty ||
          categoryId != null ||
          personIds.isNotEmpty;
    }
    return !EntryPatch.changing(
      original,
      description: description.trim(),
      categoryId: categoryId,
      start: start,
      end: end,
      personIds: personIds,
    ).isEmpty;
  }

  TimelineDraft copyWith({
    DateTime? start,
    DateTime? end,
    String? description,
    String? categoryId,
    bool clearCategory = false,
    List<String>? personIds,
  }) => TimelineDraft(
    original: original,
    start: start ?? this.start,
    end: end ?? this.end,
    description: description ?? this.description,
    personIds: personIds ?? this.personIds,
    categoryId: clearCategory ? null : categoryId ?? this.categoryId,
  );
}

class TimelineState {
  const TimelineState({
    required this.visibleDay,
    required this.windowFrom,
    required this.windowTo,
    required this.entries,
    required this.sleep,
    required this.categories,
    this.draft,
    this.isLoading = false,
    this.isRefreshing = false,
    this.isOffline = false,
    this.pendingWrites = 0,
    this.discarded = const [],
    this.error,
  });

  factory TimelineState.initial(DateTime now) {
    final day = startOfLogicalDay(now);
    final from = windowFromFor(day);
    return TimelineState(
      visibleDay: day,
      windowFrom: from,
      windowTo: addDays(from, windowDays),
      entries: const [],
      sleep: const [],
      categories: const [],
      isLoading: true,
    );
  }

  static const windowDays = 21;

  /// Three weeks of data, quantised to whole weeks, so the window key only
  /// changes every seventh day of scrolling and always keeps a week of slack
  /// on either side of the screen.
  static DateTime windowFromFor(DateTime day) {
    final weekday = ((dayNumber(day) % 7) + 7) % 7;
    return addDays(startOfDay(day), -weekday - 7);
  }

  /// The logical day shown at the top of the viewport.
  final DateTime visibleDay;
  final DateTime windowFrom;
  final DateTime windowTo;
  final List<TimeEntry> entries;
  final List<SleepEntry> sleep;
  final List<Category> categories;
  final TimelineDraft? draft;
  final bool isLoading;
  final bool isRefreshing;
  final bool isOffline;

  /// Changes made here that the server has not acknowledged yet. Nothing waits
  /// on them; the count exists so the header can say so quietly.
  final int pendingWrites;

  /// Changes the server refused outright, which this device has given up on.
  /// The user has to be told; there is nothing to retry.
  final List<DiscardedWrite> discarded;

  final String? error;

  TimeEntry? get runningEntry {
    for (final entry in entries) {
      if (entry.isRunning) return entry;
    }
    return null;
  }

  Category? categoryById(String? id) {
    if (id == null) return null;
    for (final category in categories) {
      if (category.id == id) return category;
    }
    return null;
  }

  /// Time logged on a logical day. An entry counts towards the day it started
  /// in, so a block running past midnight is never counted twice.
  Duration trackedOn(DateTime day, DateTime now) {
    final key = dayNumber(day);
    var minutes = 0;
    for (final entry in entries) {
      if (dayNumber(startOfLogicalDay(entry.start)) != key) continue;
      minutes += entry.endOrNow(now).difference(entry.start).inMinutes;
    }
    return Duration(minutes: minutes < 0 ? 0 : minutes);
  }

  /// Sleep is attributed to the logical day it woke up in.
  Duration sleepOn(DateTime day) {
    final key = dayNumber(day);
    var total = Duration.zero;
    for (final entry in sleep) {
      if (dayNumber(startOfLogicalDay(entry.end)) != key) continue;
      total += entry.asleep;
    }
    return total;
  }

  /// Most recently finished activities, newest first, one row per distinct
  /// description-and-category pair.
  List<RecentActivity> get recentActivities {
    final sorted = [...entries]
      ..sort((left, right) => right.start.compareTo(left.start));
    final seen = <String>{};
    final recent = <RecentActivity>[];
    for (final entry in sorted) {
      if (entry.description.trim().isEmpty) continue;
      final key = '${entry.description.trim()}#${entry.categoryId ?? ''}';
      if (!seen.add(key)) continue;
      recent.add(
        RecentActivity(
          description: entry.description.trim(),
          categoryId: entry.categoryId,
        ),
      );
      if (recent.length == 6) break;
    }
    return recent;
  }

  TimelineState copyWith({
    DateTime? visibleDay,
    DateTime? windowFrom,
    DateTime? windowTo,
    List<TimeEntry>? entries,
    List<SleepEntry>? sleep,
    List<Category>? categories,
    TimelineDraft? draft,
    bool clearDraft = false,
    bool? isLoading,
    bool? isRefreshing,
    bool? isOffline,
    int? pendingWrites,
    List<DiscardedWrite>? discarded,
    String? error,
    bool clearError = false,
  }) => TimelineState(
    visibleDay: visibleDay ?? this.visibleDay,
    windowFrom: windowFrom ?? this.windowFrom,
    windowTo: windowTo ?? this.windowTo,
    entries: entries ?? this.entries,
    sleep: sleep ?? this.sleep,
    categories: categories ?? this.categories,
    draft: clearDraft ? null : draft ?? this.draft,
    isLoading: isLoading ?? this.isLoading,
    isRefreshing: isRefreshing ?? this.isRefreshing,
    isOffline: isOffline ?? this.isOffline,
    pendingWrites: pendingWrites ?? this.pendingWrites,
    discarded: discarded ?? this.discarded,
    error: clearError ? null : error ?? this.error,
  );
}

class TimelineController extends Notifier<TimelineState> {
  late TodayRepository _repository;
  Timer? _windowDebounce;
  int _loadGeneration = 0;

  /// Local writes that have not reached the store yet, and how many ever have.
  /// Together they tell a read whether what it found is already out of date.
  final Set<Future<void>> _writing = {};
  int _written = 0;

  Future<bool>? _committing;
  Future<bool>? _starting;

  /// Fast scrolling crosses many days; let it settle before asking the server
  /// for a window the user has already scrolled past.
  static const _windowSettleDelay = Duration(milliseconds: 250);

  @override
  TimelineState build() {
    _repository = ref.watch(todayRepositoryProvider);
    final now = ref.read(currentTimeProvider);
    ref.onDispose(() => _windowDebounce?.cancel());

    // Local writes are already on screen; this is about what came back. Once a
    // round of the queue reaches the server, its rows are canonical there, so
    // pull them down and drop the local overlay.
    ref.listen(syncEngineProvider, (previous, next) {
      if (!ref.mounted) return;
      if (next.pending != state.pendingWrites ||
          next.discarded != state.discarded) {
        state = state.copyWith(
          pendingWrites: next.pending,
          discarded: next.discarded,
        );
      }
      if (previous != null && next.rounds > previous.rounds) {
        unawaited(_reload());
      }
    });

    // The engine outlives this screen, so what it already holds is news here:
    // the listener above only hears about the next change.
    final sync = ref.read(syncEngineProvider);
    final initial = TimelineState.initial(
      now,
    ).copyWith(pendingWrites: sync.pending, discarded: sync.discarded);
    Future<void>.microtask(
      () => _load(initial.windowFrom, initial.windowTo, allowCache: true),
    );
    return initial;
  }

  /// Reads the days on screen again, wherever the timeline has got to.
  ///
  /// Not the window that happens to be loaded: between a scroll and the load
  /// that follows it those differ, and reading the old one would cancel the
  /// new.
  Future<void> _reload() {
    final from = TimelineState.windowFromFor(state.visibleDay);
    return _load(from, addDays(from, TimelineState.windowDays));
  }

  /// Catches up with the server without making a show of it, for a return to
  /// the app that nobody asked to be told about.
  Future<void> catchUp() => _reload();

  Future<void> _load(
    DateTime from,
    DateTime to, {
    bool allowCache = false,
  }) async {
    final generation = ++_loadGeneration;

    // The device's own rows. This is the answer, not a placeholder for one.
    try {
      if (!await _show(from, to, generation)) return;
    } on Object catch (error) {
      if (!ref.mounted || generation != _loadGeneration) return;
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        error: describeNetworkFailure(
          error,
          whileDoing: 'loading the timeline',
        ),
      );
      return;
    }

    // Catching up happens behind the screen, which is already correct. Not
    // reaching the server is a status, not an error: it only means nothing
    // new arrived.
    final local = ref.read(localFirstTodayRepositoryProvider);
    if (local == null) {
      if (ref.mounted && generation == _loadGeneration) {
        state = state.copyWith(isRefreshing: false);
      }
      return;
    }
    try {
      await local.pull();
      if (!ref.mounted || generation != _loadGeneration) return;
      if (!await _show(from, to, generation)) return;
      state = state.copyWith(isRefreshing: false, isOffline: false);
    } on Object {
      if (!ref.mounted || generation != _loadGeneration) return;
      state = state.copyWith(isRefreshing: false, isOffline: true);
    }
  }

  /// Paints the store's rows for a window. False when something newer took
  /// over while they were being read.
  Future<bool> _show(DateTime from, DateTime to, int generation) async {
    while (true) {
      final written = _written;
      final local = ref.read(localFirstTodayRepositoryProvider);
      final categories = await _repository.loadCategories();
      final window = await _repository.loadWindow(from, to);
      if (!ref.mounted) return false;
      final running = await local?.runningEntry();
      if (!ref.mounted) return false;
      final draftCategoryId = state.draft?.categoryId;
      final currentCategoryId = await local?.currentCategoryId(draftCategoryId);
      if (!ref.mounted || generation != _loadGeneration) return false;

      // The screen shows a change before the store holds it. Rows read around
      // a write would take that change back off the screen, and nothing would
      // put it there again until the next load.
      if (_writing.isNotEmpty) {
        await Future.wait(_writing.toList());
        if (!ref.mounted || generation != _loadGeneration) return false;
        continue;
      }
      if (written != _written) continue;

      final draft = state.draft;
      state = state.copyWith(
        windowFrom: from,
        windowTo: to,
        entries: running == null
            ? window.entries
            : _put(window.entries, running),
        sleep: window.sleep,
        categories: categories,
        draft: currentCategoryId != null && draft?.categoryId == draftCategoryId
            ? draft?.copyWith(categoryId: currentCategoryId)
            : draft,
        isLoading: false,
        clearError: true,
      );
      return true;
    }
  }

  /// Runs a write to the store so that reads know to wait for it.
  Future<T> _write<T>(Future<T> Function() write) async {
    final done = Completer<void>();
    _writing.add(done.future);
    try {
      return await write();
    } finally {
      _writing.remove(done.future);
      _written++;
      done.complete();
    }
  }

  /// Reported by the timeline as it scrolls. Cheap while the day stays inside
  /// the loaded window; past its edge it schedules the next fetch.
  void setVisibleDay(DateTime day) {
    final normalized = startOfDay(day);
    if (dayNumber(normalized) == dayNumber(state.visibleDay)) return;
    state = state.copyWith(visibleDay: normalized);

    final from = TimelineState.windowFromFor(normalized);
    if (dayNumber(from) == dayNumber(state.windowFrom)) return;

    _windowDebounce?.cancel();
    _windowDebounce = Timer(_windowSettleDelay, () {
      if (!ref.mounted) return;
      final target = TimelineState.windowFromFor(state.visibleDay);
      if (dayNumber(target) == dayNumber(state.windowFrom)) return;
      state = state.copyWith(isRefreshing: true);
      _load(target, addDays(target, TimelineState.windowDays));
    });
  }

  /// The user has read the notice about a change that could not be saved.
  Future<void> acknowledgeDiscarded() =>
      ref.read(syncEngineProvider.notifier).acknowledgeDiscarded();

  Future<void> refresh() async {
    state = state.copyWith(
      isRefreshing: true,
      isOffline: false,
      clearError: true,
    );
    // One gesture, one meaning: catch up with the server. Sending first means
    // the reload that follows cannot overwrite a local change with an older
    // server copy of the same row.
    await ref.read(syncEngineProvider.notifier).sync();
    if (!ref.mounted) return;
    await _reload();
  }

  // Draft block ---------------------------------------------------------------

  void beginDraft(DateTime start, DateTime end) {
    state = state.copyWith(
      draft: TimelineDraft(start: start, end: end),
      clearError: true,
    );
  }

  /// Reshape an existing entry on the grid rather than in a form.
  void beginReshaping(TimeEntry entry) {
    if (entry.isRunning) return;
    state = state.copyWith(
      draft: TimelineDraft(
        original: entry,
        start: entry.start,
        end: entry.end!,
        description: entry.description,
        categoryId: entry.categoryId,
        personIds: entry.personIds,
      ),
      clearError: true,
    );
  }

  void moveDraft(DateTime start, DateTime end) {
    final draft = state.draft;
    if (draft == null) return;
    state = state.copyWith(
      draft: draft.copyWith(start: start, end: end),
    );
  }

  void describeDraft(String description) {
    final draft = state.draft;
    if (draft == null) return;
    state = state.copyWith(draft: draft.copyWith(description: description));
  }

  void categoriseDraft(String? categoryId) {
    final draft = state.draft;
    if (draft == null) return;
    state = state.copyWith(
      draft: draft.copyWith(
        categoryId: categoryId,
        clearCategory: categoryId == null,
      ),
    );
  }

  /// Records who was there on the draft. The complete set, not a diff.
  void tagDraft(List<String> personIds) {
    final draft = state.draft;
    if (draft == null) return;
    state = state.copyWith(draft: draft.copyWith(personIds: personIds));
  }

  void cancelDraft() {
    state = state.copyWith(clearDraft: true, clearError: true);
  }

  /// Commit the draft, whether it is a new block or an entry being reshaped.
  ///
  /// The block is on the timeline before this returns. Sending it is the sync
  /// engine's problem, and one it can take all day over.
  ///
  /// Pressing save twice is answered once: the draft stays up until the store
  /// has it, and a second commit would keep the block a second time.
  Future<bool> commitDraft() =>
      _committing ??= _commitDraft().whenComplete(() => _committing = null);

  Future<bool> _commitDraft() async {
    final draft = state.draft;
    if (draft == null) return false;
    if (!draft.end.isAfter(draft.start)) {
      state = state.copyWith(error: 'End must be after start.');
      return false;
    }

    try {
      final TimeEntry saved;
      final original = draft.original;
      if (original == null) {
        saved = await _write(
          () => _repository.addEntry(
            NewTimeEntry(
              description: draft.description.trim(),
              categoryId: draft.categoryId,
              start: draft.start,
              end: draft.end,
              personIds: draft.personIds,
            ),
          ),
        );
      } else {
        final patch = EntryPatch.changing(
          original,
          description: draft.description.trim(),
          categoryId: draft.categoryId,
          start: draft.start,
          end: draft.end,
          personIds: draft.personIds,
        );
        if (patch.isEmpty) {
          state = state.copyWith(clearDraft: true, clearError: true);
          return true;
        }
        saved = await _write(
          () => _repository.updateEntry(
            _entryById(original.id) ?? original,
            patch,
          ),
        );
      }
      if (!ref.mounted) return false;
      state = state.copyWith(
        entries: _put(state.entries, saved),
        clearDraft: true,
        clearError: true,
      );
      return true;
    } on Object catch (error) {
      // Only a failure to record the change locally reaches here, and that one
      // really does mean the block was not kept.
      if (!ref.mounted) return false;
      state = state.copyWith(
        error: describeNetworkFailure(error, whileDoing: 'saving that block'),
      );
      return false;
    }
  }

  // Entry edits ---------------------------------------------------------------

  Future<bool> editEntry(String id, EntryPatch patch) async {
    if (patch.isEmpty) return true;
    final existing = _entryById(id);
    if (existing == null) {
      state = state.copyWith(
        error:
            'That entry is no longer on the timeline, so the change was '
            'not saved.',
      );
      return false;
    }
    return _edit(existing, patch);
  }

  Future<bool> _edit(TimeEntry existing, EntryPatch patch) async {
    state = state.copyWith(
      entries: _sorted(_applyLocally(state.entries, existing.id, patch)),
      clearError: true,
    );
    try {
      final updated = await _write(
        () => _repository.updateEntry(existing, patch),
      );
      if (!ref.mounted) return false;
      state = state.copyWith(entries: _put(state.entries, updated));
      return true;
    } on Object catch (error) {
      if (!ref.mounted) return false;
      // Only this entry goes back. Others may have arrived or changed while
      // the write was failing.
      state = state.copyWith(
        entries: _put(state.entries, existing),
        error: describeNetworkFailure(error, whileDoing: 'saving that change'),
      );
      return false;
    }
  }

  /// Removes the entry locally first and hands back what was deleted, so the
  /// caller can offer an undo without another round trip.
  Future<TimeEntry?> deleteEntry(String id) async {
    // A block being reshaped can have been scrolled out of the loaded days,
    // and the draft still holds it.
    final original = state.draft?.original;
    final removed = _entryById(id) ?? (original?.id == id ? original : null);
    if (removed == null) return null;

    state = state.copyWith(
      entries: state.entries
          .where((entry) => entry.id != id)
          .toList(growable: false),
      // Only the draft of the block being deleted goes with it. One being
      // composed beside it is somebody's work.
      clearDraft: state.draft?.entryId == id,
      clearError: true,
    );
    try {
      await _write(() => _repository.deleteEntry(id));
      return removed;
    } on Object catch (error) {
      if (!ref.mounted) return null;
      state = state.copyWith(
        entries: _put(state.entries, removed),
        error: describeNetworkFailure(error, whileDoing: 'deleting that entry'),
      );
      return null;
    }
  }

  /// Puts a deleted entry back by recreating it, which is what an undo does.
  Future<void> restoreEntry(TimeEntry entry) async {
    try {
      final created = await _write(
        () => _repository.addEntry(
          NewTimeEntry(
            description: entry.description,
            categoryId: entry.categoryId,
            start: entry.start,
            end: entry.end,
            personIds: entry.personIds,
          ),
        ),
      );
      if (!ref.mounted) return;
      state = state.copyWith(entries: _put(state.entries, created));
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        error: describeNetworkFailure(
          error,
          whileDoing: 'restoring that entry',
        ),
      );
    }
  }

  // Running timer -------------------------------------------------------------

  /// Pressing start twice starts one timer. A second would stop the first the
  /// moment it began and leave it on the day as a sliver nobody logged.
  Future<bool> startTimer({
    required String description,
    String? categoryId,
    DateTime? at,
  }) => _starting ??= _startTimer(
    description: description,
    categoryId: categoryId,
    at: at ?? DateTime.now(),
  ).whenComplete(() => _starting = null);

  Future<bool> _startTimer({
    required String description,
    required String? categoryId,
    required DateTime at,
  }) async {
    try {
      final started = await _write(
        () => _repository.addEntry(
          NewTimeEntry(
            description: description.trim(),
            categoryId: categoryId,
            start: at,
            end: null,
          ),
        ),
      );
      if (!ref.mounted) return false;
      // The server closes whichever timer was already running, so mirror that
      // locally rather than showing two live blocks until the next refresh.
      final entries = [
        for (final entry in state.entries)
          if (entry.isRunning && entry.id != started.id)
            entry.copyWith(end: entry.endingAt(started.start))
          else
            entry,
      ];
      state = state.copyWith(entries: _put(entries, started), clearError: true);
      return true;
    } on Object catch (error) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        error: describeNetworkFailure(error, whileDoing: 'starting the timer'),
      );
      return false;
    }
  }

  Future<bool> stopTimer({DateTime? at}) async {
    final now = at ?? DateTime.now();
    // Asked of the store too, for a stop that comes before the first load —
    // from the habits tab, say.
    final running =
        state.runningEntry ??
        await ref.read(localFirstTodayRepositoryProvider)?.runningEntry();
    if (running == null || !ref.mounted) return false;
    return _edit(running, EntryPatch(end: running.endingAt(now)));
  }

  /// Moves the running timer's start without stopping it.
  ///
  /// A clock time names no day, so [runningStartAt] picks one.
  Future<bool> correctRunningStart({
    required int hour,
    required int minute,
    DateTime? now,
  }) async {
    final running = state.runningEntry;
    if (running == null) return false;
    // Picking the time it already has must not shave the seconds off it.
    if (hour == running.start.hour && minute == running.start.minute) {
      return true;
    }
    return editEntry(
      running.id,
      EntryPatch(
        start: runningStartAt(
          running.start,
          hour: hour,
          minute: minute,
          now: now ?? DateTime.now(),
        ),
      ),
    );
  }

  TimeEntry? _entryById(String id) {
    for (final entry in state.entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  /// [onError] takes the failure instead of [TimelineState.error], for a
  /// caller that is a sheet: the screen's own message would be behind it.
  Future<Category?> addCategory(
    String name, {
    void Function(String message)? onError,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    try {
      final category = await _write(() => _repository.addCategory(trimmed));
      if (!ref.mounted) return null;
      final categories =
          state.categories.any((existing) => existing.id == category.id)
          ? state.categories
          : ([...state.categories, category]
              ..sort((left, right) => left.name.compareTo(right.name)));
      state = state.copyWith(categories: categories, clearError: true);
      return category;
    } on Object catch (error) {
      if (!ref.mounted) return null;
      final message = describeNetworkFailure(
        error,
        whileDoing: 'creating that category',
      );
      if (onError != null) {
        onError(message);
      } else {
        state = state.copyWith(error: message);
      }
      return null;
    }
  }

  static List<TimeEntry> _sorted(List<TimeEntry> entries) =>
      [...entries]..sort((left, right) => left.start.compareTo(right.start));

  /// [entry] in its place, whether or not an older copy was already there.
  static List<TimeEntry> _put(List<TimeEntry> entries, TimeEntry entry) =>
      _sorted([
        for (final existing in entries)
          if (existing.id != entry.id) existing,
        entry,
      ]);

  static List<TimeEntry> _applyLocally(
    List<TimeEntry> entries,
    String id,
    EntryPatch patch,
  ) => [
    for (final entry in entries)
      if (entry.id == id)
        entry.copyWith(
          description: patch.description,
          categoryId: patch.categoryId,
          clearCategory: patch.clearCategory,
          start: patch.start,
          end: patch.end,
          personIds: patch.personIds,
        )
      else
        entry,
  ];
}
