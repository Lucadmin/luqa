import 'dart:async';

import 'package:luqa/core/network/luqa_api_client.dart';
import 'package:luqa/features/money/domain/money_models.dart' as domain;
import 'package:luqa/features/money/domain/money_split.dart';
import 'package:luqa_api/api.dart' as api;

import '../../../helpers/transport_failures.dart';

/// The money half of the server, as far as a phone can tell.
///
/// Sits at the wire rather than behind [MoneyRepository], so the request a
/// screen's tap turns into is part of what is under test. The rules are the
/// ones in `src/app/api/v1/money` and `src/lib/server`, kept because each of
/// them is something a client can get wrong:
///
///  * a create replayed with an id the server knows answers with the row it
///    has, **untouched** — whatever the second request said;
///  * a person or group is its name, so creating one that exists answers with
///    the existing row under its own id;
///  * a write naming a person or a group that is not there is refused;
///  * deleting leaves a tombstone, and the delta feed hands rows out in the
///    order they last changed, after the cursor it is given.
class ModelMoneyServer implements LuqaApi {
  final people = <String, Row<api.Person>>{};
  final groups = <String, Row<api.PersonGroup>>{};
  final expenses = <String, Row<api.Expense>>{};
  final settlements = <String, Row<api.Settlement>>{};

  /// Every write that arrived, in order, named by what it was.
  final requests = <String>[];

  final personCreates = <api.CreatePersonRequest>[];

  bool offline = false;

  /// A kind of request this server keeps falling over on.
  String? broken;

  /// The next write is carried out, and its answer never arrives — one bar of
  /// signal, at the worst moment.
  bool loseNextResponse = false;

  /// Holds the next write open until completed, which is what a request that
  /// is still in the air looks like from the phone.
  Completer<void>? hold;

  int _clock = 0;

  Row<T> _row<T>(T value) => Row(value, ++_clock);

  api.Person seedPerson(String id, String name, {bool archived = false}) {
    final person = _person(id, name, archived: archived);
    people[id] = _row(person);
    return person;
  }

  api.PersonGroup seedGroup(String id, String name, List<String> memberIds) {
    final group = api.PersonGroup(
      id: id,
      name: name,
      color: '#15803d',
      emoji: null,
      order: groups.length,
      archived: false,
      memberIds: memberIds,
    );
    groups[id] = _row(group);
    return group;
  }

  void seedExpense(api.Expense expense) => expenses[expense.id] = _row(expense);

  api.Person _person(
    String id,
    String name, {
    bool archived = false,
    String color = '#2563eb',
    int? defaultPercent,
  }) => api.Person(
    id: id,
    name: name,
    color: color,
    emoji: null,
    defaultPercent: defaultPercent,
    order: people.length,
    archived: archived,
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

  Future<T> _write<T>(String name, T Function() perform) async {
    final gate = hold;
    if (gate != null) {
      hold = null;
      await gate.future;
    }
    if (offline) throw noSignal();
    if (name == broken) throw api.ApiException(500, '');
    requests.add(name);
    final answer = perform();
    if (loseNextResponse) {
      loseNextResponse = false;
      throw answerLost();
    }
    return answer;
  }

  static Never _refuse(String message, [int code = 400]) =>
      throw api.ApiException(
        code,
        '{"error":{"code":"invalid_input","message":"$message"}}',
      );

  void _requirePeople(Iterable<String> ids) {
    for (final id in ids) {
      if (!(people[id]?.alive ?? false)) _refuse('Unknown person');
    }
  }

  void _requireGroup(String? id) {
    if (id != null && !(groups[id]?.alive ?? false)) _refuse('Unknown group');
  }

  api.Expense _expense({
    required String id,
    required String description,
    required int amountCents,
    required String date,
    required String? paidBy,
    required String? groupId,
    required api.SplitMode mode,
    required bool includeMe,
    required List<api.ExpenseParticipantInput> participants,
    required String notes,
    required DateTime createdAt,
  }) {
    final ids = [for (final p in participants) p.personId];
    if (ids.toSet().length != ids.length) {
      _refuse('The same person appears twice on this expense');
    }
    _requireGroup(groupId);
    _requirePeople([...ids, ?paidBy]);
    if (description.length > 200 || amountCents > 100000000) {
      _refuse('Out of range');
    }
    for (final p in participants) {
      if ((p.percentBp.orElse(null) ?? 0) > 10000 ||
          (p.amountCents.orElse(null) ?? 0) > 100000000) {
        _refuse('Out of range');
      }
    }
    final split = computeSplit(
      amountCents: amountCents,
      mode: domain.SplitMode.fromWire(mode.toJson()),
      includeMe: includeMe,
      participants: [
        for (final p in participants)
          SplitParticipant(
            personId: p.personId,
            percentBp: p.percentBp.orElse(null),
            amountCents: p.amountCents.orElse(null),
            gifted: paidBy == null && (p.gifted.orElse(null) ?? false),
          ),
      ],
    );
    if (split.overAssigned) _refuse('The shares add up to more');
    return api.Expense(
      id: id,
      description: description,
      amountCents: amountCents,
      date: date,
      paidByPersonId: paidBy,
      groupId: groupId,
      splitMode: mode,
      myShareCents: split.myShareCents,
      notes: notes,
      shares: [
        for (final share in split.shares)
          api.ExpenseShare(
            personId: share.personId,
            amountCents: share.amountCents,
            percentBp: share.percentBp,
            gifted: share.gifted,
          ),
      ],
      createdAt: createdAt,
    );
  }

  // --------------------------------------------------------------- expenses

  @override
  Future<api.Expense> createExpense(api.CreateExpenseRequest request) =>
      _write('createExpense', () {
        final id = request.id.orElse(null)!;
        if (expenses[id]?.alive ?? false) return expenses[id]!.value;
        final expense = _expense(
          id: id,
          description: request.description.orElse(null) ?? '',
          amountCents: request.amountCents,
          date: request.date.orElse(null)!,
          paidBy: request.paidByPersonId.orElse(null),
          groupId: request.groupId.orElse(null),
          mode: request.splitMode.orElse(null)!,
          includeMe: request.includeMe.orElse(null) ?? true,
          participants: request.participants.orElse(null) ?? const [],
          notes: request.notes.orElse(null) ?? '',
          createdAt: DateTime.utc(2026, 8, 27, 12, 0, _clock),
        );
        expenses[id] = _row(expense);
        return expense;
      });

  @override
  Future<api.Expense> updateExpense(
    String id,
    api.UpdateExpenseRequest request,
  ) => _write('updateExpense', () {
    final existing = expenses[id];
    if (existing == null || !existing.alive) _refuse('Not found', 404);
    final was = existing.value;
    final expense = _expense(
      id: id,
      description: request.description.orElse(null) ?? was.description,
      amountCents: request.amountCents.orElse(null) ?? was.amountCents,
      date: request.date.orElse(null) ?? was.date,
      paidBy: request.paidByPersonId.orElse(was.paidByPersonId),
      groupId: request.groupId.orElse(was.groupId),
      mode: request.splitMode.orElse(null) ?? was.splitMode,
      includeMe: request.includeMe.orElse(null) ?? was.myShareCents > 0,
      participants: request.participants.orElse(null) ?? const [],
      notes: request.notes.orElse(null) ?? was.notes,
      createdAt: was.createdAt,
    );
    expenses[id] = _row(expense);
    return expense;
  });

  @override
  Future<void> deleteExpense(String id) => _write('deleteExpense', () {
    final existing = expenses[id];
    if (existing != null && existing.alive) {
      expenses[id] = Row(existing.value, ++_clock, alive: false);
    }
  });

  // ----------------------------------------------------------------- people

  @override
  Future<api.Person> createPerson(api.CreatePersonRequest request) =>
      _write('createPerson', () {
        personCreates.add(request);
        final id = request.id.orElse(null)!;
        if (people[id]?.alive ?? false) return people[id]!.value;
        for (final MapEntry(:key, value: row) in people.entries.toList()) {
          if (row.value.name != request.name) continue;
          if (!row.alive) people[key] = _row(row.value);
          return row.value;
        }
        final person = _person(
          id,
          request.name,
          color: request.color.orElse(null) ?? '#6366f1',
          defaultPercent: request.defaultPercent.orElse(null),
        );
        people[id] = _row(person);
        return person;
      });

  @override
  Future<api.Person> updatePerson(String id, api.UpdatePersonRequest request) =>
      _write('updatePerson', () {
        final existing = people[id];
        if (existing == null || !existing.alive) _refuse('Not found', 404);
        final was = existing.value;
        final name = request.name.orElse(null) ?? was.name;
        if (people.entries.any(
          (row) =>
              row.key != id && row.value.alive && row.value.value.name == name,
        )) {
          _refuse('You already have someone called $name');
        }
        final person = _person(
          id,
          name,
          archived: request.archived.orElse(null) ?? was.archived,
          color: request.color.orElse(null) ?? was.color,
          defaultPercent: request.defaultPercent.orElse(was.defaultPercent),
        );
        people[id] = _row(person);
        return person;
      });

  @override
  Future<void> deletePerson(String id) => _write('deletePerson', () {
    final existing = people[id];
    if (existing == null || !existing.alive) return;
    final onABill = expenses.values.any(
      (row) =>
          row.alive &&
          (row.value.paidByPersonId == id ||
              row.value.shares.any((share) => share.personId == id)),
    );
    final paidBack = settlements.values.any(
      (row) => row.alive && row.value.personId == id,
    );
    if (onABill || paidBack) {
      people[id] = _row(_person(id, existing.value.name, archived: true));
      return;
    }
    people[id] = Row(existing.value, ++_clock, alive: false);
    // The memberships go without the groups being touched, so no delta ever
    // mentions it.
    for (final row in groups.values) {
      row.value.memberIds.remove(id);
    }
  });

  // ----------------------------------------------------------------- groups

  @override
  Future<api.PersonGroup> createGroup(api.CreateGroupRequest request) =>
      _write('createGroup', () {
        final id = request.id.orElse(null)!;
        if (groups[id]?.alive ?? false) return groups[id]!.value;
        final memberIds = request.memberIds.orElse(null) ?? const [];
        _requirePeople(memberIds);
        for (final MapEntry(:key, value: row) in groups.entries.toList()) {
          if (row.value.name != request.name) continue;
          if (!row.alive) groups[key] = _row(row.value);
          return row.value;
        }
        return seedGroup(id, request.name, [...memberIds]);
      });

  @override
  Future<api.PersonGroup> updateGroup(
    String id,
    api.UpdateGroupRequest request,
  ) => _write('updateGroup', () {
    final existing = groups[id];
    if (existing == null || !existing.alive) _refuse('Not found', 404);
    final memberIds = request.memberIds.orElse(null);
    if (memberIds != null) _requirePeople(memberIds);
    final group = api.PersonGroup(
      id: id,
      name: request.name.orElse(null) ?? existing.value.name,
      color: request.color.orElse(null) ?? existing.value.color,
      emoji: request.emoji.orElse(existing.value.emoji),
      order: existing.value.order,
      archived: request.archived.orElse(null) ?? existing.value.archived,
      memberIds: [...memberIds ?? existing.value.memberIds],
    );
    groups[id] = _row(group);
    return group;
  });

  /// The bills keep pointing at the group that is gone, exactly as the soft
  /// delete leaves them.
  @override
  Future<void> deleteGroup(String id) => _write('deleteGroup', () {
    final existing = groups[id];
    if (existing != null) {
      groups[id] = Row(existing.value, ++_clock, alive: false);
    }
  });

  // ------------------------------------------------------------ settlements

  @override
  Future<api.Settlement> createSettlement(
    api.CreateSettlementRequest request,
  ) => _write('createSettlement', () {
    final id = request.id.orElse(null)!;
    if (settlements[id]?.alive ?? false) return settlements[id]!.value;
    _requirePeople([request.personId]);
    final settlement = api.Settlement(
      id: id,
      personId: request.personId,
      amountCents: request.amountCents,
      direction: request.direction.orElse(null)!,
      date: request.date.orElse(null)!,
      notes: request.notes.orElse(null) ?? '',
      createdAt: DateTime.utc(2026, 8, 27, 12, 0, _clock),
    );
    settlements[id] = _row(settlement);
    return settlement;
  });

  @override
  Future<void> deleteSettlement(String id) => _write('deleteSettlement', () {
    final existing = settlements[id];
    if (existing != null) {
      settlements[id] = Row(existing.value, ++_clock, alive: false);
    }
  });

  // ------------------------------------------------------------------- sync

  @override
  Future<api.SyncResponse> syncChanges({
    String? collections,
    int? limit,
    Map<String, String> cursors = const {},
  }) async {
    if (offline) throw noSignal();
    ({List<T> rows, List<String> deleted, api.Optional<String?> cursor})
    since<T>(String name, Map<String, Row<T>> table) {
      final from = int.parse(cursors[name] ?? '0');
      final changed = [
        for (final entry in table.entries)
          if (entry.value.changedAt > from) entry,
      ]..sort((a, b) => a.value.changedAt.compareTo(b.value.changedAt));
      return (
        rows: [
          for (final entry in changed)
            if (entry.value.alive) entry.value.value,
        ],
        deleted: [
          for (final entry in changed)
            if (!entry.value.alive) entry.key,
        ],
        cursor: api.Optional.present(
          changed.isEmpty ? null : '${changed.last.value.changedAt}',
        ),
      );
    }

    final changedPeople = since('people', people);
    final changedGroups = since('groups', groups);
    final changedExpenses = since('expenses', expenses);
    final changedSettlements = since('settlements', settlements);
    return api.SyncResponse(
      settings: api.SyncSettings(
        currency: 'EUR',
        dayStartHour: 3,
        weekStartsOn: 1,
      ),
      collections: api.SyncCollections(
        people: api.Optional.present(
          api.PersonDelta(
            rows: changedPeople.rows,
            deleted: changedPeople.deleted,
            cursor: changedPeople.cursor,
            hasMore: false,
          ),
        ),
        groups: api.Optional.present(
          api.PersonGroupDelta(
            rows: changedGroups.rows,
            deleted: changedGroups.deleted,
            cursor: changedGroups.cursor,
            hasMore: false,
          ),
        ),
        expenses: api.Optional.present(
          api.ExpenseDelta(
            rows: changedExpenses.rows,
            deleted: changedExpenses.deleted,
            cursor: changedExpenses.cursor,
            hasMore: false,
          ),
        ),
        settlements: api.Optional.present(
          api.SettlementDelta(
            rows: changedSettlements.rows,
            deleted: changedSettlements.deleted,
            cursor: changedSettlements.cursor,
            hasMore: false,
          ),
        ),
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A row and when it last changed, which is what the delta feed walks.
class Row<T> {
  Row(this.value, this.changedAt, {this.alive = true});

  final T value;
  final int changedAt;
  final bool alive;
}
