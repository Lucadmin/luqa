import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/network/luqa_api_client.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/auth/application/auth_controller.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/application/money_sync_engine.dart';
import 'package:luqa/features/money/data/money_local_store.dart';
import 'package:luqa/features/money/data/money_outbox.dart';
import 'package:luqa/features/money/data/money_providers.dart';
import 'package:luqa/features/money/data/money_repository.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/data/people_providers.dart';
import 'package:luqa/features/people/data/people_repository.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa_api/api.dart' as api;

import '../../helpers/fake_money_repository.dart';
import '../../helpers/in_memory_people_repository.dart';
import '../../helpers/pump_luqa.dart';
import '../../helpers/test_store.dart';

class _MemoryOutbox implements Outbox<MoneyMutation> {
  List<MoneyMutation> stored = const [];

  @override
  Future<List<MoneyMutation>> read() async => stored;

  @override
  Future<void> write(List<MoneyMutation> queue) async => stored = queue;
}

api.ApiException _noSignal() => api.ApiException.withInner(
  400,
  'connection failed',
  TimeoutException('offline'),
  StackTrace.current,
);

/// The server, as far as the people feed goes.
class _FeedApi implements LuqaApi {
  List<api.Person> rows = [];
  List<String> deleted = [];
  bool offline = false;
  int asked = 0;

  @override
  Future<api.SyncResponse> syncChanges({
    String? collections,
    int? limit,
    Map<String, String> cursors = const {},
  }) async {
    asked += 1;
    if (offline) throw _noSignal();
    return api.SyncResponse(
      settings: api.SyncSettings(
        currency: 'EUR',
        dayStartHour: 4,
        weekStartsOn: 1,
      ),
      collections: api.SyncCollections(
        people: api.Optional.present(
          api.PersonDelta(rows: rows, deleted: deleted, hasMore: false),
        ),
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw _noSignal();
}

api.Person _row(String id, String name) => api.Person(
  id: id,
  name: name,
  color: '#2563eb',
  emoji: null,
  defaultPercent: null,
  order: 0,
  archived: false,
  nickname: null,
  photoUrl: null,
  birthdayYear: null,
  birthdayMonth: null,
  birthdayDay: null,
  cadenceDays: null,
  closeness: null,
  lastSeenAt: null,
  googleResourceName: null,
);

/// A server that answers a create with somebody it already had.
class _RenamingMoney implements MoneyRepository {
  _RenamingMoney(this.feed);

  final _FeedApi feed;
  final inner = FakeMoneyRepository.sample();

  @override
  Future<Person> createPerson({String? id, required PersonWrite write}) async {
    if (feed.offline) throw _noSignal();
    return Person(
      id: 'server-${write.name.toLowerCase()}',
      name: write.name,
      colorValue: write.colorValue,
      emoji: null,
      defaultPercent: null,
      order: 0,
      archived: false,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw _noSignal();
}

/// The People stack minus the widgets: real controller, repository, store and
/// engine, with only the network faked.
class _Stack {
  _Stack() {
    local = MoneyLocalStore(namespace: 'user-a', store: openTestStore());
    container = ProviderContainer(
      overrides: [
        luqaApiProvider.overrideWithValue(feed),
        remoteMoneyRepositoryProvider.overrideWithValue(_RenamingMoney(feed)),
        moneyOutboxProvider.overrideWithValue(_MemoryOutbox()),
        moneyDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
        moneyLocalStoreProvider.overrideWithValue(local),
        authControllerProvider.overrideWith(FixedAuthController.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(peopleControllerProvider, (_, _) {});
  }

  final feed = _FeedApi();
  late final MoneyLocalStore local;
  late final ProviderContainer container;

  PeopleController get people =>
      container.read(peopleControllerProvider.notifier);
  PeopleState get state => container.read(peopleControllerProvider);
}

Future<void> _until(bool Function() done, String what) async {
  for (var i = 0; i < 300; i += 1) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('never happened: $what');
}

Person _person(String id, {List<PersonConnection> connections = const []}) =>
    Person(
      id: id,
      name: id,
      colorValue: 0xFF2563EB,
      emoji: null,
      defaultPercent: null,
      order: 0,
      archived: false,
      closeness: Closeness.close,
      connections: connections,
    );

/// Holds a connection write open for a moment, as a disk does.
class _SlowPeople extends InMemoryPeopleRepository {
  _SlowPeople({super.seed});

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
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return super.updatePerson(id: id, connections: connections);
  }
}

ProviderContainer _over(PeopleRepository repository) {
  final container = ProviderContainer(
    overrides: [
      peopleRepositoryProvider.overrideWithValue(repository),
      moneyLocalStoreProvider.overrideWithValue(null),
      moneyOutboxProvider.overrideWithValue(const NullOutbox()),
      moneyDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
      authControllerProvider.overrideWith(FixedAuthController.new),
    ],
  );
  addTearDown(container.dispose);
  container.listen(peopleControllerProvider, (_, _) {});
  return container;
}

final _accountProvider = NotifierProvider<_Account, PeopleRepository>(
  _Account.new,
);

class _Account extends Notifier<PeopleRepository> {
  @override
  PeopleRepository build() =>
      InMemoryPeopleRepository(seed: [_person('first-account')]);

  void change(PeopleRepository next) => state = next;
}

void main() {
  group('what the server knows reaches the screen', () {
    test('on the very first launch, without being asked twice', () async {
      // The roster was read, then the pull ran, and nothing looked again: a
      // new phone said "Nobody yet" with everybody already in its database.
      final stack = _Stack()..feed.rows = [_row('mira', 'Mira')];
      await _until(
        () => stack.state.people.isNotEmpty,
        'the pulled people showing',
      );
      expect(stack.state.people.single.name, 'Mira');
    });

    test('pulling to refresh shows what the refresh brought', () async {
      final stack = _Stack();
      await _until(() => stack.state.loaded, 'the first load');
      await _until(() => stack.feed.asked > 0, 'the first pull');

      stack.feed.rows = [_row('mira', 'Mira')];
      await stack.people.refresh();
      expect(stack.state.people.single.name, 'Mira');
      expect(stack.state.isRefreshing, isFalse);

      stack.feed
        ..rows = []
        ..deleted = ['mira'];
      await stack.people.refresh();
      expect(stack.state.people, isEmpty);
    });

    test('no signal leaves the roster alone and says nothing', () async {
      final stack = _Stack()..feed.rows = [_row('mira', 'Mira')];
      await _until(() => stack.state.people.isNotEmpty, 'the first pull');
      stack.feed.offline = true;
      await stack.people.refresh();
      expect(stack.state.people, hasLength(1));
      expect(stack.state.error, isNull);
      expect(stack.state.isRefreshing, isFalse);
    });
  });

  test(
    'somebody the server already had is still the person on screen',
    () async {
      // Created here under an invented id, matched there by name. The page that
      // was opened on the invented id said "no longer on your list".
      final stack = _Stack()..feed.offline = true;
      await _until(() => stack.state.loaded, 'the first load');
      final created = await stack.people.addPerson(
        const PersonWrite(name: 'Mira', colorValue: 0xFF2563EB),
      );
      stack.feed.offline = false;
      await stack.container.read(moneySyncEngineProvider.notifier).sync();
      await _until(
        () => stack.state.people.any((person) => person.id == 'server-mira'),
        'the new id arriving',
      );

      expect(stack.state.byId(created!.id)?.id, 'server-mira');
      expect(await stack.people.addNote(created.id, body: 'Ceramics'), isTrue);
      expect(stack.state.people.single.notes, hasLength(1));
    },
  );

  test('somebody added from the Money tab is on the roster too', () async {
    final stack = _Stack()..feed.offline = true;
    await _until(() => stack.state.loaded, 'the first load');
    final money = stack.container.read(moneyControllerProvider.notifier);
    await _until(
      () => stack.container.read(moneyControllerProvider).overview != null,
      'the money tab loading',
    );
    await money.addPerson(
      const PersonWrite(name: 'Mira', colorValue: 0xFF2563EB),
    );
    await _until(() => stack.state.people.isNotEmpty, 'Mira showing');
  });

  test(
    'signing in as somebody else does not show the last one\'s people',
    () async {
      final container = ProviderContainer(
        overrides: [
          peopleRepositoryProvider.overrideWith(
            (ref) => ref.watch(_accountProvider),
          ),
          moneyLocalStoreProvider.overrideWithValue(null),
          moneyOutboxProvider.overrideWithValue(const NullOutbox()),
          moneyDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
          authControllerProvider.overrideWith(FixedAuthController.new),
        ],
      );
      addTearDown(container.dispose);
      container.listen(peopleControllerProvider, (_, _) {});
      PeopleState state() => container.read(peopleControllerProvider);
      await _until(() => state().loaded, 'the first account loading');

      container
          .read(_accountProvider.notifier)
          .change(InMemoryPeopleRepository(seed: [_person('second-account')]));
      await _until(
        () => state().loaded && state().byId('second-account') != null,
        'the second account loading',
      );
      expect(state().byId('first-account'), isNull);
    },
  );

  group('links between two people', () {
    const close = Closeness.close;

    test('removing one removes it from whichever ends hold it', () async {
      // Two phones each stored the link on their own side. Removing it from
      // one left the other, and the line stayed on the graph.
      final repository = InMemoryPeopleRepository(
        seed: [
          _person(
            'ada',
            connections: const [
              PersonConnection(personId: 'bea', closeness: close),
            ],
          ),
          _person(
            'bea',
            connections: const [
              PersonConnection(personId: 'ada', closeness: close),
            ],
          ),
        ],
      );
      final container = _over(repository);
      final people = container.read(peopleControllerProvider.notifier);
      await _until(
        () => container.read(peopleControllerProvider).loaded,
        'loading',
      );

      expect(
        await people.setConnection(
          firstPersonId: 'ada',
          secondPersonId: 'bea',
          closeness: null,
        ),
        isTrue,
      );
      for (final person in await repository.loadPeople()) {
        expect(person.connections, isEmpty, reason: person.id);
      }
    });

    test('lowering one lowers it, whichever end was higher', () async {
      final repository = InMemoryPeopleRepository(
        seed: [
          _person(
            'ada',
            connections: const [
              PersonConnection(personId: 'bea', closeness: close),
            ],
          ),
          _person(
            'bea',
            connections: const [
              PersonConnection(personId: 'ada', closeness: close),
            ],
          ),
        ],
      );
      final container = _over(repository);
      await _until(
        () => container.read(peopleControllerProvider).loaded,
        'loading',
      );
      await container
          .read(peopleControllerProvider.notifier)
          .setConnection(
            firstPersonId: 'bea',
            secondPersonId: 'ada',
            closeness: Closeness.familiar,
          );
      final left = [
        for (final person in await repository.loadPeople())
          ...person.connections,
      ];
      expect(left.single.closeness, Closeness.familiar);
    });

    test('two made in quick succession are both kept', () async {
      // Each write replaces the whole list, so the second was built from a
      // list that did not have the first in it yet.
      final repository = _SlowPeople(
        seed: [_person('ada'), _person('bea'), _person('cleo')],
      );
      final container = _over(repository);
      final people = container.read(peopleControllerProvider.notifier);
      await _until(
        () => container.read(peopleControllerProvider).loaded,
        'loading',
      );
      await Future.wait([
        people.setConnection(
          firstPersonId: 'ada',
          secondPersonId: 'bea',
          closeness: close,
        ),
        people.setConnection(
          firstPersonId: 'ada',
          secondPersonId: 'cleo',
          closeness: close,
        ),
      ]);
      expect((await repository.loadPerson('ada')).connections, hasLength(2));
    });
  });
}
