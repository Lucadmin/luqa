import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/core/network/network_failure.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/application/money_sync_engine.dart';
import 'package:luqa/features/people/application/people_clock.dart';
import 'package:luqa/features/people/application/shared_time_provider.dart';
import 'package:luqa/features/people/data/local_first_people_repository.dart';
import 'package:luqa/features/people/data/people_providers.dart';
import 'package:luqa/features/people/data/people_repository.dart';
import 'package:luqa/features/people/domain/city_candidate.dart';
import 'package:luqa/features/people/domain/people_math.dart';
import 'package:luqa/features/people/domain/person.dart';

export 'package:luqa/features/people/application/people_clock.dart';

final peopleControllerProvider =
    NotifierProvider<PeopleController, PeopleState>(PeopleController.new);

class PeopleState {
  const PeopleState({
    this.people = const [],
    this.isLoading = true,
    this.isRefreshing = false,
    this.loaded = false,
    this.renamed = const {},
    this.error,
  });

  final List<Person> people;
  final bool isLoading;
  final bool isRefreshing;

  /// True once a load has actually returned. Distinguishes "nobody yet" from
  /// "not asked yet", which are the same empty list and very different screens.
  final bool loaded;

  /// Ids this device invented, and what the server turned out to call the same
  /// person. A page opened on somebody just added is holding the invented one.
  final Map<String, String> renamed;

  final String? error;

  /// Everyone worth listing: active people, ordered the way the owner arranged
  /// them and then by name, which is how a list of names is looked through.
  List<Person> get listed {
    final active = [
      for (final person in people)
        if (!person.archived) person,
    ];
    active.sort((a, b) {
      final byOrder = a.order.compareTo(b.order);
      return byOrder != 0
          ? byOrder
          : a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return active;
  }

  List<Person> get archived => [
    for (final person in people)
      if (person.archived) person,
  ];

  Person? byId(String id) {
    final current = renamed[id] ?? id;
    for (final person in people) {
      if (person.id == current) return person;
    }
    return null;
  }

  PeopleState copyWith({
    List<Person>? people,
    bool? isLoading,
    bool? isRefreshing,
    bool? loaded,
    Map<String, String>? renamed,
    String? error,
    bool clearError = false,
  }) => PeopleState(
    people: people ?? this.people,
    isLoading: isLoading ?? this.isLoading,
    isRefreshing: isRefreshing ?? this.isRefreshing,
    loaded: loaded ?? this.loaded,
    renamed: renamed ?? this.renamed,
    error: clearError ? null : error ?? this.error,
  );
}

class PeopleController extends Notifier<PeopleState> {
  late PeopleRepository _repository;

  /// Which account's roster this is. A load started for the last one must not
  /// finish into this one.
  int _account = 0;

  /// The newest read, so an older one that finishes later is ignored.
  int _reads = 0;

  /// Counts the changes made here, so a read that one overtook is done again
  /// rather than putting the roster back to before it.
  int _changes = 0;

  @override
  PeopleState build() {
    _repository = ref.watch(peopleRepositoryProvider);
    _account += 1;
    _reads += 1;

    // Local work is already on screen; this is about what came back. Once a
    // round of the queue reaches the server its rows are canonical there — and
    // somebody added here may have turned out to be somebody it already had.
    ref.listen(moneySyncEngineProvider, (previous, next) {
      if (previous != null && next.rounds > previous.rounds) {
        unawaited(_catchUp());
      }
    });
    // Money adds, renames and archives the same people. Weak, because having
    // the roster open is no reason to go and load the money tab.
    ref.listen(moneyControllerProvider, weak: true, (previous, next) {
      if (_local != null && !identical(previous?.overview, next.overview)) {
        unawaited(_readQuietly());
      }
    });

    Future.microtask(load);
    return const PeopleState();
  }

  /// The device's own rows, when there is an account to keep them under.
  LocalFirstPeopleRepository? get _local => switch (_repository) {
    final LocalFirstPeopleRepository local => local,
    _ => null,
  };

  Future<void> load() => _fetch(refreshing: false);

  Future<void> refresh() => _fetch(refreshing: true);

  Future<void> _fetch({required bool refreshing}) async {
    if (!ref.mounted) return;
    final account = _account;
    state = state.copyWith(
      isLoading: !refreshing && !state.loaded,
      isRefreshing: refreshing,
      clearError: true,
    );
    try {
      // Sending first means the pull below cannot be answered with a copy from
      // before what was just done here.
      if (refreshing) await _local?.send();
      if (!ref.mounted || account != _account) return;
      await _read();
    } on Object catch (error) {
      if (!ref.mounted || account != _account) return;
      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        // A refresh that fails over a list already on screen is a line, not a
        // wipe: the cached people are still the best answer available.
        error: describeNetworkFailure(error, whileDoing: 'loading your people'),
      );
      return;
    }
    if (!ref.mounted || account != _account) return;
    await _catchUp();
    if (!ref.mounted || account != _account) return;
    state = state.copyWith(isRefreshing: false);
  }

  /// Pulls what changed elsewhere, and reads again to show it.
  ///
  /// Behind the screen, which is already right. Not reaching the server is not
  /// something the owner has to be told: it only means nothing new arrived.
  Future<void> _catchUp() async {
    final local = _local;
    if (local == null) return;
    try {
      await local.pull();
    } on Object {
      // Deliberately swallowed. The queue reports its own trouble.
    }
    await _readQuietly();
  }

  Future<void> _readQuietly() async {
    try {
      await _read();
    } on Object {
      // The roster on screen is still the best answer available.
    }
  }

  /// Puts what the device now knows on screen.
  Future<void> _read() async {
    if (!ref.mounted) return;
    final read = ++_reads;
    while (true) {
      final changes = _changes;
      final people = await _repository.loadPeople();
      if (!ref.mounted || read != _reads) return;
      final renamed = await _renamedSince(people);
      if (!ref.mounted || read != _reads) return;
      if (changes != _changes) continue;
      state = state.copyWith(
        people: people,
        renamed: renamed,
        isLoading: false,
        loaded: true,
      );
      return;
    }
  }

  /// Follows anybody who has gone from [people] under the id on screen, but
  /// only because the server knows them by another.
  Future<Map<String, String>> _renamedSince(List<Person> people) async {
    final local = _local;
    if (local == null) return state.renamed;
    final present = {for (final person in people) person.id};
    final renamed = {...state.renamed};
    for (final person in state.people) {
      if (present.contains(person.id)) continue;
      final now = await local.resolve(person.id);
      if (now != person.id && present.contains(now)) renamed[person.id] = now;
    }
    return renamed;
  }

  Future<Person?> addPerson(PersonWrite write) async {
    Person? created;
    final ok = await _write('adding the person', () async {
      created = await _repository.createPerson(write: write);
      _apply(created!);
    });
    return ok ? created : null;
  }

  Future<bool> updatePerson({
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
  }) => _write('saving the person', () async {
    _apply(
      await _repository.updatePerson(
        id: id,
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
        connections: connections,
        archived: archived,
      ),
    );
  });

  Future<bool> setCloseness(String personId, Closeness? closeness) =>
      updatePerson(
        id: personId,
        closeness: closeness,
        clearCloseness: closeness == null,
      );

  Future<void> _lastLink = Future.value();

  /// Adds, changes, or removes one symmetric link.
  ///
  /// A link is stored on whichever endpoint already owns it. New links live on
  /// [firstPersonId], but the graph reads every list, so the choice has no
  /// visible direction and repeated edits never create a second edge.
  ///
  /// One at a time, because each write replaces somebody's whole list: a
  /// second one built before the first had landed would leave the first out.
  Future<bool> setConnection({
    required String firstPersonId,
    required String secondPersonId,
    required Closeness? closeness,
  }) {
    final result = _lastLink.then(
      (_) => _link(firstPersonId, secondPersonId, closeness),
    );
    _lastLink = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<bool> _link(
    String firstPersonId,
    String secondPersonId,
    Closeness? closeness,
  ) async {
    if (!ref.mounted) return false;
    final first = state.byId(firstPersonId);
    final second = state.byId(secondPersonId);
    if (first == null || second == null || first.id == second.id) return false;

    bool holds(Person person, Person other) =>
        person.connections.any((link) => link.personId == other.id);
    List<PersonConnection> without(Person person, Person other) => [
      for (final link in person.connections)
        if (link.personId != other.id) link,
    ];

    final (owner, other) = holds(second, first) && !holds(first, second)
        ? (second, first)
        : (first, second);

    final saved = await updatePerson(
      id: owner.id,
      connections: [
        ...without(owner, other),
        if (closeness != null)
          PersonConnection(personId: other.id, closeness: closeness),
      ],
    );
    // Two devices can each have stored it on their own side. The graph draws
    // the stronger of the two, so leaving the far one alone meant a link could
    // be neither removed nor weakened.
    if (!saved || !holds(other, owner)) return saved;
    return updatePerson(id: other.id, connections: without(other, owner));
  }

  Future<bool> deletePerson(String id) =>
      _write('removing the person', () async {
        await _repository.deletePerson(id);
        if (!ref.mounted) return;
        _changes += 1;
        final gone = state.byId(id)?.id;
        state = state.copyWith(
          people: [
            for (final person in state.people)
              if (person.id != gone) person,
          ],
        );
      });

  Future<bool> markSeen(String id, DateTime when) =>
      _write('recording the catch-up', () async {
        _apply(await _repository.markSeen(id, when));
      });

  /// Sets the date the owner says they last saw somebody, or clears it.
  ///
  /// Deliberately not [markSeen]. That write refuses to move the date
  /// backwards so a stale queued tap cannot undo a later sighting; this one is
  /// somebody typing a correction, and a correction that silently does nothing
  /// is worse than one that overwrites. What the screens read stays the newest
  /// of this date, a tagged block of time, and a shared bill — so setting an
  /// old date here never hides a dinner the app already knows about.
  Future<bool> setLastSeen(String id, DateTime? when) =>
      updatePerson(id: id, lastSeenAt: when, clearLastSeen: when == null);

  /// Keeps somebody on the record but out of every list.
  Future<bool> setArchived(String id, {required bool archived}) =>
      updatePerson(id: id, archived: archived);

  Future<bool> addNote(
    String personId, {
    required String body,
    bool pinned = false,
    String? happenedOn,
  }) => _write('saving the note', () async {
    _apply(
      await _repository.addNote(
        personId,
        body: body,
        pinned: pinned,
        happenedOn: happenedOn,
      ),
    );
  });

  Future<bool> setNotePinned(
    String personId, {
    required String noteId,
    required bool pinned,
  }) => _write('pinning the note', () async {
    _apply(
      await _repository.updateNote(personId, noteId: noteId, pinned: pinned),
    );
  });

  Future<bool> removeNote(String personId, String noteId) =>
      _write('removing the note', () async {
        _apply(await _repository.removeNote(personId, noteId));
      });

  Future<bool> addGift(String personId, {required String idea, String? url}) =>
      _write('saving the gift idea', () async {
        _apply(await _repository.addGift(personId, idea: idea, url: url));
      });

  Future<bool> setGiftGiven(
    String personId, {
    required String giftId,
    DateTime? givenAt,
  }) => _write('updating the gift idea', () async {
    _apply(
      await _repository.setGiftGiven(
        personId,
        giftId: giftId,
        givenAt: givenAt,
      ),
    );
  });

  Future<bool> removeGift(String personId, String giftId) =>
      _write('removing the gift idea', () async {
        _apply(await _repository.removeGift(personId, giftId));
      });

  /// The cities [query] might mean.
  ///
  /// Not routed through `_write`, and not held in the controller's state: this
  /// is a keystroke's worth of lookup that belongs to the sheet asking for it,
  /// and a failed search there is an offer to use the typed name — not the
  /// tab-wide error banner a failed write earns.
  Future<List<CityCandidate>> searchCities(String query) =>
      _repository.searchCities(query);

  /// [chosen] is the city picked from [searchCities], and null means the name
  /// is being taken as typed — which is what happens with no connection.
  Future<bool> addPlace(
    String personId, {
    required String label,
    required String city,
    String? country,
    CityCandidate? chosen,
    bool isPrimary = false,
  }) => _write('saving the place', () async {
    _apply(
      await _repository.addPlace(
        personId,
        label: label,
        city: chosen?.name ?? city,
        country: chosen?.countryCode ?? country,
        cityId: chosen?.id,
        latitude: chosen?.latitude,
        longitude: chosen?.longitude,
        isPrimary: isPrimary,
      ),
    );
  });

  Future<bool> removePlace(String personId, String placeId) =>
      _write('removing the place', () async {
        _apply(await _repository.removePlace(personId, placeId));
      });

  /// Asks for points on the cities that have none, then re-reads.
  ///
  /// Only cities that were typed rather than chosen need this — one picked
  /// from the search list arrives already pinned. Bounded per call, so it
  /// loops while there are more: a first sync of a contact book with twenty
  /// cities in it needs a few passes.
  Future<void> geocodePlaces({int maxRounds = 4}) async {
    for (var round = 0; round < maxRounds; round++) {
      final more = await _repository.geocodePendingPlaces();
      // Nothing the owner asked for, so nothing in the header says it is
      // happening: the pins simply appear.
      await _read();
      if (!ref.mounted || !more) return;
    }
  }

  /// Slots an updated person back into the list in place, so a screen never
  /// flickers through an empty state to show a changed name.
  void _apply(Person person) {
    if (!ref.mounted) return;
    _changes += 1;
    final existing = state.people.any((other) => other.id == person.id);
    state = state.copyWith(
      people: existing
          ? [
              for (final other in state.people)
                if (other.id == person.id) person else other,
            ]
          : [...state.people, person],
    );
  }

  Future<bool> _write(String action, Future<void> Function() body) async {
    try {
      await body();
      if (ref.mounted) state = state.copyWith(clearError: true);
      return true;
    } on Object catch (error) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        error: describeNetworkFailure(error, whileDoing: action),
      );
      return false;
    }
  }
}

/// Who the roster puts above itself: birthdays about to happen and people left
/// too long, in one short list.
///
/// Birthdays lead because they expire, but they never take every row while
/// somebody is overdue: a week with three birthdays must not be the week the
/// person nobody has seen for a year drops off the screen.
List<PeopleFocus> comingUp(
  List<UpcomingBirthday> birthdays,
  List<OverdueContact> overdue, {
  int limit = 3,
}) {
  final celebrating = {for (final birthday in birthdays) birthday.person.id};
  // One row per person: the birthday is the better reason to write to them.
  final waiting = [
    for (final contact in overdue)
      if (!celebrating.contains(contact.person.id)) contact,
  ];
  final held = waiting.isEmpty
      ? 0
      : (limit - birthdays.length).clamp(1, waiting.length);
  final leading = birthdays.take(limit - held).toList();
  return [
    for (final birthday in leading) BirthdayFocus(birthday),
    for (final contact in waiting.take(limit - leading.length))
      ReconnectFocus(contact),
  ];
}

/// The screen's derived view of the roster, recomputed only when the people or
/// the day actually change.
final comingUpProvider = Provider<List<PeopleFocus>>((ref) {
  final people = ref.watch(peopleControllerProvider).listed;
  return comingUp(
    upcomingBirthdays(people, ref.watch(peopleNowProvider), within: 30),
    ref.watch(overdueContactsProvider),
  );
});

final overdueContactsProvider = Provider<List<OverdueContact>>((ref) {
  final people = ref.watch(peopleControllerProvider).listed;
  return overdueContacts(
    people,
    ref.watch(peopleNowProvider),
    // A dinner logged on the timeline counts as having seen them, which is the
    // whole point of tagging it.
    lastSeen: ref.watch(lastSeenProvider),
  );
});

final upcomingBirthdaysProvider = Provider<List<UpcomingBirthday>>((ref) {
  final people = ref.watch(peopleControllerProvider).listed;
  return upcomingBirthdays(people, ref.watch(peopleNowProvider));
});

final peopleByCityProvider = Provider<List<PeopleInCity>>(
  (ref) => peopleByCity(ref.watch(peopleControllerProvider).listed),
);
