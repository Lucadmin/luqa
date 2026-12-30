import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/core/sync/sync_engine.dart';
import 'package:luqa/features/gym/data/gym_outbox.dart';
import 'package:luqa/features/gym/data/gym_local_store.dart';
import 'package:luqa/features/gym/data/gym_providers.dart';
import 'package:luqa/features/gym/data/gym_repository.dart';
import 'package:luqa_api/api.dart' as api;

/// Sends the workouts this device has already logged.
///
/// Not tied to a screen: a session finished in a basement has to reach the
/// server whenever signal returns, long after the workout screen was closed.
final gymSyncEngineProvider = NotifierProvider<GymSyncEngine, SyncState>(
  GymSyncEngine.new,
);

class GymSyncEngine extends Notifier<SyncState> with SyncQueue<GymMutation> {
  /// Read at the moment of sending rather than held, so an empty queue never
  /// causes a network stack to be built at all.
  GymRepository get _remote => ref.read(remoteGymRepositoryProvider);

  /// This device's own rows, so a workout that has landed stops being treated
  /// as newer than the server's copy of it.
  GymLocalStore? get _store => ref.read(gymLocalStoreProvider);

  @override
  SyncState build() {
    adoptOutbox(ref.watch(gymOutboxProvider), ref.watch(gymDiscardLogProvider));
    return const SyncState();
  }

  @override
  List<GymMutation> fold(List<GymMutation> queue, GymMutation mutation) =>
      foldGym(queue, mutation);

  /// Puts right what a refused write left behind.
  ///
  /// A workout is the exception: its sets stay as they were typed. Losing the
  /// session that was done to the one the server has is the worse mistake, and
  /// the next save of it is sent as usual.
  @override
  Future<void> onDiscarded(GymMutation mutation) async {
    switch (mutation) {
      case CreateSession() || SaveSession() || EndSession():
        break;
      case DeleteSession(:final sessionId):
        await _revert('gym_session', sessionId, 'gymSessions', mutation);
      case UpdateExercise(:final exerciseId) ||
          DeleteExercise(:final exerciseId):
        await _revert('gym_exercise', exerciseId, 'exercises', mutation);
      case CreateLocation(:final location):
        await _store?.forget('gym_location', location.id);
      case UpdateLocation(:final locationId):
        await _revert('gym_location', locationId, 'gymLocations', mutation);
    }
  }

  /// Hands a row back to the delta feed and has the feed start over, since the
  /// server's copy of it is already behind the cursor.
  Future<void> _revert(
    String table,
    String id,
    String collection,
    GymMutation refused,
  ) async {
    final waiting = pending.any(
      (other) => !identical(other, refused) && other.subjectId == id,
    );
    if (!waiting) await _store?.release(table, id);
    await _store?.clearCursor(collection);
  }

  /// Lets the server's copy of a row win again, once nothing newer is waiting.
  ///
  /// A create with the sets still queued behind it has not caught the server
  /// up, and neither has a save that was typed over while it was in flight.
  /// Calling the row settled there lets a delta replace it with the older
  /// copy — an empty workout, in the first case.
  Future<void> _settle(String table, String id, GymMutation sent) async {
    final waiting = pending.any(
      (other) => !identical(other, sent) && other.subjectId == id,
    );
    if (!waiting) await _store?.settle(table, id);
  }

  /// The gym an id stands for now. The queue is rewritten when the server
  /// answers with an id of its own, but a write being recorded at that moment
  /// slips past, and a gym the server does not know costs the whole workout.
  Future<String?> _gym(String? id) async =>
      await _store?.resolve('gym_location', id) ?? id;

  /// Already gone is what was asked for.
  static Future<void> _unlessGone(Future<void> Function() delete) async {
    try {
      await delete();
    } on api.ApiException catch (error) {
      if (error.code != 404 || error.innerException != null) rethrow;
    }
  }

  @override
  Future<void> send(GymMutation mutation) async {
    switch (mutation) {
      case CreateSession(:final session):
        await _remote.createSession(
          id: session.id,
          dateKey: session.dateKey,
          locationId: await _gym(session.locationId),
        );
        await _settle('gym_session', session.id, mutation);
      case SaveSession(:final sessionId, :final write):
        await _remote.saveSession(
          sessionId,
          GymSessionWrite(
            dateKey: write.dateKey,
            locationId: await _gym(write.locationId),
            notes: write.notes,
            exercises: write.exercises,
          ),
        );
        await _settle('gym_session', sessionId, mutation);
      case EndSession(:final sessionId, :final endedAt):
        await _remote.endSession(sessionId, endedAt);
        await _settle('gym_session', sessionId, mutation);
      case DeleteSession(:final sessionId):
        await _unlessGone(() => _remote.deleteSession(sessionId));
        await _settle('gym_session', sessionId, mutation);
      case UpdateExercise(:final exerciseId):
        final update = await _remote.updateExercise(
          id: exerciseId,
          name: mutation.name,
          notes: mutation.notes,
          archived: mutation.archived,
        );
        final mergedInto = update.mergedInto;
        if (mergedInto == null) {
          await _settle('gym_exercise', exerciseId, mutation);
          break;
        }
        // The new name already belonged to another exercise, so the server
        // folded the two rather than refusing. This device is still holding
        // the retired id: record where it went, then drop the row the next
        // delta will confirm is gone.
        await _store?.recordMerge(exerciseId, mergedInto);
        await _store?.remove('gym_exercise', exerciseId);
        await _store?.settle('gym_exercise', exerciseId);
      case DeleteExercise(:final exerciseId):
        // Archived rather than deleted when workouts still reference it; the
        // row comes back on the next pull and stays out of the library either
        // way, so both outcomes leave the phone showing the same thing.
        await _unlessGone(() => _remote.deleteExercise(exerciseId));
        await _settle('gym_exercise', exerciseId, mutation);
      case CreateLocation(:final location):
        final saved = await _remote.createLocation(
          id: location.id,
          name: location.name,
          code: location.code,
          colorValue: location.colorValue,
        );
        // A gym with this code may already exist server-side under another id.
        // Everything still queued behind this points at the one we made up,
        // and so does every workout already logged there.
        if (saved.id != location.id) {
          // Recorded first: a write being made right now resolves through it,
          // one already queued is caught by the rewrite below.
          await _store?.remapId('gym_location', location.id, saved.id);
          await rewriteQueue(
            (queue) => remapLocationId(queue, location.id, saved.id),
          );
        }
        // Edits fold into a create that is still queued, but this one was
        // already on its way — and the server answers a repeated create with
        // the row it has, ignoring whatever else the request says.
        await rewriteQueue(
          (queue) => [
            for (final waiting in queue)
              if (waiting case CreateLocation(
                location: final edited,
              ) when !identical(waiting, mutation) && edited.id == location.id)
                UpdateLocation(
                  locationId: saved.id,
                  name: edited.name,
                  code: edited.code,
                  colorValue: edited.colorValue,
                  archived: edited.archived,
                  queuedAt: waiting.queuedAt,
                )
              else
                waiting,
          ],
        );
        // For the same reason, our own row can come back without an edit made
        // before a lost answer was retried. A create also has no way to say
        // the gym is archived.
        if (saved.id == location.id &&
            (saved.name != location.name ||
                saved.code != location.code ||
                saved.colorValue != location.colorValue ||
                saved.archived != location.archived)) {
          await _remote.updateLocation(
            id: saved.id,
            name: location.name,
            code: location.code,
            colorValue: location.colorValue,
            archived: location.archived,
          );
        }
        await _settle('gym_location', saved.id, mutation);
      case UpdateLocation():
        final locationId =
            await _gym(mutation.locationId) ?? mutation.locationId;
        await _remote.updateLocation(
          id: locationId,
          name: mutation.name,
          code: mutation.code,
          colorValue: mutation.colorValue,
          archived: mutation.archived,
        );
        await _settle('gym_location', locationId, mutation);
    }
  }
}
