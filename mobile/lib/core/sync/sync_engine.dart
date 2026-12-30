import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/core/network/luqa_api_client.dart';
import 'package:luqa/core/network/network_failure.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa_api/api.dart' as api;

class SyncState {
  const SyncState({
    this.pending = 0,
    this.isSyncing = false,
    this.error,
    this.rounds = 0,
    this.discarded = const [],
  });

  /// Writes made on this device that the server has not acknowledged.
  final int pending;

  final bool isSyncing;

  /// Set only when the queue is stuck for a reason worth naming. A single
  /// failed attempt that will be retried says nothing.
  final String? error;

  /// Bumped whenever a drain reaches the server. Screens watch it to pull the
  /// canonical rows back down once their local copies have landed.
  final int rounds;

  /// Writes this device gave up on, newest first.
  ///
  /// Deliberately not folded into [error]: that describes a queue that is
  /// stuck right now and clears itself the moment it unsticks, which is
  /// exactly the wrong lifetime for "something you entered is gone". These
  /// stay until the user acknowledges them.
  final List<DiscardedWrite> discarded;

  bool get hasPendingWork => pending > 0;

  bool get hasDiscardedWork => discarded.isNotEmpty;

  SyncState copyWith({
    int? pending,
    bool? isSyncing,
    String? error,
    bool clearError = false,
    int? rounds,
    List<DiscardedWrite>? discarded,
  }) => SyncState(
    pending: pending ?? this.pending,
    isSyncing: isSyncing ?? this.isSyncing,
    error: clearError ? null : error ?? this.error,
    rounds: rounds ?? this.rounds,
    discarded: discarded ?? this.discarded,
  );
}

/// Every queue alive in this app, so one can tell that a row it points at is
/// still waiting in another.
final _syncPeersProvider = Provider<Set<SyncQueue<PendingMutation>>>(
  (ref) => Set.identity(),
);

/// The half of a sync engine that is the same whatever is being synced:
/// holding a durable queue, draining it head-first, and knowing the difference
/// between a network that is down and a server that said no.
///
/// A feature mixes this into its own [Notifier] and supplies the three things
/// that are actually domain knowledge — how to fold a new mutation into the
/// queue, how to send one, and which outbox to keep it in.
mixin SyncQueue<T extends PendingMutation> on Notifier<SyncState>
    implements MutationQueue<T> {
  /// Retry schedule for a queue the network is refusing. It settles at a few
  /// minutes: nothing is lost by waiting, and a phone with no signal must not
  /// spend its battery finding that out.
  static const backoff = [
    Duration(seconds: 2),
    Duration(seconds: 8),
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  /// How often the server may fail on one write before the unrelated writes
  /// behind it are let past. Low enough that a single bad row does not strand
  /// a day of logging, high enough that an ordinary outage never gets here.
  static const _patience = 3;

  Outbox<T>? _outbox;
  DiscardLog? _discardLog;
  List<T> _queue = const [];
  List<DiscardedWrite> _discarded = const [];
  Future<void>? _ready;
  Future<void>? _draining;
  Timer? _retry;
  int _failures = 0;

  /// Which account's queue this is. Bumped on every rebuild, because `ref`
  /// alone cannot tell: it is mounted again the moment the next user's queue is
  /// adopted, while the last one's request is still on the wire.
  int _generation = 0;

  /// The durable queue could not be read. Writing over it now would destroy
  /// whatever it holds.
  bool _unread = false;

  /// The mutation currently on its way to the server.
  T? _inFlight;

  /// Mutations the server may already have applied: sent, with the answer lost.
  final Set<T> _mayHaveLanded = Set.identity();

  /// Mutations whose caller is still writing the row they describe.
  final Set<T> _held = Set.identity();

  /// How many times the server has failed on each mutation.
  final Map<T, int> _faults = Map.identity();

  /// Set when something here waits on a row another queue has yet to create.
  bool _waitsOnPeer = false;

  final Expando<Set<String>> _idsIn = Expando();

  /// Called from the subclass's `build`. Rebuilding — which is what signing in
  /// or out does — starts again against the new user's queue.
  void adoptOutbox(Outbox<T> outbox, DiscardLog discardLog) {
    _generation++;
    _retry?.cancel();
    _outbox = outbox;
    _discardLog = discardLog;
    _discarded = const [];
    _failures = 0;
    _draining = null;
    _inFlight = null;
    _unread = false;
    _waitsOnPeer = false;
    _setQueue(const []);
    _ready = _restore();
    final peers = ref.read(_syncPeersProvider)..add(this);
    ref.onDispose(() {
      _retry?.cancel();
      peers.remove(this);
    });
  }

  /// Puts [mutation] into [queue], folding it into whatever is already there
  /// for the same row.
  List<T> fold(List<T> queue, T mutation);

  /// Performs one mutation against the server. Throwing means it did not land.
  Future<void> send(T mutation);

  /// Called once [mutation] has been given up on.
  ///
  /// The row it wrote is still on this device, still marked as newer than the
  /// server's copy, and nothing will ever confirm it. A feature overrides this
  /// to put that row right.
  Future<void> onDiscarded(T mutation) async {}

  @override
  Future<void> get ready => _ready ??= _restore();

  @override
  List<T> get pending => _queue;

  /// Lets [send] rewrite what is still queued — needed when the server answers
  /// a create with an id other than the one this device made up.
  ///
  /// The mutation being sent is left out of it: it has already been said, and
  /// the drain recognises it by identity when the time comes to drop it.
  Future<void> rewriteQueue(List<T> Function(List<T> queue) rewrite) async {
    final waiting = [
      for (final pending in _queue)
        if (!identical(pending, _inFlight)) pending,
    ];
    final rewritten = rewrite(waiting);
    if (rewritten.length == waiting.length) {
      for (final (index, before) in waiting.indexed) {
        if (_held.contains(before)) _held.add(rewritten[index]);
        if (_mayHaveLanded.contains(before)) {
          _mayHaveLanded.add(rewritten[index]);
        }
      }
    }
    _setQueue([?_inFlight, ...rewritten]);
    await _persist();
  }

  @override
  Future<void> enqueue(T mutation, {bool sendNow = true}) async {
    final generation = _generation;
    await ready;
    if (!_isCurrent(generation)) return;
    final before = Set<T>.identity()..addAll(_queue);
    _setQueue(_foldIn(_queue, mutation));
    if (!sendNow) {
      // A drain may already be running, and would otherwise pick this up while
      // the caller is still writing the row it is about.
      _held.addAll(_queue.where((pending) => !before.contains(pending)));
    }
    // The count is the user-visible fact, so it moves before the write to disk
    // rather than after it.
    state = state.copyWith(pending: _queue.length, clearError: true);
    await _persist();
    if (!_isCurrent(generation)) return;
    _failures = 0;
    _wakePeers();
    if (!sendNow) return;
    // A fresh write deserves an immediate attempt, whatever the backoff was
    // waiting for.
    _retry?.cancel();
    unawaited(_run());
  }

  /// Folds [mutation] in without touching anything the server may already have.
  ///
  /// A create that is on the wire can no longer absorb an edit, and cannot be
  /// cancelled out by a delete: the server is about to have that row, and a
  /// repeated create is answered with the row as it is, not as it was asked
  /// for. Both have to follow it as writes of their own.
  List<T> _foldIn(List<T> queue, T mutation) {
    final folded = fold(queue, mutation);
    final sent = [
      for (final pending in queue)
        if (identical(pending, _inFlight) || _mayHaveLanded.contains(pending))
          pending,
    ];
    if (sent.every((item) => folded.any((kept) => identical(kept, item)))) {
      return folded;
    }
    final unsent = [
      for (final pending in queue)
        if (!sent.any((item) => identical(item, pending))) pending,
    ];
    return [...sent, ...fold(unsent, mutation)];
  }

  /// Folds together what was only kept apart because the write ahead of it was
  /// on the wire, now that it is known never to have arrived: a block drawn and
  /// undone while that request was failing is nothing the server needs to hear.
  Future<void> _refold() async {
    var refolded = <T>[];
    for (final pending in _queue) {
      refolded = _mayHaveLanded.contains(pending)
          ? [...refolded, pending]
          : _foldIn(refolded, pending);
    }
    final before = Set<T>.identity()..addAll(_queue);
    if (refolded.length == before.length && refolded.every(before.contains)) {
      return;
    }
    // Whatever absorbed a write its caller is still busy with waits for it too.
    final holding = _held.isNotEmpty;
    _setQueue(refolded);
    if (holding) {
      _held.addAll(refolded.where((pending) => !before.contains(pending)));
    }
    state = state.copyWith(pending: _queue.length);
    _wakePeers();
    try {
      await _persist();
    } on Object {
      // The longer queue on disk ends in the same place when replayed.
    }
  }

  /// Drains the queue, oldest first. Safe to call at any time: two callers
  /// never drain at once.
  ///
  /// A drain already in flight is awaited rather than duplicated — but if it
  /// finishes with work still queued, one more attempt is made. Otherwise a
  /// retry that arrives while a doomed request is still timing out would be
  /// answered by that request's failure and never actually retry anything.
  @override
  Future<void> sync() {
    _held.clear();
    return _run();
  }

  Future<void> _run() async {
    final running = _draining;
    if (running != null) {
      await running;
      if (!ref.mounted || _queue.isEmpty) return;
      // Only start a follow-up when nothing else already has: with several
      // callers waiting on one drain, exactly one of them takes the next turn
      // and the others wait for it. Returning early would tell a caller that
      // syncing is over while its write is still on the wire.
      if (_draining case final followUp?) return followUp;
    }
    final future = _drain();
    _draining = future;
    await future.whenComplete(() {
      if (identical(_draining, future)) _draining = null;
    });
  }

  bool _isCurrent(int generation) => ref.mounted && generation == _generation;

  Future<void> _restore() async {
    final generation = _generation;
    final outbox = _outbox;
    if (outbox == null) return;
    var unread = false;
    List<T> stored;
    List<DiscardedWrite> abandoned;
    try {
      stored = await outbox.read();
    } on Object {
      // An unreadable queue is bad, but refusing to start is worse: the app
      // still works, and the read is tried again before anything is written.
      stored = const [];
      unread = true;
    }
    try {
      abandoned = await _discardLog?.read() ?? const [];
    } on Object {
      abandoned = const [];
    }
    if (!_isCurrent(generation)) return;
    _unread = unread;
    _setQueue(stored);
    // The app may have been killed between sending this and hearing back.
    if (stored.isNotEmpty) _mayHaveLanded.add(stored.first);
    _discarded = abandoned;
    // A write abandoned on the drain that followed the last resume has to
    // still be reportable on the next launch — the phone can go back in a
    // pocket the moment the queue empties.
    if (stored.isEmpty && abandoned.isEmpty) return;
    state = state.copyWith(pending: _queue.length, discarded: _discarded);
    if (stored.isEmpty) return;
    unawaited(_run());
  }

  Future<void> _drain() async {
    final generation = _generation;
    await ready;
    // Signing out replaces the queue while a request may still be in flight.
    // Everything below therefore checks before touching it; the old queue on
    // disk is already correct either way.
    if (!_isCurrent(generation) || _queue.isEmpty) return;
    await Future.wait([
      for (final peer in ref.read(_syncPeersProvider))
        if (!identical(peer, this)) peer.ready,
    ]);
    if (!_isCurrent(generation)) return;

    final setAside = Set<T>.identity();
    var next = _nextSendable(setAside);
    if (next == null) return;
    state = state.copyWith(isSyncing: true);
    var reachedServer = false;
    Object? stuckOn;

    try {
      // Head-first: a save must never overtake the create it refers to.
      while (next != null) {
        final head = next;
        _inFlight = head;
        try {
          await send(head);
          if (!_isCurrent(generation)) return;
          reachedServer = true;
          _failures = 0;
          await _drop(head);
        } on Object catch (error) {
          if (!_isCurrent(generation)) return;
          _inFlight = null;
          if (isPermanent(error)) {
            // Repeating this will fail the same way for ever. Dropping it lets
            // the writes behind it through; anything that depended on it fails
            // next and is dropped in turn, which is how the queue heals.
            //
            // The user's change is gone, though, so it is recorded rather than
            // merely logged. Putting it in `error` here would be worse than
            // saying nothing: the drain clears that field as soon as the queue
            // empties, which is moments later.
            reachedServer = true;
            await _discard(head, error);
          } else {
            if (_leavesDoubt(error)) _mayHaveLanded.add(head);
            if (_isFault(error)) {
              _faults[head] = (_faults[head] ?? 0) + 1;
            }
            if ((_faults[head] ?? 0) < _patience) {
              _scheduleRetry(error);
              // A dead session is left out: it can be noticed only after the
              // server has already taken the write.
              if (error is! SessionExpiredException &&
                  !_mayHaveLanded.contains(head)) {
                await _refold();
              }
              return;
            }
            // The server keeps failing on this one write in particular. It
            // stays queued, but only what refers to it has to wait with it.
            setAside.add(head);
            stuckOn = error;
          }
        }
        if (!_isCurrent(generation)) return;
        next = _nextSendable(setAside);
      }
      if (stuckOn != null) _scheduleRetry(stuckOn);
      state = stuckOn == null
          ? state.copyWith(clearError: true)
          : state.copyWith(
              error: describeNetworkFailure(
                stuckOn,
                whileDoing: 'saving your changes',
              ),
            );
    } finally {
      if (_isCurrent(generation)) {
        _inFlight = null;
        state = state.copyWith(
          isSyncing: false,
          pending: _queue.length,
          rounds: reachedServer ? state.rounds + 1 : state.rounds,
        );
      }
    }
  }

  /// The oldest mutation that may be sent now, skipping any that has to wait
  /// and everything that refers to one that does.
  T? _nextSendable(Set<T> setAside) {
    _waitsOnPeer = false;
    final waiting = <T>[];
    for (final pending in _queue) {
      final onPeer = _pointsIntoPeer(pending);
      _waitsOnPeer |= onPeer;
      if (onPeer ||
          _held.contains(pending) ||
          setAside.contains(pending) ||
          waiting.any((earlier) => _areRelated(earlier, pending))) {
        waiting.add(pending);
        continue;
      }
      return pending;
    }
    return null;
  }

  bool _areRelated(T earlier, T later) =>
      earlier.subjectId == later.subjectId ||
      _idsOf(later).contains(earlier.subjectId) ||
      _idsOf(earlier).contains(later.subjectId);

  /// True when [mutation] names a row another queue has not sent yet.
  ///
  /// Somebody added offline and tagged on a dinner lives in two queues. The
  /// server drops a tag it does not recognise without a word, so sending the
  /// dinner first loses it.
  bool _pointsIntoPeer(T mutation) {
    for (final peer in ref.read(_syncPeersProvider)) {
      if (identical(peer, this)) continue;
      for (final other in peer.pending) {
        if (_idsOf(mutation).contains(other.subjectId)) return true;
      }
    }
    return false;
  }

  /// Every id [mutation] mentions, its own included. Ids are long and unique,
  /// which is what makes looking for them as plain values safe.
  Set<String> _idsOf(T mutation) => _idsIn[mutation] ??= {
    for (final value in _strings(jsonDecode(jsonEncode(mutation.toJson()))))
      if (value.length >= 20) value,
  };

  static Iterable<String> _strings(Object? json) sync* {
    switch (json) {
      case final String value:
        yield value;
      case final List<Object?> items:
        for (final item in items) {
          yield* _strings(item);
        }
      case final Map<String, Object?> fields:
        for (final value in fields.values) {
          yield* _strings(value);
        }
    }
  }

  /// Something left this queue, which may be what another was waiting for.
  void _wakePeers() {
    for (final peer in ref.read(_syncPeersProvider).toList()) {
      if (!identical(peer, this) && peer._waitsOnPeer) unawaited(peer._run());
    }
  }

  /// Gives up on [mutation] and keeps it where the user can be told about it.
  Future<void> _discard(T mutation, Object error) async {
    final generation = _generation;
    final log = _discardLog;
    final entry = DiscardedWrite(
      description: mutation.describe(),
      reason: describeNetworkFailure(error, whileDoing: 'saving it'),
      discardedAt: DateTime.now(),
    );
    _discarded = [entry, ..._discarded];
    state = state.copyWith(discarded: _discarded);
    try {
      // Before it leaves the queue: a crash between the two then costs a
      // repeated refusal rather than a loss nobody is told about.
      await log?.write(_discarded);
    } on Object {
      // Still reported for as long as the app is open.
    }
    if (!_isCurrent(generation)) return;
    try {
      await onDiscarded(mutation);
    } on Object {
      // Tidying up after one lost write must not stop the ones behind it.
    }
    await _drop(mutation);
  }

  /// The user has seen the notice. Forgetting it is the only thing left to do
  /// — the write itself is long gone.
  Future<void> acknowledgeDiscarded() async {
    _discarded = const [];
    if (ref.mounted) state = state.copyWith(discarded: _discarded);
    await _discardLog?.write(const []);
  }

  Future<void> _drop(T mutation) async {
    if (!ref.mounted) return;
    if (!_queue.any((pending) => identical(pending, mutation))) return;
    _setQueue([
      for (final pending in _queue)
        if (!identical(pending, mutation)) pending,
    ]);
    if (identical(_inFlight, mutation)) _inFlight = null;
    state = state.copyWith(pending: _queue.length);
    _wakePeers();
    try {
      await _persist();
    } on Object {
      // It has landed, and sending it again after a restart is harmless. The
      // next change to the queue writes the whole of it anyway.
    }
  }

  void _setQueue(List<T> queue) {
    _queue = queue;
    bool gone(T mutation) => !queue.any((kept) => identical(kept, mutation));
    _held.removeWhere(gone);
    _mayHaveLanded.removeWhere(gone);
    _faults.removeWhere((mutation, _) => gone(mutation));
  }

  Future<void> _persist() async {
    final outbox = _outbox;
    if (outbox == null) return;
    if (_unread) {
      final generation = _generation;
      final stored = await outbox.read();
      if (!_isCurrent(generation)) return;
      if (_unread) {
        _unread = false;
        _setQueue([...stored, ..._queue]);
        state = state.copyWith(pending: _queue.length);
      }
    }
    await outbox.write(_queue);
  }

  void _scheduleRetry(Object error) {
    // A dead session is not something a timer fixes; the next sign-in kicks
    // the queue instead.
    if (error is SessionExpiredException) return;
    final delay = backoff[_failures.clamp(0, backoff.length - 1)];
    _failures++;
    _retry?.cancel();
    _retry = Timer(delay, () {
      if (ref.mounted) unawaited(_run());
    });
  }

  /// Refusals that say nothing about the write itself: a token that needs
  /// replacing, a deployment or firewall in the way, a request too early or
  /// too many. The API answers none of these about a mutation's contents.
  static const _notAboutTheWrite = {401, 402, 403, 407, 408, 421, 425, 429};

  /// True when repeating the request cannot change the answer: the server
  /// understood it and said no. Transport failures, timeouts and server faults
  /// are all worth another try.
  static bool isPermanent(Object error) {
    if (error is! api.ApiException) return false;
    // The generated client reports transport failures as a synthetic 400 with
    // the real cause attached, which is the opposite of a considered refusal.
    if (error.innerException != null) return false;
    if (_notAboutTheWrite.contains(error.code)) return false;
    // A missing route or deployment is answered by the platform, not by the
    // API. That is a server older than this build, and it will catch up.
    if (_isPlatformPage(error.message)) return false;
    return error.code >= 400 && error.code < 500;
  }

  static final _platformCode = RegExp(r'^[A-Z]+(?:_[A-Z]+)+$', multiLine: true);

  static bool _isPlatformPage(String? body) {
    if (body == null) return false;
    final text = body.trimLeft();
    if (text.startsWith('{')) return false;
    return text.startsWith('<') || _platformCode.hasMatch(text);
  }

  /// True when something answered and it was not a refusal: this write, rather
  /// than the connection, is what is going wrong.
  static bool _isFault(Object error) {
    if (error is SessionExpiredException || error is TimeoutException) {
      return false;
    }
    if (error is! api.ApiException) return true;
    if (error.code >= 500) return true;
    return error.innerException == null &&
        !_notAboutTheWrite.contains(error.code);
  }

  /// True when the server may have applied the write although it failed here.
  static bool _leavesDoubt(Object error) {
    if (error is SessionExpiredException) return false;
    if (error is! api.ApiException) return true;
    if (error.code >= 500) return true;
    return switch (error.innerException) {
      // Answered, and not with a fault: nothing was done.
      null => false,
      final SocketException cause => !_neverConnected(cause),
      // Closed or given up on before the answer arrived, which is after the
      // request may have left. Assuming it did costs one request too many;
      // assuming it did not loses whatever is folded into it.
      _ => true,
    };
  }

  /// Refused, unreachable and unresolvable, as Linux and Darwin number them.
  static const _connectErrors = {7, 8, 50, 51, 61, 64, 65, 101, 111, 112, 113};

  static bool _neverConnected(SocketException error) =>
      error.message.contains('Failed host lookup') ||
      _connectErrors.contains(error.osError?.errorCode);
}
