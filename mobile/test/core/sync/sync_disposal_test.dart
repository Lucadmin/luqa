import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/core/sync/sync_engine.dart';
import 'package:luqa_api/api.dart' as api;

/// A drain outliving its container: signing out throws the whole scope away
/// while a request may still be on the wire.
void main() {
  for (final (name, failure) in <(String, Object?)>[
    ('lands', null),
    ('is refused', api.ApiException(400, '{"error":{}}')),
    ('cannot be delivered', TimeoutException('no answer')),
  ]) {
    test('disposed while a write that $name is on the wire', () async {
      final gate = _Gate(failure: failure);
      final outbox = _Outbox();
      final container = _container(gate, outbox);
      final engine = container.read(_engineProvider.notifier);

      await engine.enqueue(const _Write('a'));
      final drain = engine.sync();
      await gate.reached.future;
      container.dispose();
      gate.release.complete();

      await drain;
      await pumpEventQueue();
      expect(gate.sends, 1);
    });
  }

  /// What a feature does when it settles its row through `ref` once the server
  /// has answered. The row then waits for the next launch to be settled, but
  /// the error must not surface from a drain nobody is waiting on any more.
  test('a send that reaches for ref after the disposal is contained', () async {
    final gate = _Gate();
    final container = _container(gate, _Outbox());
    final engine = container.read(_engineProvider.notifier);

    await engine.enqueue(const _Write('a'));
    final drain = engine.sync();
    await gate.reached.future;
    container.dispose();
    gate.release.complete();

    await drain;
    await pumpEventQueue();
    expect(gate.settled, isEmpty);
  });

  test('disposed while an abandoned write is being recorded', () async {
    final gate = _Gate(failure: api.ApiException(400, '{"error":{}}'))
      ..release.complete();
    final log = _SlowLog();
    final container = _container(gate, _Outbox(), log: log);
    final engine = container.read(_engineProvider.notifier);

    await engine.enqueue(const _Write('a'), sendNow: false);
    final drain = engine.sync();
    await log.reached.future;
    container.dispose();
    log.release.complete();

    await drain;
  });

  test('disposed while a new write is going to disk', () async {
    final outbox = _Outbox()..hold = Completer<void>();
    final container = _container(_Gate(), outbox);
    final engine = container.read(_engineProvider.notifier);
    await engine.ready;

    final enqueued = engine.enqueue(const _Write('a'));
    await pumpEventQueue();
    container.dispose();
    outbox.hold!.complete();

    await enqueued;
    await engine.sync();
  });
}

ProviderContainer _container(_Gate gate, _Outbox outbox, {DiscardLog? log}) =>
    ProviderContainer(
      overrides: [
        _gateProvider.overrideWithValue(gate),
        _outboxProvider.overrideWithValue(outbox),
        _logProvider.overrideWithValue(log ?? const NullDiscardLog()),
      ],
    );

class _Gate {
  _Gate({this.failure});

  final Object? failure;
  final reached = Completer<void>();
  final release = Completer<void>();
  final settled = <String>[];
  int sends = 0;
}

class _Write implements PendingMutation {
  const _Write(this.subjectId);

  @override
  final String subjectId;

  @override
  DateTime get queuedAt => DateTime.utc(2026, 8, 31);

  @override
  String describe() => subjectId;

  @override
  Map<String, Object?> toJson() => {'id': subjectId};
}

class _Outbox implements Outbox<_Write> {
  Completer<void>? hold;

  @override
  Future<List<_Write>> read() async => const [];

  @override
  Future<void> write(List<_Write> queue) async => hold?.future;
}

class _SlowLog implements DiscardLog {
  final reached = Completer<void>();
  final release = Completer<void>();

  @override
  Future<List<DiscardedWrite>> read() async => const [];

  @override
  Future<void> write(List<DiscardedWrite> writes) {
    reached.complete();
    return release.future;
  }
}

final _gateProvider = Provider<_Gate>((ref) => _Gate());
final _outboxProvider = Provider<Outbox<_Write>>((ref) => _Outbox());
final _logProvider = Provider<DiscardLog>((ref) => const NullDiscardLog());
final _storeProvider = Provider<List<String>>(
  (ref) => ref.watch(_gateProvider).settled,
);
final _engineProvider = NotifierProvider<_Engine, SyncState>(_Engine.new);

class _Engine extends Notifier<SyncState> with SyncQueue<_Write> {
  List<String> get _store => ref.read(_storeProvider);

  @override
  SyncState build() {
    adoptOutbox(ref.watch(_outboxProvider), ref.watch(_logProvider));
    return const SyncState();
  }

  @override
  List<_Write> fold(List<_Write> queue, _Write mutation) => [
    ...queue,
    mutation,
  ];

  @override
  Future<void> send(_Write mutation) async {
    final gate = ref.read(_gateProvider);
    gate.sends++;
    if (!gate.reached.isCompleted) gate.reached.complete();
    await gate.release.future;
    if (gate.failure case final error?) throw error;
    _store.add(mutation.subjectId);
  }
}
