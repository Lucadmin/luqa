import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/core/sync/sync_engine.dart';
import 'package:luqa/features/today/data/outbox.dart';
import 'package:luqa/features/today/data/remote_today_repository.dart';
import 'package:luqa/features/today/data/timeline_local_store.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:luqa/features/today/data/today_repository.dart';
import 'package:luqa/features/today/domain/time_entry.dart';
import 'package:luqa_api/api.dart' as api;

/// Sends what the device has already done to the timeline.
///
/// It is deliberately not tied to a screen: a block logged on the way into a
/// tunnel has to reach the server even if the timeline was closed long ago, so
/// this provider is never auto-disposed.
final syncEngineProvider = NotifierProvider<SyncEngine, SyncState>(
  SyncEngine.new,
);

class SyncEngine extends Notifier<SyncState> with SyncQueue<TimelineMutation> {
  /// Read at the moment of sending rather than held: an engine whose queue is
  /// empty should never cause a network stack to be built at all.
  RemoteTodayRepository get _remote => ref.read(remoteTodayRepositoryProvider);

  /// This device's own rows, so a block that has landed stops being treated as
  /// newer than the server's copy of it.
  TimelineLocalStore? get _store => ref.read(timelineLocalStoreProvider);

  @override
  SyncState build() {
    adoptOutbox(ref.watch(outboxProvider), ref.watch(discardLogProvider));
    return const SyncState();
  }

  @override
  List<TimelineMutation> fold(
    List<TimelineMutation> queue,
    TimelineMutation mutation,
  ) => foldInto(queue, mutation);

  @override
  Future<void> send(TimelineMutation mutation) async {
    // Held for the whole request. Signing in as somebody else while it is out
    // swaps the store, and the answer still belongs to whoever asked.
    final store = _store;
    try {
      await _deliver(mutation, store);
    } on Object catch (error) {
      if (ref.mounted &&
          SyncQueue.isPermanent(error) &&
          await _abandon(mutation, error as api.ApiException, store)) {
        return;
      }
      rethrow;
    }
  }

  Future<void> _deliver(
    TimelineMutation mutation,
    TimelineLocalStore? store,
  ) async {
    switch (mutation) {
      case CreateEntry(:final entry):
        final personIds = await _people(entry.personIds, store);
        // Resolved here as well as when it was written: a rename can fall
        // between a write looking an id up and that write joining the queue.
        final categoryId = await _categoryId(entry.categoryId, store);
        await _landed(
          mutation,
          store,
          await _remote.addEntry(
            NewTimeEntry(
              id: entry.id,
              description: entry.description,
              categoryId: categoryId,
              start: entry.start,
              end: entry.end,
              personIds: personIds ?? const [],
            ),
          ),
        );
      case UpdateEntry(:final entryId, :final patch):
        await _landed(
          mutation,
          store,
          await _remote.updateEntryById(
            entryId,
            EntryPatch(
              description: patch.description,
              categoryId: await _categoryId(patch.categoryId, store),
              clearCategory: patch.clearCategory,
              start: patch.start,
              end: patch.end,
              personIds: await _people(patch.personIds, store),
            ),
          ),
        );
      case DeleteEntry(:final entryId):
        await _remote.deleteEntry(entryId);
        await store?.forget('timeline_entry', entryId);
      case CreateCategory(:final category):
        final saved = await _remote.addCategoryWithId(category);
        // The server may have matched an existing category by name. Everything
        // still queued behind this points at the id we made up — and so does
        // every block already filed under it on this device.
        if (saved.id != category.id) {
          // Recorded before the queue is rewritten, not after. A write being
          // made right now resolves the id through this; one already queued is
          // caught by the rewrite. Either order of those two is then safe —
          // the reverse leaves a gap between them that loses both.
          await store?.remapCategory(category.id, saved.id);
          await rewriteQueue(
            (queue) => remapCategoryId(queue, category.id, saved.id),
          );
        }
        await store?.settle('timeline_category', saved.id);
    }
  }

  /// Hands the row back to the delta feed, unless something else done to it is
  /// still queued. Until that has gone too, this device's copy is the newer.
  Future<void> _landed(
    TimelineMutation mutation,
    TimelineLocalStore? store,
    TimeEntry saved,
  ) async {
    if (_hasMoreFor(mutation)) return;
    await store?.land(saved);
  }

  bool _hasMoreFor(TimelineMutation mutation) => pending.any(
    (queued) =>
        !identical(queued, mutation) && queued.subjectId == mutation.subjectId,
  );

  Future<String?> _categoryId(String? id, TimelineLocalStore? store) async =>
      await store?.resolveCategoryId(id) ?? id;

  /// Who to name in a write, by the ids the server knows them under. The queue
  /// has already waited for anybody still being added on this device.
  Future<List<String>?> _people(
    List<String>? ids,
    TimelineLocalStore? store,
  ) async => ids == null ? null : await store?.resolvePersonIds(ids) ?? ids;

  /// The server said no and always will. The row must not go on claiming
  /// otherwise: left pending, it would keep the refused version on screen and
  /// turn away every later copy the server sends.
  ///
  /// True when nothing was lost by it, so there is nothing to tell anybody.
  Future<bool> _abandon(
    TimelineMutation mutation,
    api.ApiException error,
    TimelineLocalStore? store,
  ) async {
    switch (mutation) {
      case CreateEntry(:final entry):
        await store?.forget('timeline_entry', entry.id);
      case UpdateEntry(:final entryId):
        if (error.code == 404) {
          await store?.forget('timeline_entry', entryId);
        } else if (!_hasMoreFor(mutation)) {
          await store?.settle('timeline_entry', entryId);
          await store?.rewind('timeEntries');
        }
      case DeleteEntry(:final entryId):
        await store?.forget('timeline_entry', entryId);
        // Somebody else got there first, which is what was asked for.
        if (error.code == 404) return true;
        await store?.rewind('timeEntries');
      case CreateCategory(:final category):
        await store?.dropCategory(category.id);
        await rewriteQueue((queue) => dropCategoryId(queue, category.id));
    }
    return false;
  }
}
