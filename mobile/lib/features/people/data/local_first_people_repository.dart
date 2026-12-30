import 'dart:async';

import 'package:luqa/core/id/local_id.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/money/data/money_local_store.dart';
import 'package:luqa/features/money/data/money_outbox.dart';
import 'package:luqa/features/people/data/pending_person_writes.dart';
import 'package:luqa/features/people/data/people_repository.dart';
import 'package:luqa/features/people/data/people_sync_service.dart';
import 'package:luqa/features/people/domain/city_candidate.dart';
import 'package:luqa/features/people/domain/person.dart';

/// The People tab, answered from this device.
///
/// Every read comes out of the local tables and every write lands there first,
/// so a note typed on a train is on screen instantly and reaches the server
/// whenever signal does.
///
/// Two things here are shared with Money rather than owned:
///
///  * **The store.** There is one `person` row. Money reads its identity
///    columns for balances; this reads the whole thing.
///  * **The queue.** A bill references a person by an id this device may have
///    invented, so a person create and an expense create have to replay in the
///    order they happened. Two queues have no order between them. See
///    [MoneyMutation] for the full argument.
class LocalFirstPeopleRepository implements PeopleRepository {
  LocalFirstPeopleRepository({
    required this.store,
    required this.sync,
    required this.remote,
    required this.queue,
    String Function()? mintId,
    DateTime Function()? now,
  }) : _mintId = mintId ?? newLocalId,
       _now = now ?? DateTime.now;

  final MoneyLocalStore store;
  final PeopleSyncService sync;

  /// For the one operation that has no offline meaning: asking a third-party
  /// geocoder where a city is.
  final PeopleRepository remote;

  final MutationQueue<MoneyMutation> queue;

  final String Function() _mintId;
  final DateTime Function() _now;

  /// Mirrors the server's default so someone added offline usually keeps the
  /// colour they were given once it syncs.
  static const fallbackColor = 0xFF6366F1;

  // ----------------------------------------------------------------- reads

  @override
  Future<List<Person>> loadPeople() async {
    await queue.ready;
    return _people();
  }

  @override
  Future<Person> loadPerson(String id) async {
    await queue.ready;
    return _require(await resolve(id));
  }

  /// Catches up with the server. Kept apart from the reads because it is not
  /// on the path between a tap and the screen — and because whoever asks for
  /// it has to read again afterwards to show what it brought.
  Future<void> pull() => sync.pull();

  /// Sends whatever is waiting, so that a pull which follows is not answered
  /// with a copy from before it.
  Future<void> send() => queue.sync();

  /// The id [id] became, if the server matched somebody added here to one it
  /// already had while a screen was still holding the invented id.
  Future<String> resolve(String id) async =>
      (await store.resolve('person', id))!;

  /// This device's rows, with whatever is still queued laid back over them.
  Future<List<Person>> _people() async => [
    for (final person in await store.people())
      withPendingWrites(person, queue.pending),
  ];

  // ---------------------------------------------------------------- writes

  /// Records the change locally and queues it, in that order, so the screen
  /// never waits on a network.
  Future<void> _write(
    MoneyMutation mutation,
    Future<void> Function() apply,
  ) async {
    await queue.enqueue(mutation, sendNow: false);
    await apply();
    unawaited(queue.sync());
  }

  Future<void> _lastWrite = Future.value();

  /// Runs one write at a time.
  ///
  /// An edit reads the person, changes one thing and writes the whole person
  /// back, waiting on the disk in between. Two overlapping — a note saved and
  /// a box ticked in the same breath — each wrote back a copy from before the
  /// other, and the first one's change was gone from the device.
  Future<T> _inTurn<T>(Future<T> Function() write) {
    final result = _lastWrite.then((_) => write());
    // The next in line waits for this one to finish, not for it to succeed.
    _lastWrite = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Applies a change to the local person and queues the write that will make
  /// it real. Returns the person as the screen should now see them.
  ///
  /// The row is written `pending`, which is what stops an in-flight delta from
  /// overwriting it with the server's older copy.
  Future<Person> _edit(
    String id,
    MoneyMutation Function(Person person) mutation,
    Person Function(Person person) apply,
  ) => _inTurn(() => _editNow(id, mutation, apply));

  Future<Person> _editNow(
    String id,
    MoneyMutation Function(Person person) mutation,
    Person Function(Person person) apply,
  ) async {
    await queue.ready;
    // Mutations take their id from the person rather than from the caller,
    // whose copy of it may have been replaced since.
    final person = await _require(await resolve(id));
    final updated = apply(person);
    await _write(mutation(person), () => store.putPerson(updated));
    return updated;
  }

  Future<Person> _require(String id) async {
    for (final person in await _people()) {
      if (person.id == id) return person;
    }
    throw StateError('No person $id');
  }

  @override
  Future<Person> createPerson({String? id, required PersonWrite write}) =>
      _inTurn(() => _createNow(id: id, write: write));

  Future<Person> _createNow({String? id, required PersonWrite write}) async {
    await queue.ready;
    // Adding someone this device already knows by name is the same person, not
    // a second row for the server to merge — the same rule the API applies.
    for (final person in await _people()) {
      if (person.name.toLowerCase() == write.name.toLowerCase()) {
        return _welcomeBack(person, write);
      }
    }

    final person = Person(
      id: id ?? _mintId(),
      name: write.name,
      colorValue: write.colorValue == 0 ? fallbackColor : write.colorValue,
      emoji: write.emoji,
      defaultPercent: write.defaultPercent,
      order: (await store.people()).length,
      archived: false,
      nickname: write.nickname,
      birthday: write.birthday,
      cadenceDays: write.cadenceDays,
    );
    await _write(
      CreatePerson(person: person, queuedAt: _now()),
      () => store.putPerson(person),
    );
    return person;
  }

  /// Answers an "add" with the person who was already here.
  ///
  /// Somebody archived comes back, or adding them would look like nothing had
  /// happened. What was typed fills the blanks and overwrites nothing: the
  /// record already on file is older than this sheet, not worth less than it.
  Future<Person> _welcomeBack(Person person, PersonWrite write) async {
    final nickname = person.nickname == null ? write.nickname : null;
    final birthday = person.birthday == null ? write.birthday : null;
    final cadenceDays = person.cadenceDays == null ? write.cadenceDays : null;
    if (!person.archived &&
        nickname == null &&
        birthday == null &&
        cadenceDays == null) {
      return person;
    }
    final update = UpdatePerson(
      personId: person.id,
      archived: person.archived ? false : null,
      nickname: nickname,
      birthday: birthday,
      cadenceDays: cadenceDays,
      queuedAt: _now(),
    );
    return _editNow(person.id, (_) => update, update.applyTo);
  }

  /// The links worth keeping out of [connections].
  ///
  /// The server takes the list whole or refuses it whole, and a refusal is
  /// final. One entry pointing at somebody since deleted — which nothing
  /// cleans up, because links live on the other person — was enough to throw
  /// away every later edit to these links.
  Future<List<PersonConnection>> _sendable(
    String ownerId,
    List<PersonConnection> connections,
  ) async {
    final known = {for (final person in await store.people()) person.id};
    // Keyed by who it points at, so that two entries which became the same
    // person when an id was merged are one, and the newer one.
    final byPerson = <String, PersonConnection>{};
    for (final connection in connections) {
      final personId = await resolve(connection.personId);
      if (personId == ownerId || !known.contains(personId)) continue;
      byPerson[personId] = PersonConnection(
        personId: personId,
        closeness: connection.closeness,
      );
    }
    return byPerson.values.toList(growable: false);
  }

  @override
  Future<Person> updatePerson({
    required String id,
    String? name,
    int? colorValue,
    String? emoji,
    bool clearEmoji = false,
    int? defaultPercent,
    bool clearDefaultPercent = false,
    int? order,
    String? nickname,
    bool clearNickname = false,
    Birthday? birthday,
    bool clearBirthday = false,
    int? cadenceDays,
    bool clearCadence = false,
    Closeness? closeness,
    bool clearCloseness = false,
    DateTime? lastSeenAt,
    bool clearLastSeen = false,
    List<PersonConnection>? connections,
    bool? archived,
  }) => _inTurn(() async {
    final personId = await resolve(id);
    final update = UpdatePerson(
      personId: personId,
      name: name,
      colorValue: colorValue,
      emoji: emoji,
      clearEmoji: clearEmoji,
      defaultPercent: defaultPercent,
      clearDefaultPercent: clearDefaultPercent,
      order: order,
      nickname: nickname,
      clearNickname: clearNickname,
      birthday: birthday,
      clearBirthday: clearBirthday,
      cadenceDays: cadenceDays,
      clearCadence: clearCadence,
      closeness: closeness,
      clearCloseness: clearCloseness,
      lastSeenAt: lastSeenAt,
      clearLastSeen: clearLastSeen,
      connections: connections == null
          ? null
          : await _sendable(personId, connections),
      archived: archived,
      queuedAt: _now(),
    );
    return _editNow(personId, (_) => update, update.applyTo);
  });

  @override
  Future<void> deletePerson(String id) => _inTurn(() async {
    await queue.ready;
    final personId = await resolve(id);

    // A link to them that has not been sent yet must not be sent any more. If
    // they were only ever on this device the server will never have heard of
    // them, and it refuses the whole edit the link is part of.
    final linking = {
      for (final pending in queue.pending)
        if (pending is UpdatePerson &&
            pending.personId != personId &&
            (pending.connections?.any((link) => link.personId == personId) ??
                false))
          pending.personId,
    };
    for (final otherId in linking) {
      final unlinked = UpdatePerson(
        personId: otherId,
        connections: [
          for (final link in (await _require(otherId)).connections)
            if (link.personId != personId) link,
        ],
        queuedAt: _now(),
      );
      await _editNow(otherId, (_) => unlinked, unlinked.applyTo);
    }

    await _write(
      DeletePerson(personId: personId, queuedAt: _now()),
      // Marked removed rather than dropped: the row has to stay out of every
      // read while the delete is still in the queue, and be forgotten for real
      // only once the server has confirmed it.
      () => store.remove('person', personId),
    );
  });

  @override
  Future<Person> markSeen(String id, DateTime when) => _edit(
    id,
    (person) => MarkPersonSeen(
      personId: person.id,
      personName: person.displayName,
      seenAt: when,
      queuedAt: _now(),
    ),
    (person) => person.copyWith(lastSeenAt: latestOf(person, when)),
  );

  @override
  Future<Person> addNote(
    String personId, {
    String? id,
    required String body,
    bool pinned = false,
    String? happenedOn,
  }) {
    final noteId = id ?? _mintId();
    return _edit(
      personId,
      (person) => AddPersonNote(
        personId: person.id,
        personName: person.displayName,
        noteId: noteId,
        body: body,
        pinned: pinned,
        happenedOn: happenedOn,
        queuedAt: _now(),
      ),
      (person) => person.copyWith(
        // Newest first, matching the order the server sends them back in, so
        // the list does not reorder itself under the user when the write lands.
        notes: [
          PersonNote(
            id: noteId,
            body: body,
            createdAt: _now(),
            pinned: pinned,
            happenedOn: happenedOn,
          ),
          ...person.notes,
        ],
      ),
    );
  }

  @override
  Future<Person> updateNote(
    String personId, {
    required String noteId,
    String? body,
    bool? pinned,
  }) => _edit(
    personId,
    (person) => UpdatePersonNote(
      personId: person.id,
      personName: person.displayName,
      noteId: noteId,
      body: body,
      pinned: pinned,
      queuedAt: _now(),
    ),
    (person) => person.copyWith(
      notes: editedNotes(person.notes, noteId, body: body, pinned: pinned),
    ),
  );

  @override
  Future<Person> removeNote(String personId, String noteId) => _edit(
    personId,
    (person) => RemovePersonNote(
      personId: person.id,
      personName: person.displayName,
      noteId: noteId,
      queuedAt: _now(),
    ),
    (person) => person.copyWith(
      notes: [
        for (final note in person.notes)
          if (note.id != noteId) note,
      ],
    ),
  );

  @override
  Future<Person> addGift(
    String personId, {
    String? id,
    required String idea,
    String? url,
  }) {
    final giftId = id ?? _mintId();
    return _edit(
      personId,
      (person) => AddPersonGift(
        personId: person.id,
        personName: person.displayName,
        giftId: giftId,
        idea: idea,
        url: url,
        queuedAt: _now(),
      ),
      (person) => person.copyWith(
        gifts: [
          ...person.gifts,
          GiftIdea(id: giftId, idea: idea, url: url),
        ],
      ),
    );
  }

  @override
  Future<Person> setGiftGiven(
    String personId, {
    required String giftId,
    DateTime? givenAt,
  }) => _edit(
    personId,
    (person) => SetGiftGiven(
      personId: person.id,
      personName: person.displayName,
      giftId: giftId,
      givenAt: givenAt,
      queuedAt: _now(),
    ),
    (person) =>
        person.copyWith(gifts: givenGifts(person.gifts, giftId, givenAt)),
  );

  @override
  Future<Person> removeGift(String personId, String giftId) => _edit(
    personId,
    (person) => RemovePersonGift(
      personId: person.id,
      personName: person.displayName,
      giftId: giftId,
      queuedAt: _now(),
    ),
    (person) => person.copyWith(
      gifts: [
        for (final gift in person.gifts)
          if (gift.id != giftId) gift,
      ],
    ),
  );

  @override
  Future<List<CityCandidate>> searchCities(String query) =>
      // Online-only, and it throws when there is no signal rather than
      // answering with nothing: the picker turns "could not ask" into an
      // offer to use the name as typed, which is not what it should do to
      // "there is no city called that".
      remote.searchCities(query);

  @override
  Future<Person> addPlace(
    String personId, {
    String? id,
    required String label,
    required String city,
    String? country,
    int? cityId,
    double? latitude,
    double? longitude,
    bool isPrimary = false,
  }) {
    final placeId = id ?? _mintId();
    return _edit(
      personId,
      (person) {
        // The first place is primary whether or not anyone asked, matching the
        // server: a person with one city and no primary has no answer to "where
        // are they".
        final primary = isPrimary || person.places.isEmpty;
        return AddPersonPlace(
          personId: person.id,
          personName: person.displayName,
          placeId: placeId,
          label: label,
          city: city,
          country: country,
          cityId: cityId,
          isPrimary: primary,
          queuedAt: _now(),
        );
      },
      (person) {
        final primary = isPrimary || person.places.isEmpty;
        return person.copyWith(
          places: placesWith(
            person.places,
            PersonPlace(
              id: placeId,
              label: label,
              city: city,
              country: country,
              cityId: cityId,
              // The chosen city's centroid, so a place picked from the list
              // pins on this device the instant it is added. The server
              // resolves the same point from `cityId` and its answer replaces
              // this one; nothing here is ever sent.
              latitude: latitude,
              longitude: longitude,
              isPrimary: primary,
            ),
          ),
        );
      },
    );
  }

  @override
  Future<bool> geocodePendingPlaces() async {
    // Online-only, and deliberately so: there is nothing to queue. A city with
    // no point is not a failed write, it is a place that lists but does not
    // pin — a state the map already shows honestly.
    final more = await remote.geocodePendingPlaces();
    // The points landed on the server's copy of the people, so the pins only
    // appear here once the delta carrying them has been pulled.
    await sync.pull();
    return more;
  }

  @override
  Future<Person> removePlace(String personId, String placeId) => _edit(
    personId,
    (person) => RemovePersonPlace(
      personId: person.id,
      personName: person.displayName,
      placeId: placeId,
      queuedAt: _now(),
    ),
    (person) => person.copyWith(places: placesWithout(person.places, placeId)),
  );
}
