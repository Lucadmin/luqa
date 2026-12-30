import 'package:luqa/features/money/data/money_outbox.dart';
import 'package:luqa/features/people/domain/person.dart';

/// Lays the writes still waiting in [queue] back over [person].
///
/// Every person write is answered with the whole person as the server knows
/// them, and the engine files that answer over the local row. The server has
/// not heard about anything queued *behind* the write it is answering, so
/// filing it takes those edits off the device: the second of two notes written
/// offline vanished while the first was landing, and stayed vanished for as
/// long as the network then took to come back.
///
/// The queue is the record of what the owner did, so reading through it is
/// what makes the row right again. Laying a write over a row that already has
/// it changes nothing, which is why no one has to know whether it was lost.
Person withPendingWrites(Person person, List<MoneyMutation> queue) {
  var current = person;
  var seenByTap = false;
  var seenByEdit = false;

  for (final pending in queue) {
    switch (pending) {
      case UpdatePerson(:final personId) when personId == person.id:
        current = pending.applyTo(current);
        seenByEdit |= pending.lastSeenAt != null || pending.clearLastSeen;
      case MarkPersonSeen(:final personId, :final seenAt)
          when personId == person.id:
        current = current.copyWith(lastSeenAt: latestOf(current, seenAt));
        seenByTap = true;
      case AddPersonNote(:final personId, :final noteId)
          when personId == person.id &&
              !current.notes.any((note) => note.id == noteId):
        current = current.copyWith(
          notes: [
            PersonNote(
              id: noteId,
              body: pending.body,
              createdAt: pending.queuedAt.toLocal(),
              pinned: pending.pinned,
              happenedOn: pending.happenedOn,
            ),
            ...current.notes,
          ],
        );
      case UpdatePersonNote(:final personId, :final noteId)
          when personId == person.id:
        current = current.copyWith(
          notes: editedNotes(
            current.notes,
            noteId,
            body: pending.body,
            pinned: pending.pinned,
          ),
        );
      case RemovePersonNote(:final personId, :final noteId)
          when personId == person.id:
        current = current.copyWith(
          notes: [
            for (final note in current.notes)
              if (note.id != noteId) note,
          ],
        );
      case AddPersonGift(:final personId, :final giftId)
          when personId == person.id &&
              !current.gifts.any((gift) => gift.id == giftId):
        current = current.copyWith(
          gifts: [
            ...current.gifts,
            GiftIdea(id: giftId, idea: pending.idea, url: pending.url),
          ],
        );
      case SetGiftGiven(:final personId, :final giftId)
          when personId == person.id:
        current = current.copyWith(
          gifts: givenGifts(current.gifts, giftId, pending.givenAt),
        );
      case RemovePersonGift(:final personId, :final giftId)
          when personId == person.id:
        current = current.copyWith(
          gifts: [
            for (final gift in current.gifts)
              if (gift.id != giftId) gift,
          ],
        );
      case AddPersonPlace(:final personId, :final placeId)
          when personId == person.id &&
              !current.places.any((place) => place.id == placeId):
        current = current.copyWith(
          places: placesWith(
            current.places,
            PersonPlace(
              id: placeId,
              label: pending.label,
              city: pending.city,
              country: pending.country,
              cityId: pending.cityId,
              isPrimary: pending.isPrimary,
            ),
          ),
        );
      case RemovePersonPlace(:final personId, :final placeId)
          when personId == person.id:
        current = current.copyWith(
          places: placesWithout(current.places, placeId),
        );
      case _:
        break;
    }
  }

  // A tap and a typed correction can both be waiting, and folding moves an
  // edit up to where the first one stood — so the queue no longer says which
  // came last. The row does: it was written in the order things were done.
  if (seenByTap && seenByEdit) {
    current = person.lastSeenAt == null
        ? current.copyWith(clearLastSeen: true)
        : current.copyWith(lastSeenAt: person.lastSeenAt);
  }
  return current;
}

/// The later of when they are known to have been seen and [when]: the same
/// guard the server puts on "saw them today", so the two cannot disagree.
DateTime latestOf(Person person, DateTime when) {
  final known = person.lastSeenAt;
  return known != null && known.isAfter(when) ? known : when;
}

List<PersonNote> editedNotes(
  List<PersonNote> notes,
  String noteId, {
  String? body,
  bool? pinned,
}) => [
  for (final note in notes)
    if (note.id == noteId)
      PersonNote(
        id: note.id,
        body: body ?? note.body,
        createdAt: note.createdAt,
        pinned: pinned ?? note.pinned,
        happenedOn: note.happenedOn,
      )
    else
      note,
];

List<GiftIdea> givenGifts(
  List<GiftIdea> gifts,
  String giftId,
  DateTime? givenAt,
) => [
  for (final gift in gifts)
    if (gift.id == giftId)
      GiftIdea(id: gift.id, idea: gift.idea, url: gift.url, givenAt: givenAt)
    else
      gift,
];

/// Exactly one primary: a second one marked primary demotes the first, rather
/// than leaving the row with two answers.
List<PersonPlace> placesWith(List<PersonPlace> places, PersonPlace added) => [
  for (final place in places)
    added.isPrimary && place.isPrimary
        ? _withPrimary(place, isPrimary: false)
        : place,
  added,
];

/// Removing the primary promotes the next one, so "where are they" does not go
/// blank while cities are still on file.
List<PersonPlace> placesWithout(List<PersonPlace> places, String placeId) {
  final kept = [
    for (final place in places)
      if (place.id != placeId) place,
  ];
  if (kept.isNotEmpty && !kept.any((place) => place.isPrimary)) {
    kept[0] = _withPrimary(kept[0], isPrimary: true);
  }
  return kept;
}

PersonPlace _withPrimary(PersonPlace place, {required bool isPrimary}) =>
    PersonPlace(
      id: place.id,
      label: place.label,
      city: place.city,
      region: place.region,
      country: place.country,
      address: place.address,
      cityId: place.cityId,
      timezone: place.timezone,
      latitude: place.latitude,
      longitude: place.longitude,
      isPrimary: isPrimary,
      source: place.source,
    );
