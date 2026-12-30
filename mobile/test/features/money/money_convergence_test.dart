import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/storage/luqa_store.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/auth/application/auth_controller.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/application/money_sync_engine.dart';
import 'package:luqa/features/money/application/person_ledger_provider.dart';
import 'package:luqa/features/money/data/money_local_store.dart';
import 'package:luqa/features/money/data/money_outbox.dart';
import 'package:luqa/features/money/data/money_providers.dart';
import 'package:luqa/features/money/data/money_repository.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/money/domain/money_split.dart';
import 'package:luqa/features/people/data/people_providers.dart';
import 'package:luqa/features/people/data/people_repository.dart'
    show PeopleRepository;
import 'package:luqa_api/api.dart' as api;

import '../../helpers/pump_luqa.dart';
import '../../helpers/test_store.dart';
import 'support/model_money_server.dart';

/// One phone, whole: the real controller, repository, queue and tables, with
/// only the wire replaced — by a server that keeps the real one's rules.
///
/// Every test here ends the same way, because it is the only thing that
/// matters about a local-first ledger: once the two have finished talking, the
/// phone and the server agree, and what the user did is what they agree on.
class _Phone {
  _Phone(this.server, {LuqaStore? store}) : store = store ?? openTestStore() {
    local = MoneyLocalStore(namespace: 'user-a', store: this.store);
    container = ProviderContainer(
      overrides: [
        luqaApiProvider.overrideWithValue(server),
        moneyLocalStoreProvider.overrideWithValue(local),
        moneyOutboxProvider.overrideWithValue(
          SqliteMoneyOutbox(namespace: 'user-a', store: this.store),
        ),
        moneyDiscardLogProvider.overrideWithValue(
          SqliteDiscardLog(
            key: 'money',
            namespace: 'user-a',
            store: this.store,
          ),
        ),
        moneyNowProvider.overrideWithValue(DateTime(2026, 8, 27, 12)),
        authControllerProvider.overrideWith(FixedAuthController.new),
      ],
    );
    addTearDown(container.dispose);
  }

  final ModelMoneyServer server;
  final LuqaStore store;
  late final MoneyLocalStore local;
  late final ProviderContainer container;

  MoneyController get money => container.read(moneyControllerProvider.notifier);

  MoneyState get state => container.read(moneyControllerProvider);

  MoneySyncEngine get engine =>
      container.read(moneySyncEngineProvider.notifier);

  MoneyRepository get repository => container.read(moneyRepositoryProvider);

  PeopleRepository get people => container.read(peopleRepositoryProvider);

  /// Lets everything already started finish. sqlite answers on real time, so
  /// this waits for quiet rather than counting turns.
  Future<void> settle() async {
    for (var i = 0; i < 25; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  Future<void> open() async {
    container.listen(moneyControllerProvider, (_, _) {});
    await settle();
  }

  /// Signal is back: send what is queued, then hear what changed.
  Future<void> reconnect() async {
    server.offline = false;
    await engine.sync();
    await money.load(refresh: true);
    await settle();
  }

  Future<List<Expense>> bills() async =>
      (await repository.loadExpenses(limit: 100)).expenses;

  int balance(String personId) =>
      state.overview!.balanceOf(personId)!.balanceCents;
}

ExpenseWrite _dinner({
  int amountCents = 3000,
  String description = 'Dinner',
  List<String> personIds = const ['mira'],
  String? groupId,
  String? paidBy,
}) => ExpenseWrite(
  description: description,
  amountCents: amountCents,
  dateKey: '2026-08-27',
  paidByPersonId: paidBy,
  groupId: groupId,
  splitMode: SplitMode.equal,
  includeMe: true,
  participants: [for (final id in personIds) SplitParticipant(personId: id)],
  notes: '',
);

PersonWrite _someone(String name) => PersonWrite(
  name: name,
  colorValue: 0xFF2563EB,
  emoji: null,
  defaultPercent: null,
);

void main() {
  late ModelMoneyServer server;

  setUp(() {
    server = ModelMoneyServer()
      ..seedPerson('mira', 'Mira')
      ..seedPerson('jonas', 'Jonas');
  });

  Future<_Phone> openPhone() async {
    final phone = _Phone(server);
    await phone.open();
    return phone;
  }

  group('a request that is still in the air', () {
    test('an edit made while the bill is being created is not lost', () async {
      final phone = await openPhone();
      final gate = server.hold = Completer<void>();
      await phone.money.saveExpense(write: _dinner(amountCents: 3000));
      await phone.settle();
      final id = (await phone.bills()).single.id;

      // The create is on its way when the amount is corrected.
      await phone.money.saveExpense(id: id, write: _dinner(amountCents: 5000));
      gate.complete();
      await phone.settle();
      await phone.reconnect();

      expect(server.expenses[id]!.value.amountCents, 5000);
      expect((await phone.bills()).single.amountCents, 5000);
      expect(phone.balance('mira'), 2500);
    });

    test('a bill deleted while it is being created stays deleted', () async {
      final phone = await openPhone();
      final gate = server.hold = Completer<void>();
      await phone.money.saveExpense(write: _dinner());
      await phone.settle();
      final id = (await phone.bills()).single.id;

      await phone.money.deleteExpense(id);
      gate.complete();
      await phone.settle();
      await phone.reconnect();

      expect(server.expenses[id]!.alive, isFalse);
      expect(await phone.bills(), isEmpty);
      expect(phone.balance('mira'), 0);
    });

    test('a payback undone while it is being recorded stays undone', () async {
      final phone = await openPhone();
      final gate = server.hold = Completer<void>();
      final settlement = await phone.repository.createSettlement(
        write: const SettlementWrite(
          personId: 'mira',
          amountCents: 1000,
          direction: SettlementDirection.toMe,
          dateKey: '2026-08-27',
          notes: '',
        ),
      );
      await phone.settle();

      await phone.repository.deleteSettlement(settlement.id);
      gate.complete();
      await phone.settle();
      await phone.reconnect();

      expect(phone.balance('mira'), 0);
    });

    test('an edit survives the create whose answer was lost', () async {
      // The bill landed; the phone never heard. The retry is answered with the
      // row as it was, so an edit folded into that retry is thrown away.
      final phone = await openPhone();
      server.loseNextResponse = true;
      await phone.money.saveExpense(write: _dinner(amountCents: 3000));
      await phone.settle();
      final id = (await phone.bills()).single.id;

      await phone.money.saveExpense(id: id, write: _dinner(amountCents: 5000));
      await phone.settle();
      await phone.reconnect();

      expect(server.expenses, hasLength(1));
      expect(server.expenses[id]!.value.amountCents, 5000);
      expect((await phone.bills()).single.amountCents, 5000);
    });

    test('a delete survives the create whose answer was lost', () async {
      final phone = await openPhone();
      server.loseNextResponse = true;
      await phone.money.saveExpense(write: _dinner());
      await phone.settle();
      final id = (await phone.bills()).single.id;

      await phone.money.deleteExpense(id);
      await phone.settle();
      await phone.reconnect();

      expect(server.expenses[id]!.alive, isFalse);
      expect(await phone.bills(), isEmpty);
    });

    test('a bill let past a stuck write still belongs to the server', () async {
      final phone = await openPhone();
      server.broken = 'createPerson';
      await phone.repository.createPerson(write: _someone('Nora'));
      await phone.money.saveExpense(write: _dinner());
      for (var attempt = 0; attempt < 4; attempt++) {
        await phone.engine.sync();
      }
      expect(phone.engine.pending.single, isA<CreatePerson>());
      final id = (await phone.bills()).single.id;

      // Deleted in the browser. A row still marked as unsent would shrug it off.
      await server.deleteExpense(id);
      await phone.money.load(refresh: true);
      await phone.settle();

      expect(await phone.bills(), isEmpty);
    });

    test('a newer edit is not overwritten while it waits its turn', () async {
      final phone = await openPhone();
      await phone.money.saveExpense(write: _dinner(amountCents: 3000));
      await phone.settle();
      final id = (await phone.bills()).single.id;

      final gate = server.hold = Completer<void>();
      await phone.money.saveExpense(id: id, write: _dinner(amountCents: 4000));
      await phone.settle();
      await phone.money.saveExpense(id: id, write: _dinner(amountCents: 5000));
      // The first edit lands and then the signal goes, with the second still
      // queued. A pull that got through in between must not undo it.
      gate.complete();
      server.hold = Completer<void>();
      await phone.settle();
      await phone.money.load(refresh: true);

      expect((await phone.bills()).single.amountCents, 5000);
    });

    test('several offline notes stay on screen while they send', () async {
      server.offline = true;
      final phone = await openPhone();
      server.offline = false;
      await phone.money.load(refresh: true);
      server.offline = true;
      await phone.repository.updatePerson(id: 'mira', name: 'Mira K');
      await phone.repository.updatePerson(id: 'mira', defaultPercent: 30);
      await phone.settle();
      final mira = (await phone.local.people()).firstWhere(
        (person) => person.id == 'mira',
      );
      expect(mira.name, 'Mira K');
      expect(mira.defaultPercent, 30);
      await phone.reconnect();
      expect(server.people['mira']!.value.name, 'Mira K');
      expect(server.people['mira']!.value.defaultPercent, 30);
    });
  });

  group('someone the server already knows', () {
    test(
      'adding a person the phone hears about first does not jam the queue',
      () async {
        // Added on the web while this phone was away, and then again here. The
        // pull brings the web's Mira in before the queue gets to send ours.
        server.offline = true;
        final phone = await openPhone();
        final ours = (await phone.money.addPerson(_someone('Ines')))!;
        await phone.money.saveExpense(write: _dinner(personIds: [ours.id]));
        server
          ..seedPerson('server-ines', 'Ines')
          ..offline = false;
        await phone.money.load(refresh: true);
        await phone.reconnect();

        expect(phone.state.pendingWrites, 0);
        expect(phone.state.discarded, isEmpty);
        final ines = [
          for (final balance in phone.state.overview!.people)
            if (balance.person.name == 'Ines') balance,
        ];
        expect(ines.single.id, 'server-ines');
        expect(ines.single.balanceCents, 1500);
      },
    );

    test(
      'a group with a name the phone hears about first does not jam it',
      () async {
        server.offline = true;
        final phone = await openPhone();
        final ours = (await phone.money.addGroup(
          const GroupWrite(
            name: 'Lisbon',
            colorValue: 0xFF15803D,
            emoji: null,
            memberIds: [],
          ),
        ))!;
        await phone.money.saveExpense(
          write: _dinner(personIds: const [], groupId: ours.id),
        );
        server
          ..seedGroup('server-lisbon', 'Lisbon', ['mira'])
          ..offline = false;
        await phone.money.load(refresh: true);
        await phone.reconnect();

        expect(phone.state.pendingWrites, 0);
        expect(phone.state.discarded, isEmpty);
        expect(phone.state.overview!.groups.single.id, 'server-lisbon');
        expect(phone.state.overview!.groups.single.memberIds, ['mira']);
        expect((await phone.bills()).single.groupId, 'server-lisbon');
      },
    );

    test('a bill saved from a sheet still holding the old id lands', () async {
      // "Someone new", typed into an open composer: the person is sent and
      // renamed before the bill they are on is saved.
      final phone = await openPhone();
      server.seedPerson('server-ines', 'Ines');
      final ours = (await phone.money.addPerson(_someone('Ines')))!;
      await phone.reconnect();
      expect(ours.id, isNot('server-ines'));

      await phone.money.saveExpense(
        write: _dinner(personIds: [ours.id], paidBy: ours.id),
      );
      await phone.reconnect();

      expect(phone.state.discarded, isEmpty);
      expect(server.expenses.values.single.value.paidByPersonId, 'server-ines');
      expect(phone.balance('server-ines'), -1500);
    });

    test('both ids of one person on a bill are one person', () async {
      final phone = await openPhone();
      server.seedPerson('server-ines', 'Ines');
      final ours = (await phone.money.addPerson(_someone('Ines')))!;
      await phone.reconnect();

      await phone.money.saveExpense(
        write: _dinner(personIds: [ours.id, 'server-ines']),
      );
      await phone.reconnect();

      expect(phone.state.discarded, isEmpty);
      expect(phone.balance('server-ines'), 1500);
    });

    test('their screen survives the rename', () async {
      final phone = await openPhone();
      server.seedPerson('server-ines', 'Ines');
      final ours = (await phone.money.addPerson(_someone('Ines')))!;
      await phone.reconnect();

      final ledger = await phone.repository.loadLedger(ours.id);
      expect(ledger.person.id, 'server-ines');
    });
  });

  group('writes that depend on each other', () {
    test('adding somebody new to an unsent bill keeps the bill', () async {
      server.offline = true;
      final phone = await openPhone();
      final first = await phone.repository.createExpense(
        write: _dinner(personIds: const []),
      );
      final ines = await phone.repository.createPerson(write: _someone('Ines'));
      await phone.repository.updateExpense(
        first.id,
        _dinner(personIds: [ines.id]),
      );
      await phone.reconnect();

      expect(phone.state.discarded, isEmpty);
      expect(server.expenses[first.id]!.value.shares.single.personId, ines.id);
    });

    test('adding somebody new to an unsent group keeps the group', () async {
      server.offline = true;
      final phone = await openPhone();
      final group = await phone.repository.createGroup(
        write: const GroupWrite(
          name: 'Lisbon',
          colorValue: 0xFF15803D,
          emoji: null,
          memberIds: [],
        ),
      );
      final ines = await phone.repository.createPerson(write: _someone('Ines'));
      await phone.repository.updateGroup(id: group.id, memberIds: [ines.id]);
      await phone.reconnect();

      expect(phone.state.discarded, isEmpty);
      expect(server.groups[group.id]!.value.memberIds, [ines.id]);
    });

    test('removing somebody who is on an unsent bill keeps the bill', () async {
      server.offline = true;
      final phone = await openPhone();
      final ines = await phone.repository.createPerson(write: _someone('Ines'));
      final bill = await phone.repository.createExpense(
        write: _dinner(personIds: [ines.id]),
      );
      await phone.repository.deletePerson(ines.id);
      await phone.reconnect();

      expect(phone.state.discarded, isEmpty);
      expect(server.expenses[bill.id]!.alive, isTrue);
      expect(phone.balance(ines.id), 1500);
    });

    test('deleting an unsent group keeps the bills filed under it', () async {
      server.offline = true;
      final phone = await openPhone();
      final group = await phone.repository.createGroup(
        write: const GroupWrite(
          name: 'Lisbon',
          colorValue: 0xFF15803D,
          emoji: null,
          memberIds: [],
        ),
      );
      await phone.repository.createExpense(
        write: _dinner(personIds: const [], groupId: group.id),
      );
      await phone.repository.deleteGroup(group.id);
      await phone.reconnect();

      expect(phone.state.discarded, isEmpty);
      expect((await phone.bills()).single.description, 'Dinner');
    });

    test('a bill from a deleted group can still be edited', () async {
      server
        ..seedGroup('flat', 'The flat', ['mira'])
        ..seedExpense(
          api.Expense(
            id: 'rent-0001',
            description: 'Rent',
            amountCents: 2000,
            date: '2026-08-01',
            paidByPersonId: null,
            groupId: 'flat',
            splitMode: api.SplitMode.EQUAL,
            myShareCents: 1000,
            notes: '',
            shares: [
              api.ExpenseShare(
                personId: 'mira',
                amountCents: 1000,
                percentBp: 5000,
                gifted: false,
              ),
            ],
            createdAt: DateTime.utc(2026, 8),
          ),
        );
      final phone = await openPhone();
      await phone.money.deleteGroup('flat');
      await phone.reconnect();

      await phone.money.saveExpense(
        id: 'rent-0001',
        write: _dinner(amountCents: 4000, groupId: 'flat'),
      );
      await phone.reconnect();

      expect(phone.state.discarded, isEmpty);
      expect(server.expenses['rent-0001']!.value.amountCents, 4000);
    });

    test(
      'a group can be edited after one of its members was removed',
      () async {
        server.seedGroup('flat', 'The flat', ['mira', 'jonas']);
        final phone = await openPhone();
        await phone.money.deletePerson('jonas');
        await phone.reconnect();

        // The editor opens on whoever the phone thinks is in the group.
        final group = phone.state.overview!.groups.single;
        await phone.money.updateGroup(
          id: group.id,
          name: 'The old flat',
          memberIds: group.memberIds,
        );
        await phone.reconnect();

        expect(phone.state.discarded, isEmpty);
        expect(server.groups['flat']!.value.name, 'The old flat');
      },
    );
  });

  group('a write the server refused', () {
    test('a refused bill leaves the balances with it', () async {
      final phone = await openPhone();
      await phone.money.saveExpense(
        write: _dinner(personIds: const ['mira', 'ghost']),
      );
      await phone.reconnect();

      // The notice says it was not saved. If the row stayed, entering it again
      // — which is what the notice is for — would charge Mira twice.
      expect(phone.state.discarded, hasLength(1));
      expect(await phone.bills(), isEmpty);
      expect(phone.balance('mira'), 0);
    });

    test('a refused edit puts back the bill the server has', () async {
      final phone = await openPhone();
      await phone.money.saveExpense(write: _dinner(amountCents: 3000));
      await phone.reconnect();
      final id = (await phone.bills()).single.id;

      await phone.money.saveExpense(
        id: id,
        write: _dinner(amountCents: 9000, personIds: const ['mira', 'ghost']),
      );
      await phone.reconnect();

      expect(phone.state.discarded, hasLength(1));
      expect((await phone.bills()).single.amountCents, 3000);
      expect(phone.balance('mira'), 1500);
    });

    test(
      'a bill filed under a group deleted in the browser still lands',
      () async {
        server.seedGroup('flat', 'The flat', ['mira']);
        final phone = await openPhone();
        server.offline = true;
        await phone.money.saveExpense(write: _dinner(groupId: 'flat'));
        server.offline = false;
        await server.deleteGroup('flat');
        await phone.reconnect();

        expect(phone.state.discarded, isEmpty);
        expect(server.expenses.values.single.value.groupId, isNull);
        expect(phone.balance('mira'), 1500);
      },
    );

    test('a refused rename puts back the name the server has', () async {
      final phone = await openPhone();
      await phone.money.updatePerson(id: 'mira', name: 'Jonas');
      await phone.reconnect();

      expect(phone.state.discarded, hasLength(1));
      expect(phone.state.overview!.nameOf('mira'), 'Mira');
    });

    test(
      'an edit to a bill deleted elsewhere does not keep it alive',
      () async {
        final phone = await openPhone();
        await phone.money.saveExpense(write: _dinner());
        await phone.reconnect();
        final id = (await phone.bills()).single.id;

        server.offline = true;
        await phone.money.saveExpense(
          id: id,
          write: _dinner(amountCents: 5000),
        );
        server.offline = false;
        await server.deleteExpense(id);
        await phone.money.load(refresh: true);
        await phone.reconnect();

        expect(phone.state.discarded, hasLength(1));
        expect(await phone.bills(), isEmpty);
        expect(phone.balance('mira'), 0);
      },
    );
  });

  group('a person', () {
    test(
      'keeps the birthday, nickname and rhythm they were added with',
      () async {
        final phone = await openPhone();
        await phone.people.createPerson(
          write: const PersonWrite(
            name: 'Ines',
            colorValue: 0xFF2563EB,
            emoji: null,
            defaultPercent: null,
            nickname: 'Ina',
            birthday: Birthday(month: 2, day: 29, year: 1996),
            cadenceDays: 30,
          ),
        );
        await phone.reconnect();

        final sent = server.personCreates.single;
        expect(sent.nickname.orElse(null), 'Ina');
        expect(sent.birthdayYear.orElse(null), 1996);
        expect(sent.birthdayMonth.orElse(null), 2);
        expect(sent.birthdayDay.orElse(null), 29);
        expect(sent.cadenceDays.orElse(null), 30);
      },
    );

    test(
      'archived before they were ever sent, is archived there too',
      () async {
        server.offline = true;
        final phone = await openPhone();
        final ines = await phone.repository.createPerson(
          write: _someone('Ines'),
        );
        await phone.repository.updatePerson(id: ines.id, archived: true);
        await phone.reconnect();

        expect(server.people[ines.id]!.value.archived, isTrue);
      },
    );

    test('removed with a balance keeps the balance, even offline', () async {
      final phone = await openPhone();
      await phone.money.saveExpense(write: _dinner());
      await phone.reconnect();
      expect(phone.state.overview!.netCents, 1500);

      server.offline = true;
      await phone.money.deletePerson('mira');
      await phone.settle();

      // What the dialog promised: archived, with their bills and balance.
      expect(phone.state.overview!.netCents, 1500);
      expect(phone.state.overview!.personById('mira')!.archived, isTrue);
      await phone.reconnect();
      expect(phone.state.overview!.netCents, 1500);
      expect(phone.state.overview!.personById('mira')!.archived, isTrue);
    });

    test('removed with nothing attached is gone', () async {
      final phone = await openPhone();
      await phone.money.deletePerson('jonas');
      await phone.reconnect();
      expect(phone.state.overview!.personById('jonas'), isNull);
      expect(server.people['jonas']!.alive, isFalse);
    });

    test('added on the People tab offline shows up in Money', () async {
      final phone = await openPhone();
      server.offline = true;
      await phone.people.createPerson(write: _someone('Ines'));
      await phone.settle();

      expect(
        phone.state.overview!.people.map((balance) => balance.person.name),
        contains('Ines'),
      );
    });
  });

  group('what the screen shows', () {
    test('a ledger moves with a payback recorded offline', () async {
      final phone = await openPhone();
      await phone.money.saveExpense(write: _dinner());
      await phone.reconnect();
      phone.container.listen(personLedgerProvider('mira'), (_, _) {});
      await phone.settle();
      expect(
        phone.container.read(personLedgerProvider('mira')).value!.balanceCents,
        1500,
      );

      server.offline = true;
      await phone.money.settleUp(
        const SettlementWrite(
          personId: 'mira',
          amountCents: 1500,
          direction: SettlementDirection.toMe,
          dateKey: '2026-08-27',
          notes: '',
        ),
      );
      await phone.settle();

      // Still showing 15.00 here is an invitation to record it twice.
      expect(
        phone.container.read(personLedgerProvider('mira')).value!.balanceCents,
        0,
      );
    });

    test('a loss is still reported when the tab is opened later', () async {
      final store = openTestStore();
      await SqliteDiscardLog(
        key: 'money',
        namespace: 'user-a',
        store: store,
      ).write([
        DiscardedWrite(
          description: 'the 42.50 Dinner',
          reason: 'Unknown person.',
          discardedAt: DateTime(2026, 8, 27),
        ),
      ]);
      final phone = _Phone(server, store: store);
      // The queue is started by the app shell, long before anybody opens the
      // money tab.
      await phone.engine.ready;
      await phone.settle();

      await phone.open();

      expect(phone.state.discarded, hasLength(1));
    });

    test('a first sync that fails is not "all settled up"', () async {
      server.offline = true;
      final phone = await openPhone();
      expect(phone.state.error, isNotNull);

      await phone.reconnect();
      expect(phone.state.error, isNull);
      expect(phone.state.overview!.people, hasLength(2));

      // Once there is something to show, being offline is not an error.
      server.offline = true;
      await phone.money.load(refresh: true);
      expect(phone.state.error, isNull);
    });

    Future<_Phone> withHistory(int count) async {
      final phone = await openPhone();
      await phone.local.applyExpenses([
        for (var i = 0; i < count; i++)
          Expense(
            id: 'old-${i.toString().padLeft(4, '0')}',
            description: 'Bill $i',
            amountCents: 1000,
            dateKey: moneyDateKey(DateTime(2026, 8, 26 - i)),
            paidByPersonId: null,
            groupId: null,
            splitMode: SplitMode.equal,
            myShareCents: 1000,
            notes: '',
            shares: const [],
            createdAt: DateTime(2026, 8, 26 - i, 12),
          ),
      ], const []);
      await phone.money.load();
      return phone;
    }

    List<String> days(_Phone phone) => [
      for (final expense in phone.state.expenses) expense.dateKey,
    ];

    test(
      'a refresh does not fold the feed back up to its first page',
      () async {
        final phone = await withHistory(50);
        await phone.money.loadMore();
        expect(phone.state.expenses, hasLength(40));

        await phone.money.load(refresh: true);

        expect(phone.state.expenses, hasLength(40));
        await phone.money.loadMore();
        expect(phone.state.expenses, hasLength(50));
        expect(phone.state.hasMore, isFalse);
      },
    );

    test('a page asked for before a refresh is not added after it', () async {
      final phone = await withHistory(50);
      final older = phone.money.loadMore();
      // While that page is on its way a bill from today arrives and pushes the
      // last one on screen off the end of it.
      await phone.local.putExpense(
        Expense(
          id: 'new',
          description: 'New',
          amountCents: 1000,
          dateKey: '2026-08-27',
          paidByPersonId: null,
          groupId: null,
          splitMode: SplitMode.equal,
          myShareCents: 1000,
          notes: '',
          shares: const [],
          createdAt: DateTime(2026, 8, 27),
        ),
      );
      await phone.money.load(refresh: true);
      await older;
      while (phone.state.hasMore) {
        await phone.money.loadMore();
      }
      expect(phone.state.isLoadingMore, isFalse);
      expect(phone.state.expenses, hasLength(51));
    });

    test(
      'a bill dated before the loaded pages takes its place in order',
      () async {
        final phone = await withHistory(50);
        await phone.money.saveExpense(
          write: ExpenseWrite(
            description: 'Forgotten',
            amountCents: 1000,
            dateKey: moneyDateKey(DateTime(2026, 7, 20)),
            paidByPersonId: null,
            groupId: null,
            splitMode: SplitMode.equal,
            includeMe: true,
            participants: const [],
            notes: '',
          ),
        );
        while (phone.state.hasMore) {
          await phone.money.loadMore();
        }
        expect(phone.state.expenses, hasLength(51));
        expect(days(phone), [...days(phone)]..sort((a, b) => b.compareTo(a)));
      },
    );
  });
}
