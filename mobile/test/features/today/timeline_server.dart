import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/storage/luqa_store.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/auth/application/auth_controller.dart';
import 'package:luqa/features/today/application/sync_engine.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/data/outbox.dart';
import 'package:luqa/features/today/data/timeline_local_store.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:luqa/features/today/domain/time_entry.dart';
import 'package:luqa_api/api.dart' as api;

import '../../helpers/pump_luqa.dart';
import '../../helpers/test_store.dart';
import '../../helpers/transport_failures.dart';
import 'sync_engine_harness.dart';

/// A server that keeps the promises `src/lib/server/today.ts` makes.
///
/// [FakeApi] accepts anything, which is enough to prove a write was sent and
/// not enough to prove it had any effect. The three rules that matter here are
/// the ones a phone can trip over: a create repeated under the same id answers
/// with the row it already made and ignores the new body, an edit or delete of
/// a row that is gone is a 404, and a delta is a snapshot from when it was
/// asked for rather than from when it arrives.
class TimelineServer extends FakeApi {
  final Map<String, TimeEntry> rows = {};
  final Set<String> tombstones = {};
  final Map<String, int> _changedAt = {};
  int _clock = 0;

  final Map<String, String> categories = {};
  final Map<String, int> _categoryChangedAt = {};

  /// Null accepts any tag. Otherwise unknown people are dropped without a
  /// word, which is what the real one does.
  Set<String>? knownPeople;

  int creates = 0;
  final List<api.UpdateTimeEntryRequest> updates = [];

  /// The write lands and its answer is held back until this completes.
  Completer<void>? holdCreate;
  Completer<void>? holdUpdate;

  /// The delta is taken and its delivery held back until this completes.
  Completer<void>? holdPull;
  int pulls = 0;

  /// The write lands; the answer never arrives.
  bool loseCreateResponse = false;

  bool refuseCreates = false;
  bool refuseUpdates = false;

  void put(TimeEntry entry) {
    rows[entry.id] = entry;
    _changedAt[entry.id] = ++_clock;
  }

  void putCategory(String id, String name) {
    categories[id] = name;
    _categoryChangedAt[id] = ++_clock;
  }

  void remove(String id) {
    rows.remove(id);
    tombstones.add(id);
    _changedAt[id] = ++_clock;
  }

  void _reach() {
    if (offline) throw noSignal();
  }

  static api.TimeEntry _dto(TimeEntry entry) => api.TimeEntry(
    id: entry.id,
    description: entry.description,
    categoryId: entry.categoryId,
    startTime: entry.start.toUtc(),
    endTime: entry.end?.toUtc(),
    source_: api.EntrySource.APP,
    personIds: entry.personIds,
  );

  List<String> _known(List<String> ids) => [
    for (final id in ids)
      if (knownPeople?.contains(id) ?? true) id,
  ];

  void _checkCategory(String? id) {
    if (id != null && !categories.containsKey(id)) {
      throw api.ApiException(400, 'Unknown category');
    }
  }

  @override
  Future<api.TimeEntry> createTimeEntry({
    String? id,
    required String description,
    required String? categoryId,
    required DateTime start,
    required DateTime? end,
    List<String> personIds = const [],
  }) async {
    _reach();
    creates++;
    if (refuseCreates) throw api.ApiException(400, 'Refused');
    if (!rows.containsKey(id) && !tombstones.contains(id)) {
      _checkCategory(categoryId);
      if (end != null && !end.isAfter(start)) {
        throw api.ApiException(400, 'End must be after start');
      }
      if (end == null) {
        for (final open in rows.values.where((row) => row.isRunning).toList()) {
          put(open.copyWith(end: start));
        }
      }
      put(
        TimeEntry(
          id: id!,
          description: description,
          categoryId: categoryId,
          start: start.toLocal(),
          end: end?.toLocal(),
          personIds: _known(personIds),
        ),
      );
    }
    final answer = rows[id];
    await holdCreate?.future;
    if (loseCreateResponse) {
      loseCreateResponse = false;
      throw TimeoutException('no answer');
    }
    return _dto(
      answer ??
          TimeEntry(
            id: id!,
            description: description,
            categoryId: categoryId,
            start: start,
            end: end,
          ),
    );
  }

  @override
  Future<api.TimeEntry> updateTimeEntry(
    String id,
    api.UpdateTimeEntryRequest patch,
  ) async {
    _reach();
    updates.add(patch);
    if (refuseUpdates) throw api.ApiException(400, 'Refused');
    final existing = rows[id];
    if (existing == null) throw api.ApiException(404, 'Not found');
    if (patch.categoryId.isPresent) _checkCategory(patch.categoryId.value);
    final people = patch.personIds.orElse(null);
    final updated = TimeEntry(
      id: id,
      description: patch.description.orElse(null) ?? existing.description,
      categoryId: patch.categoryId.isPresent
          ? patch.categoryId.value
          : existing.categoryId,
      start: patch.startTime.orElse(null)?.toLocal() ?? existing.start,
      end: patch.endTime.isPresent
          ? patch.endTime.value?.toLocal()
          : existing.end,
      personIds: people == null ? existing.personIds : _known(people),
    );
    if (updated.end != null && !updated.end!.isAfter(updated.start)) {
      throw api.ApiException(400, 'End must be after start');
    }
    put(updated);
    await holdUpdate?.future;
    return _dto(updated);
  }

  @override
  Future<void> deleteTimeEntry(String id) async {
    _reach();
    if (!rows.containsKey(id)) throw api.ApiException(404, 'Not found');
    remove(id);
    deleted.add(id);
  }

  @override
  Future<api.Category> createCategory(String name, {String? id}) async {
    _reach();
    if (name.length > 60) throw api.ApiException(400, 'Name too long');
    for (final MapEntry(key: known, value: existing) in categories.entries) {
      if (existing == name) return _category(known);
    }
    putCategory(id!, name);
    return _category(id);
  }

  api.Category _category(String id) => api.Category(
    id: id,
    name: categories[id]!,
    color: '#6366f1',
    archived: false,
  );

  @override
  Future<api.SyncResponse> syncChanges({
    String? collections,
    int? limit,
    Map<String, String> cursors = const {},
  }) async {
    _reach();
    pulls++;
    final since = int.parse(cursors['timeEntries'] ?? '0');
    final categoriesSince = int.parse(cursors['categories'] ?? '0');
    final changed = [
      for (final MapEntry(key: id, value: at) in _changedAt.entries)
        if (at > since) id,
    ];
    final answer = api.SyncResponse(
      settings: api.SyncSettings(
        currency: 'EUR',
        dayStartHour: 3,
        weekStartsOn: 1,
      ),
      collections: api.SyncCollections(
        categories: api.Optional.present(
          api.CategoryDelta(
            rows: [
              for (final MapEntry(key: id, value: at)
                  in _categoryChangedAt.entries)
                if (at > categoriesSince) _category(id),
            ],
            cursor: api.Optional.present('$_clock'),
            hasMore: false,
          ),
        ),
        timeEntries: api.Optional.present(
          api.TimeEntryDelta(
            rows: [
              for (final id in changed)
                if (rows.containsKey(id)) _dto(rows[id]!),
            ],
            deleted: [
              for (final id in changed)
                if (!rows.containsKey(id)) id,
            ],
            cursor: api.Optional.present('$_clock'),
            hasMore: false,
          ),
        ),
      ),
    );
    await holdPull?.future;
    return answer;
  }
}

/// The controller, repository, database and queue as the app wires them, over
/// a [TimelineServer].
class TimelineStack {
  TimelineStack._(this.server, this.store, this.local, this.outbox);

  static Future<TimelineStack> open({
    TimelineServer? server,
    LuqaStore? store,
    List<TimeEntry> seed = const [],
    List<Override> overrides = const [],
  }) async {
    final api = server ?? TimelineServer();
    final database = store ?? openTestStore();
    seed.forEach(api.put);
    final stack = TimelineStack._(
      api,
      database,
      TimelineLocalStore(namespace: 'user-a', store: database),
      SqliteOutbox<TimelineMutation>(
        key: 'timeline',
        namespace: 'user-a',
        decode: TimelineMutation.fromJson,
        store: database,
      ),
    );
    stack.container = ProviderContainer(
      overrides: [
        luqaApiProvider.overrideWithValue(api),
        timelineLocalStoreProvider.overrideWithValue(stack.local),
        outboxProvider.overrideWithValue(stack.outbox),
        discardLogProvider.overrideWithValue(const NullDiscardLog()),
        currentTimeProvider.overrideWithValue(fixedNow),
        authControllerProvider.overrideWith(FixedAuthController.new),
        ...overrides,
      ],
    );
    addTearDown(stack.close);
    stack.container.listen(timelineControllerProvider, (_, next) {
      stack.states.add(next);
    });
    await stack.until(() => !stack.state.isLoading);
    // The first catch-up runs behind the first paint; wait for its rows.
    if (!api.offline && api.holdPull == null) {
      await stack.until(() => stack.state.entries.length >= seed.length);
    }
    return stack;
  }

  final TimelineServer server;
  final LuqaStore store;
  final TimelineLocalStore local;
  final Outbox<TimelineMutation> outbox;
  late final ProviderContainer container;

  /// Every state the screen would have painted, in order.
  final List<TimelineState> states = [];

  bool _closed = false;

  TimelineController get controller =>
      container.read(timelineControllerProvider.notifier);

  TimelineState get state => container.read(timelineControllerProvider);

  SyncEngine get engine => container.read(syncEngineProvider.notifier);

  TimeEntry? entry(String id) {
    for (final entry in state.entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  /// Everything sent, everything pulled, nothing left to repaint.
  Future<void> drained() async {
    await engine.sync();
    await until(() => engine.pending.isEmpty);
    await controller.refresh();
    await until(() => !state.isRefreshing);
  }

  Future<void> until(bool Function() done) async {
    for (var turn = 0; turn < 1500; turn++) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    throw StateError('Never happened');
  }

  void close() {
    if (_closed) return;
    _closed = true;
    container.dispose();
  }
}
