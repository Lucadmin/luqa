import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/core/sync/sync_engine.dart';
import 'package:luqa_api/api.dart' as api;

/// The queue on its own, with a feature small enough to see through.
///
/// [_Write] folds the way every real feature does: an edit disappears into a
/// create that has not been sent, and a delete cancels one out.
void main() {
  test('an edit made while its create is on the wire is still sent', () async {
    final harness = _Harness();
    final answer = harness.server.holdNext();
    await harness.queue.enqueue(_Write.create(_a, text: 'Reading'));
    await answer.reached;

    await harness.queue.enqueue(_Write.edit(_a, text: 'Writing'));
    answer.release();
    await harness.queue.sync();

    expect(harness.server.rows[_a], 'Writing');
    expect(harness.queue.pending, isEmpty);
  });

  test('a delete made while its create is on the wire is still sent', () async {
    final harness = _Harness();
    final answer = harness.server.holdNext();
    await harness.queue.enqueue(_Write.create(_a));
    await answer.reached;

    await harness.queue.enqueue(_Write.delete(_a));
    answer.release();
    await harness.queue.sync();

    expect(harness.server.rows, isEmpty);
  });

  for (final (name, error) in [
    ('timed out', TimeoutException('no answer')),
    ('was answered with a gateway fault', api.ApiException(504, '')),
    (
      'lost its connection',
      _transport(http.ClientException('Connection closed before full header')),
    ),
  ]) {
    test('an edit after a create that $name is not swallowed', () async {
      final harness = _Harness();
      // The row is made; only the answer goes missing.
      harness.server.loseAnswerWith = error;
      await harness.queue.enqueue(_Write.create(_a, text: 'Reading'));
      await harness.queue.sync();

      harness.server.loseAnswerWith = null;
      await harness.queue.enqueue(_Write.edit(_a, text: 'Writing'));
      await harness.queue.sync();

      expect(harness.server.rows[_a], 'Writing');
    });
  }

  test(
    'a create interrupted by the app closing is not assumed unsent',
    () async {
      final outbox = _MemoryOutbox()..stored = [_Write.create(_a)];
      // The last launch got this far before it was killed.
      final harness = _Harness(outbox: outbox)
        ..server.rows[_a] = ''
        ..server.failAllWith = _offline;
      await harness.queue.ready;
      await harness.queue.enqueue(_Write.delete(_a));

      harness.server.failAllWith = null;
      await harness.queue.sync();

      expect(harness.server.rows, isEmpty);
    },
  );

  test('a create that never left is still cancelled out by a delete', () async {
    final harness = _Harness()..server.failAllWith = _offline;
    await harness.queue.enqueue(_Write.create(_a));
    await harness.queue.sync();
    await harness.queue.enqueue(_Write.delete(_a));

    expect(harness.queue.pending, isEmpty);
  });

  test('a delete cancels a create that failed to leave meanwhile', () async {
    final harness = _Harness();
    final answer = harness.server.holdNext(failWith: _offline);
    await harness.queue.enqueue(_Write.create(_a));
    await answer.reached;

    await harness.queue.enqueue(_Write.delete(_a));
    expect(harness.queue.pending, hasLength(2), reason: 'not known yet');
    answer.release();
    await pumpEventQueue();

    expect(harness.queue.pending, isEmpty);
    expect(harness.state.pending, 0);
    await harness.queue.sync();
    expect(harness.server.attempts, [_a], reason: 'only the failed one');
  });

  test('an unfinished write folded into an unsent one still waits', () async {
    final harness = _Harness();
    final answer = harness.server.holdNext(failWith: _offline);
    await harness.queue.enqueue(_Write.create(_a, text: 'Reading'));
    await answer.reached;

    await harness.queue.enqueue(
      _Write.edit(_a, text: 'Writing'),
      sendNow: false,
    );
    answer.release();
    await pumpEventQueue();

    expect(harness.queue.pending.single.text, 'Writing');
    await harness.queue.sync();
    expect(harness.server.rows[_a], 'Writing');
  });

  test(
    'a running drain leaves alone a write whose row is unfinished',
    () async {
      final harness = _Harness();
      final answer = harness.server.holdNext();
      await harness.queue.enqueue(_Write.create(_a));
      await answer.reached;

      await harness.queue.enqueue(_Write.create(_b), sendNow: false);
      answer.release();
      await pumpEventQueue();
      expect(harness.server.rows.keys, [_a]);

      await harness.queue.sync();
      expect(harness.server.rows.keys, [_a, _b]);
    },
  );

  test('only a refusal of the write itself is permanent', () {
    for (final code in [401, 402, 403, 407, 408, 425, 429, 500, 502, 503]) {
      expect(
        SyncQueue.isPermanent(api.ApiException(code, _envelope('x'))),
        isFalse,
        reason: '$code says nothing about the write',
      );
    }
    for (final code in [400, 404, 409, 413, 422]) {
      expect(
        SyncQueue.isPermanent(api.ApiException(code, _envelope('x'))),
        isTrue,
        reason: '$code is the API refusing it',
      );
    }
    expect(SyncQueue.isPermanent(_offline), isFalse);
  });

  test('a page from the platform is not the API refusing anything', () {
    for (final body in [
      '<!DOCTYPE html><html><title>404</title></html>',
      'The deployment could not be found on Vercel.\n\n'
          'DEPLOYMENT_NOT_FOUND\n\nfra1::abc',
    ]) {
      expect(SyncQueue.isPermanent(api.ApiException(404, body)), isFalse);
    }
  });

  test('one write the server cannot handle does not strand the rest', () async {
    final harness = _Harness();
    harness.server.failOn[_a] = api.ApiException(500, 'boom');
    await harness.queue.enqueue(_Write.create(_a));
    await harness.queue.enqueue(_Write.create(_b));
    // Refers to the row that cannot be made, so it may not overtake it.
    await harness.queue.enqueue(_Write.create(_c, refersTo: _a));
    for (var attempt = 0; attempt < 4; attempt++) {
      await harness.queue.sync();
    }

    expect(harness.server.rows.keys, [_b]);
    expect(harness.queue.pending.map((write) => write.subjectId), [_a, _c]);
    expect(harness.state.error, isNotNull);
    expect(harness.state.discarded, isEmpty);

    harness.server.failOn.clear();
    await harness.queue.sync();
    expect(harness.server.rows.keys, [_b, _a, _c]);
    expect(harness.state.error, isNull);
  });

  test('an ordinary outage keeps everything in order', () async {
    final harness = _Harness()
      ..server.failAllWith = api.ApiException(503, 'down');
    await harness.queue.enqueue(_Write.create(_a));
    await harness.queue.enqueue(_Write.create(_b));
    await harness.queue.sync();

    expect(harness.server.attempts.toSet(), {_a});
  });

  test('a row waits for the one it points at in another queue', () async {
    final harness = _Harness();
    harness.server.failAllWith = _offline;
    await harness.otherQueue.enqueue(_Write.create(_a));
    await harness.queue.enqueue(_Write.create(_b, refersTo: _a));
    await harness.queue.enqueue(_Write.create(_c));

    harness.server.failAllWith = null;
    await harness.queue.sync();
    expect(harness.server.rows.keys, [_c], reason: 'only the free one goes');

    await harness.otherQueue.sync();
    await pumpEventQueue();
    expect(harness.server.rows.keys, [_c, _a, _b]);
  });

  group('when the account changes under a running drain', () {
    test('the next queue is neither emptied nor blamed', () async {
      final next = _MemoryOutbox()..stored = [_Write.create(_b)];
      final harness = _Harness();
      final answer = harness.server.holdNext(
        failWith: api.ApiException(400, _envelope('refused')),
      );
      await harness.queue.enqueue(_Write.create(_a));
      await answer.reached;

      next.holdReads = Completer<void>();
      harness.switchTo(next);
      answer.release();
      await pumpEventQueue();
      expect(next.stored, hasLength(1), reason: 'nothing may be written yet');

      next.holdReads!.complete();
      await harness.queue.sync();
      expect(harness.server.rows.keys, [_b]);
      expect(harness.state.discarded, isEmpty);
    });
  });

  test('a queue that could not be read is not written over', () async {
    final outbox = _MemoryOutbox()
      ..stored = [_Write.create(_a)]
      ..failReads = true;
    final harness = _Harness(outbox: outbox)..server.failAllWith = _offline;
    await harness.queue.ready;

    outbox.failReads = false;
    await harness.queue.enqueue(_Write.create(_b));

    expect(outbox.stored.map((write) => write.subjectId), [_a, _b]);
  });

  test('a remap does not lose track of the write being sent', () async {
    final harness = _Harness();
    harness.server.onSend = (write) => harness.queue.rewriteQueue(
      // As the features do it: a new object for everything it touches.
      (queue) => [for (final pending in queue) pending.copy()],
    );
    await harness.queue.enqueue(_Write.create(_a));
    await harness.queue.sync();

    expect(harness.queue.pending, isEmpty);
    expect(harness.server.attempts, [_a]);
  });
}

const _a = 'AAAAAAAAAAAAAAAAAAAAAAAAAA';
const _b = 'BBBBBBBBBBBBBBBBBBBBBBBBBB';
const _c = 'CCCCCCCCCCCCCCCCCCCCCCCCCC';

String _envelope(String message) =>
    '{"error":{"code":"some_code","message":"$message"}}';

api.ApiException _transport(Exception cause) =>
    api.ApiException.withInner(400, 'failed', cause, StackTrace.empty);

final _offline = _transport(
  const SocketException(
    'Connection refused',
    osError: OSError('Connection refused', 111),
  ),
);

enum _Op { create, edit, delete }

class _Write implements PendingMutation {
  _Write(this.op, this.subjectId, {this.text, this.refersTo});
  _Write.create(String id, {String text = '', String? refersTo})
    : this(_Op.create, id, text: text, refersTo: refersTo);
  _Write.edit(String id, {required String text})
    : this(_Op.edit, id, text: text);
  _Write.delete(String id) : this(_Op.delete, id);

  final _Op op;
  @override
  final String subjectId;
  final String? text;
  final String? refersTo;

  _Write copy() => _Write(op, subjectId, text: text, refersTo: refersTo);

  @override
  DateTime get queuedAt => DateTime.utc(2026, 8, 31);

  @override
  String describe() => '${op.name} $subjectId';

  @override
  Map<String, Object?> toJson() => {
    'op': op.name,
    'id': subjectId,
    'text': text,
    'refs': [refersTo],
  };
}

List<_Write> _fold(List<_Write> queue, _Write next) {
  bool isCreate(_Write pending) =>
      pending.op == _Op.create && pending.subjectId == next.subjectId;
  switch (next.op) {
    case _Op.create:
      return [...queue, next];
    case _Op.edit:
      if (!queue.any(isCreate)) return [...queue, next];
      return [
        for (final pending in queue)
          isCreate(pending)
              ? _Write.create(next.subjectId, text: next.text!)
              : pending,
      ];
    case _Op.delete:
      return [
        for (final pending in queue)
          if (pending.subjectId != next.subjectId) pending,
        if (!queue.any(isCreate)) next,
      ];
  }
}

class _Answer {
  _Answer(this.failWith);

  final Object? failWith;
  final _reached = Completer<void>();
  final _released = Completer<void>();

  Future<void> get reached => _reached.future;
  void release() => _released.complete();
}

/// Behaves as the real one does where it matters: a repeated create is answered
/// with the row as it stands, whatever the second request said.
class _Server {
  final rows = <String, String>{};
  final attempts = <String>[];
  final failOn = <String, Object>{};
  Object? failAllWith;
  Object? loseAnswerWith;
  Future<void> Function(_Write write)? onSend;
  _Answer? _held;

  _Answer holdNext({Object? failWith}) => _held = _Answer(failWith);

  Future<void> receive(_Write write) async {
    attempts.add(write.subjectId);
    final held = _held;
    if (held != null) {
      _held = null;
      held._reached.complete();
      await held._released.future;
      if (held.failWith case final error?) throw error;
    }
    if (failAllWith case final error?) throw error;
    if (failOn[write.subjectId] case final error?) throw error;
    switch (write.op) {
      case _Op.create:
        rows.putIfAbsent(write.subjectId, () => write.text ?? '');
      case _Op.edit:
        rows[write.subjectId] = write.text!;
      case _Op.delete:
        rows.remove(write.subjectId);
    }
    if (loseAnswerWith case final error?) throw error;
    await onSend?.call(write);
  }
}

class _MemoryOutbox implements Outbox<_Write> {
  List<_Write> stored = const [];
  bool failReads = false;
  Completer<void>? holdReads;

  @override
  Future<List<_Write>> read() async {
    await holdReads?.future;
    if (failReads) throw StateError('database is locked');
    return [for (final write in stored) write.copy()];
  }

  @override
  Future<void> write(List<_Write> queue) async => stored = List.of(queue);
}

class _Engine extends Notifier<SyncState> with SyncQueue<_Write> {
  _Engine(this.outbox);

  final Provider<Outbox<_Write>> outbox;

  @override
  SyncState build() {
    adoptOutbox(ref.watch(outbox), const NullDiscardLog());
    return const SyncState();
  }

  @override
  List<_Write> fold(List<_Write> queue, _Write mutation) =>
      _fold(queue, mutation);

  @override
  Future<void> send(_Write mutation) =>
      ref.read(_serverProvider).receive(mutation);
}

final _serverProvider = Provider<_Server>((ref) => _Server());
final _outboxProvider = Provider<Outbox<_Write>>((ref) => _MemoryOutbox());
final _otherOutboxProvider = Provider<Outbox<_Write>>((ref) => _MemoryOutbox());
final _engineProvider = NotifierProvider<_Engine, SyncState>(
  () => _Engine(_outboxProvider),
);
final _otherEngineProvider = NotifierProvider<_Engine, SyncState>(
  () => _Engine(_otherOutboxProvider),
);

class _Harness {
  _Harness({_MemoryOutbox? outbox})
    : container = ProviderContainer(
        overrides: [
          _outboxProvider.overrideWithValue(outbox ?? _MemoryOutbox()),
        ],
      ) {
    addTearDown(container.dispose);
    queue;
    otherQueue;
  }

  final ProviderContainer container;

  _Server get server => container.read(_serverProvider);
  _Engine get queue => container.read(_engineProvider.notifier);
  _Engine get otherQueue => container.read(_otherEngineProvider.notifier);
  SyncState get state => container.read(_engineProvider);

  /// What signing out and in again does to an engine: same object, new queue.
  void switchTo(_MemoryOutbox next) {
    container.updateOverrides([_outboxProvider.overrideWithValue(next)]);
    queue;
  }
}
