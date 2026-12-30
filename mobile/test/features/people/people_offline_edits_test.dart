import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/network/luqa_api_client.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/money/data/money_fold.dart';
import 'package:luqa/features/money/data/money_local_store.dart';
import 'package:luqa/features/money/data/money_outbox.dart';
import 'package:luqa/features/people/data/local_first_people_repository.dart';
import 'package:luqa/features/people/data/people_repository.dart';
import 'package:luqa/features/people/data/people_sync_service.dart';
import 'package:luqa/features/people/data/remote_people_repository.dart';
import 'package:luqa/features/people/domain/person.dart';

import '../../helpers/test_store.dart';

/// Folds like the engine's queue, and takes as long about it as one that
/// writes to disk does — the yield is what lets two edits interleave.
class _SlowQueue implements MutationQueue<MoneyMutation> {
  List<MoneyMutation> queue = const [];

  @override
  Future<void> get ready async {}

  @override
  List<MoneyMutation> get pending => queue;

  @override
  Future<void> sync() async {}

  @override
  Future<void> enqueue(MoneyMutation mutation, {bool sendNow = true}) async {
    queue = foldMoney(queue, mutation);
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

class _UnreachableApi implements LuqaApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final _now = DateTime(2026, 8, 27, 12);

void main() {
  late MoneyLocalStore local;
  late _SlowQueue queue;
  late LocalFirstPeopleRepository repository;

  setUp(() {
    final store = openTestStore();
    local = MoneyLocalStore(namespace: 'user-a', store: store);
    queue = _SlowQueue();
    repository = LocalFirstPeopleRepository(
      store: local,
      sync: PeopleSyncService(client: _UnreachableApi(), store: local),
      remote: RemotePeopleRepository(_UnreachableApi()),
      queue: queue,
      now: () => _now,
    );
  });

  Future<Person> given(String name) => repository.createPerson(
    write: PersonWrite(name: name, colorValue: 0xFF112233),
  );

  group('two edits at once', () {
    test('both survive on the device', () async {
      // Each edit reads the person, changes one thing and writes the whole
      // person back. Overlapping, the second wrote back a copy from before
      // the first and the first vanished from the screen.
      final mira = await given('Mira');
      await Future.wait([
        repository.addNote(mira.id, body: 'Allergic to hazelnuts'),
        repository.addGift(mira.id, idea: 'Kiln time'),
        repository.updatePerson(id: mira.id, cadenceDays: 30),
      ]);

      final read = await local.people();
      expect(read.single.notes, hasLength(1));
      expect(read.single.gifts, hasLength(1));
      expect(read.single.cadenceDays, 30);
    });

    test('adding the same name twice is one person', () async {
      final both = await Future.wait([given('Mira'), given('Mira')]);
      expect(both.first.id, both.last.id);
      expect(queue.pending.whereType<CreatePerson>(), hasLength(1));
    });
  });

  group('while part of the queue has landed', () {
    test('an edit still waiting to be sent stays on screen', () async {
      // The server answers each write with the whole person as *it* knows
      // them, which is without anything still queued behind that write — and
      // the engine files that answer over the local row.
      final mira = await given('Mira');
      queue.queue = const [];
      final server = await repository.addNote(mira.id, body: 'First');
      final landed = queue.queue.single;
      await repository.addNote(mira.id, body: 'Second');
      await repository.updatePerson(id: mira.id, cadenceDays: 30);
      await repository.addPlace(mira.id, label: 'Home', city: 'Munich');

      queue.queue = [
        for (final pending in queue.queue)
          if (!identical(pending, landed)) pending,
      ];
      await local.putPerson(server, pending: false);

      final read = await repository.loadPerson(mira.id);
      expect(read.notes.map((note) => note.body), ['Second', 'First']);
      expect(read.cadenceDays, 30);
      expect(read.primaryPlace?.city, 'Munich');
    });

    test('and the next edit does not make the loss permanent', () async {
      final mira = await given('Mira');
      queue.queue = const [];
      final server = await repository.addNote(mira.id, body: 'First');
      queue.queue = const [];
      await repository.addNote(mira.id, body: 'Second');
      await local.putPerson(server, pending: false);

      await repository.addGift(mira.id, idea: 'Kiln time');

      final stored = (await local.people()).single;
      expect(stored.notes, hasLength(2));
      expect(stored.gifts, hasLength(1));
    });

    test('a removal still waiting stays removed', () async {
      final mira = await given('Mira');
      queue.queue = const [];
      final server = await repository.addNote(mira.id, body: 'Typo');
      queue.queue = const [];
      await repository.removeNote(mira.id, server.notes.single.id);
      await local.putPerson(server, pending: false);

      expect((await repository.loadPeople()).single.notes, isEmpty);
    });

    test(
      'a date corrected backwards is not undone by the tap before it',
      () async {
        final mira = await given('Mira');
        queue.queue = const [];
        await repository.updatePerson(id: mira.id, cadenceDays: 30);
        await repository.markSeen(mira.id, _now);
        await repository.updatePerson(
          id: mira.id,
          lastSeenAt: DateTime(2026, 7, 1),
        );

        expect(
          (await repository.loadPerson(mira.id)).lastSeenAt,
          DateTime(2026, 7, 1),
        );
      },
    );
  });

  test(
    'an edit against an id the server has since replaced still lands',
    () async {
      // Added offline as somebody the server already had: the row takes the
      // server's id while the page is still open on the invented one.
      final mira = await given('Mira');
      final jonas = await given('Jonas');
      queue.queue = const [];
      await local.remapId('person', mira.id, 'server-mira');

      final edited = await repository.addNote(mira.id, body: 'Ceramics');
      expect(edited.id, 'server-mira');
      expect(
        queue.pending.whereType<AddPersonNote>().single.personId,
        'server-mira',
      );

      final linked = await repository.updatePerson(
        id: jonas.id,
        connections: [
          PersonConnection(personId: mira.id, closeness: Closeness.close),
        ],
      );
      expect(linked.connections.single.personId, 'server-mira');
      expect(
        queue.pending
            .whereType<UpdatePerson>()
            .single
            .connections!
            .single
            .personId,
        'server-mira',
      );

      await repository.deletePerson(mira.id);
      expect((await repository.loadPeople()).map((person) => person.name), [
        'Jonas',
      ]);
    },
  );

  test('a link to somebody deleted does not poison later links', () async {
    // The server refuses the whole list if one entry points at nobody, and a
    // refusal is final: every later edit to these links was thrown away.
    final mira = await given('Mira');
    final gone = await given('Gone');
    final jonas = await given('Jonas');
    await repository.updatePerson(
      id: mira.id,
      connections: [
        PersonConnection(personId: gone.id, closeness: Closeness.close),
      ],
    );
    await repository.deletePerson(gone.id);
    queue.queue = const [];

    await repository.updatePerson(
      id: mira.id,
      connections: [
        PersonConnection(personId: gone.id, closeness: Closeness.close),
        PersonConnection(personId: jonas.id, closeness: Closeness.familiar),
        // Two entries for one person is the other thing it refuses, and what
        // a merged id leaves behind.
        PersonConnection(personId: jonas.id, closeness: Closeness.close),
        PersonConnection(personId: mira.id, closeness: Closeness.close),
      ],
    );

    final sent = queue.pending.whereType<UpdatePerson>().single.connections!;
    expect(sent.map((connection) => connection.personId), [jonas.id]);
    expect(sent.single.closeness, Closeness.close);
  });

  test('deleting somebody never sent takes their unsent links along', () async {
    final mira = await given('Mira');
    queue.queue = const [];
    final gone = await given('Gone');
    await repository.updatePerson(
      id: mira.id,
      closeness: Closeness.close,
      connections: [
        PersonConnection(personId: gone.id, closeness: Closeness.close),
      ],
    );
    await repository.deletePerson(gone.id);

    // Left naming a person who will never exist, the edit is refused — and
    // Mira's own closeness, folded into it, goes with it.
    final sent = queue.pending.whereType<UpdatePerson>().single;
    expect(sent.connections, isEmpty);
    expect(sent.closeness, Closeness.close);
  });

  test('promoting the next city keeps which city it is', () async {
    final jonas = await given('Jonas');
    final first = await repository.addPlace(
      jonas.id,
      label: 'Home',
      city: 'Berlin',
    );
    await repository.addPlace(
      jonas.id,
      label: 'Parents',
      city: 'Cambridge',
      cityId: 2653941,
      latitude: 52.2,
      longitude: 0.11,
    );

    final left = await repository.removePlace(jonas.id, first.places.single.id);
    // Without its id this Cambridge would group with a typed one, and stop
    // sharing a pin with everybody else who lives there.
    expect(left.places.single.cityId, 2653941);
    expect(left.places.single.isPrimary, isTrue);
  });

  test('"saw them today" cannot move the date backwards here either', () async {
    final mira = await given('Mira');
    await repository.markSeen(mira.id, DateTime(2026, 8, 27, 18));
    final again = await repository.markSeen(mira.id, DateTime(2026, 8, 25));
    expect(again.lastSeenAt, DateTime(2026, 8, 27, 18));
  });

  group('adding somebody whose name is already here', () {
    test('brings them back when they were archived', () async {
      // Answering with the archived row looked like nothing had happened:
      // the name was still nowhere in the roster.
      final nils = await given('Nils');
      await repository.updatePerson(id: nils.id, archived: true);

      final back = await given('Nils');
      expect(back.id, nils.id);
      expect(back.archived, isFalse);
      expect((await repository.loadPeople()).single.archived, isFalse);
    });

    test('keeps what was typed where nothing was on file', () async {
      final mira = await repository.createPerson(
        write: const PersonWrite(
          name: 'Mira',
          colorValue: 0xFF112233,
          nickname: 'Mi',
        ),
      );
      final again = await repository.createPerson(
        write: const PersonWrite(
          name: 'mira',
          colorValue: 0xFF445566,
          nickname: 'Other',
          birthday: Birthday(month: 9, day: 4),
          cadenceDays: 30,
        ),
      );

      expect(again.id, mira.id);
      expect(again.birthday, const Birthday(month: 9, day: 4));
      expect(again.cadenceDays, 30);
      // What was already written down is not up for overwriting.
      expect(again.nickname, 'Mi');
      expect(again.colorValue, 0xFF112233);
    });
  });
}
