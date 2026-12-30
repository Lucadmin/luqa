import 'dart:convert';
import 'dart:math';

import 'package:luqa/core/storage/luqa_store.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:sqflite/sqflite.dart';

/// The money feature's data, on the phone.
///
/// Not a cache of the server's answers — the rows themselves. That is the
/// whole point: a balance is a sum over what is in these tables, so it is
/// right the moment a bill is entered and still right after the bill syncs,
/// with nothing to replay over it and nothing to reverse out of it.
///
/// Two flags carry the sync state:
///
/// * `pending` — changed here, not yet acknowledged. A delta will not
///   overwrite it, because the local copy is the newer one.
/// * `removed` — deleted here, not yet tombstoned there. Hidden from every
///   read, and dropped for real once the delta confirms it.
class MoneyLocalStore {
  MoneyLocalStore({required this.namespace, LuqaStore? store})
    : _store = store ?? LuqaStore.shared;

  final String namespace;
  final LuqaStore _store;

  Future<Database> get _db => _store.database;

  // ---------------------------------------------------------------- reading

  /// Everything the money screen shows, computed here.
  ///
  /// Read whole and folded in memory rather than aggregated in SQL, for the
  /// same reason the server does it that way: a balance has to consider all of
  /// history to be correct, and one person's history is small.
  Future<MoneyOverview> overview(String currency) async {
    final db = await _db;
    final people = await _people(db);
    final groups = await _groups(db);
    final totals = await _totals(db);

    final balances = [
      for (final person in people)
        PersonBalance(
          person: person,
          balanceCents: totals[person.id]?.balanceCents ?? 0,
          coveredCents: totals[person.id]?.coveredCents ?? 0,
          lastActivity: totals[person.id]?.lastActivity,
        ),
    ];

    // Whoever owes the most sits at the top; settled people sink to the
    // bottom. Archived people stay in the list — they may carry a balance, and
    // their names have to resolve on the bills they appear on.
    balances.sort((a, b) {
      final byBalance = b.balanceCents.abs().compareTo(a.balanceCents.abs());
      if (byBalance != 0) return byBalance;
      final byOrder = a.person.order.compareTo(b.person.order);
      return byOrder != 0 ? byOrder : a.person.name.compareTo(b.person.name);
    });

    var owed = 0;
    var owe = 0;
    var covered = 0;
    for (final balance in balances) {
      if (balance.balanceCents > 0) owed += balance.balanceCents;
      if (balance.balanceCents < 0) owe += -balance.balanceCents;
      covered += balance.coveredCents;
    }

    return MoneyOverview(
      currency: currency,
      people: balances,
      groups: groups,
      owedToYouCents: owed,
      youOweCents: owe,
      coveredCents: covered,
    );
  }

  /// One page of the bill feed, newest first.
  ///
  /// Paged by the row itself rather than an offset: bills are entered while
  /// the feed is open, and an offset would repeat or skip one when they are.
  Future<ExpensePage> expenses({
    String? personId,
    String? groupId,
    String? cursor,
    int limit = 20,
  }) async {
    final db = await _db;
    final where = <String>['e.namespace = ?', 'e.removed = 0'];
    final args = <Object?>[namespace];

    if (groupId != null) {
      where.add('e.group_id = ?');
      args.add(groupId);
    }
    if (personId != null) {
      // On the bill, or the one who fronted it.
      where.add(
        '(e.paid_by = ? OR EXISTS (SELECT 1 FROM money_expense_share s '
        'WHERE s.namespace = e.namespace AND s.expense_id = e.id '
        'AND s.person_id = ?))',
      );
      args
        ..add(personId)
        ..add(personId);
    }

    final after = _decodeCursor(cursor);
    if (after != null) {
      where.add(
        '(e.date_key < ? OR (e.date_key = ? AND (e.created_at < ? OR '
        '(e.created_at = ? AND e.id < ?))))',
      );
      args
        ..add(after.dateKey)
        ..add(after.dateKey)
        ..add(after.createdAt)
        ..add(after.createdAt)
        ..add(after.id);
    }

    final rows = await db.rawQuery(
      'SELECT e.* FROM money_expense e WHERE ${where.join(' AND ')} '
      'ORDER BY e.date_key DESC, e.created_at DESC, e.id DESC LIMIT ?',
      [...args, limit + 1],
    );

    final hasMore = rows.length > limit;
    final page = hasMore ? rows.sublist(0, limit) : rows;
    final shares = await _sharesFor(db, [
      for (final row in page) row['id']! as String,
    ]);

    final expenses = [
      for (final row in page)
        _expenseFromRow(row, shares[row['id']] ?? const []),
    ];
    final last = page.isEmpty ? null : page.last;

    return ExpensePage(
      expenses: expenses,
      nextCursor: hasMore && last != null
          ? _encodeCursor(
              last['date_key']! as String,
              last['created_at']! as String,
              last['id']! as String,
            )
          : null,
    );
  }

  Future<Expense?> expenseById(String id) async {
    final db = await _db;
    final rows = await db.query(
      'money_expense',
      where: 'namespace = ? AND id = ? AND removed = 0',
      whereArgs: [namespace, id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final shares = await _sharesFor(db, [id]);
    return _expenseFromRow(rows.first, shares[id] ?? const []);
  }

  Future<Settlement?> settlementById(String id) async {
    final db = await _db;
    final rows = await db.query(
      'money_settlement',
      where: 'namespace = ? AND id = ? AND removed = 0',
      whereArgs: [namespace, id],
      limit: 1,
    );
    return rows.isEmpty ? null : _settlementFromRow(rows.first);
  }

  /// One person's whole history with the user, newest first.
  Future<PersonLedger?> ledger(String personId, String currency) async {
    final db = await _db;
    final people = await _people(db);
    Person? person;
    for (final candidate in people) {
      if (candidate.id == personId) person = candidate;
    }
    if (person == null) return null;

    final totals = await _totals(db);
    final mine = totals[personId];

    final items = <LedgerItem>[];

    final expenseRows = await db.rawQuery(
      'SELECT e.* FROM money_expense e WHERE e.namespace = ? AND e.removed = 0 '
      'AND (e.paid_by = ? OR EXISTS (SELECT 1 FROM money_expense_share s '
      'WHERE s.namespace = e.namespace AND s.expense_id = e.id '
      'AND s.person_id = ?))',
      [namespace, personId, personId],
    );
    final shares = await _sharesFor(db, [
      for (final row in expenseRows) row['id']! as String,
    ]);

    for (final row in expenseRows) {
      final expense = _expenseFromRow(row, shares[row['id']] ?? const []);
      final theyPaid = expense.paidByPersonId == personId;
      // Somebody else fronted this one, so what they owe on it is between the
      // two of them. It never touched the balance and is no evidence for it.
      if (!theyPaid && expense.paidByPersonId != null) continue;
      if (theyPaid && expense.myShareCents == 0) continue;
      ExpenseShare? theirs;
      for (final share in expense.shares) {
        if (share.personId == personId) theirs = share;
      }

      // The same rule the balance uses: when they paid, only the user's own
      // slice is between the two of them.
      final delta = theyPaid
          ? -expense.myShareCents
          : (theirs?.gifted ?? false)
          ? 0
          : theirs?.amountCents ?? 0;

      items.add(
        LedgerItem(
          id: expense.id,
          dateKey: expense.dateKey,
          title: expense.title,
          deltaCents: delta,
          shareCents: theyPaid
              ? expense.myShareCents
              : theirs?.amountCents ?? 0,
          gifted: !theyPaid && (theirs?.gifted ?? false),
          amountCents: expense.amountCents,
          paidByPersonId: expense.paidByPersonId,
          direction: null,
          expense: expense,
          createdAt: expense.createdAt,
        ),
      );
    }

    final settlementRows = await db.query(
      'money_settlement',
      where: 'namespace = ? AND person_id = ? AND removed = 0',
      whereArgs: [namespace, personId],
    );
    for (final row in settlementRows) {
      final settlement = _settlementFromRow(row);
      items.add(
        LedgerItem(
          id: settlement.id,
          dateKey: settlement.dateKey,
          title: settlement.notes.isNotEmpty
              ? settlement.notes
              : settlement.direction == SettlementDirection.toMe
              ? 'Paid you back'
              : 'You paid them',
          deltaCents: settlement.deltaCents,
          shareCents: settlement.amountCents,
          gifted: false,
          amountCents: null,
          paidByPersonId: null,
          direction: settlement.direction,
          expense: null,
          createdAt: settlement.createdAt,
        ),
      );
    }

    items.sort((a, b) {
      final byDate = b.dateKey.compareTo(a.dateKey);
      if (byDate != 0) return byDate;
      return b.createdAt.compareTo(a.createdAt);
    });

    return PersonLedger(
      person: person,
      currency: currency,
      balanceCents: mine?.balanceCents ?? 0,
      coveredCents: mine?.coveredCents ?? 0,
      coveredThisYearCents: mine?.coveredThisYearCents ?? 0,
      items: items,
    );
  }

  Future<List<Person>> people() async => _people(await _db);

  Future<List<PersonGroup>> groups() async => _groups(await _db);

  // ------------------------------------------------------- local mutations

  /// Writes a row this device just changed. [txn] lets the caller put the row
  /// and the outbox entry in one transaction.
  /// Writes a person and the whole record hanging off them.
  ///
  /// The children are replaced rather than merged, because the server sends a
  /// person as one row with its notes, gifts, places and channels inside it.
  /// Merging would need a per-child tombstone to know that a note deleted on
  /// another device is gone; replacing gets that for free, and "one row is one
  /// profile" is the property the whole feature is built on.
  Future<void> putPerson(
    Person person, {
    bool pending = true,
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await _db;
    await db.insert('person', {
      'namespace': namespace,
      'id': person.id,
      'name': person.name,
      'color': person.colorValue,
      'emoji': person.emoji,
      'default_percent': person.defaultPercent,
      'ord': person.order,
      'archived': person.archived ? 1 : 0,
      'nickname': person.nickname,
      'photo_url': person.photoUrl,
      'birthday_year': person.birthday?.year,
      'birthday_month': person.birthday?.month,
      'birthday_day': person.birthday?.day,
      'cadence_days': person.cadenceDays,
      'closeness': person.closeness?.value,
      'connections': jsonEncode([
        for (final connection in person.connections)
          {
            'personId': connection.personId,
            'closeness': connection.closeness.value,
          },
      ]),
      'last_seen_at': person.lastSeenAt?.toUtc().millisecondsSinceEpoch,
      'google_resource_name': person.googleResourceName,
      'pending': pending ? 1 : 0,
      'removed': 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await _putPersonChildren(db, person);
  }

  static const personChildTables = [
    'person_place',
    'person_channel',
    'person_note',
    'person_gift',
  ];

  Future<void> _putPersonChildren(DatabaseExecutor db, Person person) async {
    for (final table in personChildTables) {
      await db.delete(
        table,
        where: 'namespace = ? AND person_id = ?',
        whereArgs: [namespace, person.id],
      );
    }

    for (var i = 0; i < person.places.length; i++) {
      final place = person.places[i];
      await db.insert('person_place', {
        'namespace': namespace,
        'id': place.id,
        'person_id': person.id,
        'label': place.label,
        'city': place.city,
        'region': place.region,
        'country': place.country,
        'address': place.address,
        'city_id': place.cityId,
        'timezone': place.timezone,
        'latitude': place.latitude,
        'longitude': place.longitude,
        'is_primary': place.isPrimary ? 1 : 0,
        'source': place.source.name,
        'ord': i,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }

    for (var i = 0; i < person.channels.length; i++) {
      final channel = person.channels[i];
      await db.insert('person_channel', {
        'namespace': namespace,
        'id': channel.id,
        'person_id': person.id,
        'kind': channel.kind.name,
        'label': channel.label,
        'value': channel.value,
        'source': 'MANUAL',
        'ord': i,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }

    for (var i = 0; i < person.notes.length; i++) {
      final note = person.notes[i];
      await db.insert('person_note', {
        'namespace': namespace,
        'id': note.id,
        'person_id': person.id,
        'body': note.body,
        'pinned': note.pinned ? 1 : 0,
        'happened_on': note.happenedOn,
        'created_at': note.createdAt.toUtc().millisecondsSinceEpoch,
        'ord': i,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }

    for (var i = 0; i < person.gifts.length; i++) {
      final gift = person.gifts[i];
      await db.insert('person_gift', {
        'namespace': namespace,
        'id': gift.id,
        'person_id': person.id,
        'idea': gift.idea,
        'url': gift.url,
        'given_at': gift.givenAt?.toUtc().millisecondsSinceEpoch,
        'ord': i,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<void> putGroup(
    PersonGroup group, {
    bool pending = true,
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await _db;
    await db.insert('money_group', {
      'namespace': namespace,
      'id': group.id,
      'name': group.name,
      'color': group.colorValue,
      'emoji': group.emoji,
      'ord': group.order,
      'archived': group.archived ? 1 : 0,
      'pending': pending ? 1 : 0,
      'removed': 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await db.delete(
      'money_group_member',
      where: 'namespace = ? AND group_id = ?',
      whereArgs: [namespace, group.id],
    );
    for (final personId in group.memberIds) {
      await db.insert('money_group_member', {
        'namespace': namespace,
        'group_id': group.id,
        'person_id': personId,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<void> putExpense(
    Expense expense, {
    bool pending = true,
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await _db;
    await db.insert('money_expense', {
      'namespace': namespace,
      'id': expense.id,
      'description': expense.description,
      'amount_cents': expense.amountCents,
      'date_key': expense.dateKey,
      'paid_by': expense.paidByPersonId,
      'group_id': expense.groupId,
      'split_mode': expense.splitMode.wireName,
      'my_share_cents': expense.myShareCents,
      'notes': expense.notes,
      'created_at': expense.createdAt.toUtc().toIso8601String(),
      'pending': pending ? 1 : 0,
      'removed': 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    // Shares are replaced wholesale: a re-split changes every one of them, and
    // there is no such thing as a share that outlives its bill.
    await db.delete(
      'money_expense_share',
      where: 'namespace = ? AND expense_id = ?',
      whereArgs: [namespace, expense.id],
    );
    for (final share in expense.shares) {
      await db.insert('money_expense_share', {
        'namespace': namespace,
        'expense_id': expense.id,
        'person_id': share.personId,
        'amount_cents': share.amountCents,
        'percent_bp': share.percentBp,
        'gifted': share.gifted ? 1 : 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<void> putSettlement(
    Settlement settlement, {
    bool pending = true,
    DatabaseExecutor? txn,
  }) async {
    final db = txn ?? await _db;
    await db.insert('money_settlement', {
      'namespace': namespace,
      'id': settlement.id,
      'person_id': settlement.personId,
      'amount_cents': settlement.amountCents,
      'direction': settlement.direction.wireName,
      'date_key': settlement.dateKey,
      'notes': settlement.notes,
      'created_at': settlement.createdAt.toUtc().toIso8601String(),
      'pending': pending ? 1 : 0,
      'removed': 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Hides a row the user deleted. It stays until the server confirms, so a
  /// delta that has not caught up cannot bring it back.
  ///
  /// Somebody who has been on a bill is archived instead, which is what the
  /// server will do: hiding them would take their balance out of the headline
  /// and leave their bills naming nobody.
  Future<void> remove(String table, String id, {DatabaseExecutor? txn}) async {
    final db = txn ?? await _db;
    final archives = table == 'person' && await _hasHistory(db, id);
    await db.update(
      table,
      archives ? {'archived': 1, 'pending': 1} : {'removed': 1, 'pending': 1},
      where: 'namespace = ? AND id = ?',
      whereArgs: [namespace, id],
    );
  }

  Future<bool> _hasHistory(DatabaseExecutor db, String personId) async {
    final rows = await db.rawQuery(
      'SELECT 1 FROM money_expense e WHERE e.namespace = ? AND e.removed = 0 '
      'AND (e.paid_by = ? OR EXISTS (SELECT 1 FROM money_expense_share s '
      'WHERE s.namespace = e.namespace AND s.expense_id = e.id '
      'AND s.person_id = ?)) '
      'UNION ALL SELECT 1 FROM money_settlement '
      'WHERE namespace = ? AND person_id = ? AND removed = 0 LIMIT 1',
      [namespace, personId, personId, namespace, personId],
    );
    return rows.isNotEmpty;
  }

  /// The server has confirmed a deletion. A row that was hidden is dropped; one
  /// that was only archived is handed back to the delta feed.
  Future<void> confirmRemoved(String table, String id) async {
    final db = await _db;
    final hidden = await db.query(
      table,
      columns: ['id'],
      where: 'namespace = ? AND id = ? AND removed = 1',
      whereArgs: [namespace, id],
    );
    if (hidden.isEmpty) return settle(table, id);
    await forget(table, id);
  }

  /// Forgets a row outright, for one created and deleted before it ever
  /// reached the server — there is nothing for a delta to confirm.
  Future<void> forget(String table, String id, {DatabaseExecutor? txn}) async {
    final db = txn ?? await _db;
    await db.delete(
      table,
      where: 'namespace = ? AND id = ?',
      whereArgs: [namespace, id],
    );
    if (table == 'money_expense') {
      await db.delete(
        'money_expense_share',
        where: 'namespace = ? AND expense_id = ?',
        whereArgs: [namespace, id],
      );
    }
    if (table == 'person') {
      // Their notes, gifts and places go with them. Nothing reads a child
      // except through its person, so leaving them would be leaking rows that
      // nothing can ever show or delete.
      for (final child in personChildTables) {
        await db.delete(
          child,
          where: 'namespace = ? AND person_id = ?',
          whereArgs: [namespace, id],
        );
      }
    }
  }

  /// The row has landed. Clearing the flag lets the next delta own it again.
  Future<void> settle(String table, String id) async {
    final db = await _db;
    await db.update(
      table,
      {'pending': 0},
      where: 'namespace = ? AND id = ?',
      whereArgs: [namespace, id],
    );
  }

  /// Stops protecting a row whose change the server refused, so the next delta
  /// that carries it can put the server's copy back.
  Future<void> release(String table, String id) async {
    final db = await _db;
    await db.update(
      table,
      {'pending': 0, 'removed': 0},
      where: 'namespace = ? AND id = ?',
      whereArgs: [namespace, id],
    );
  }

  /// Renames a row the server gave a different id to — a person it matched by
  /// name, say. Everything pointing at the old id follows it.
  ///
  /// The row it was matched to may already be here: a pull can bring it in
  /// before the create that finds out about it is sent. The invented row then
  /// has nothing to add, and only what pointed at it moves across.
  Future<void> remapId(String table, String from, String to) async {
    await _store.recordRemap(
      namespace: namespace,
      kind: table,
      from: from,
      to: to,
    );
    final db = await _db;
    await db.transaction((txn) async {
      final known = await txn.query(
        table,
        columns: ['id'],
        where: 'namespace = ? AND id = ?',
        whereArgs: [namespace, to],
      );
      if (known.isEmpty) {
        await txn.update(
          table,
          {'id': to},
          where: 'namespace = ? AND id = ?',
          whereArgs: [namespace, from],
        );
      } else {
        await txn.delete(
          table,
          where: 'namespace = ? AND id = ?',
          whereArgs: [namespace, from],
        );
        if (table == 'money_group') {
          await txn.delete(
            'money_group_member',
            where: 'namespace = ? AND group_id = ?',
            whereArgs: [namespace, from],
          );
        }
      }
      if (table == 'person') {
        final peopleWithConnections = await txn.query(
          'person',
          columns: ['id', 'connections'],
          where: 'namespace = ?',
          whereArgs: [namespace],
        );
        for (final row in peopleWithConnections) {
          final connections = _connections(row['connections']);
          if (!connections.any((connection) => connection.personId == from)) {
            continue;
          }
          await txn.update(
            'person',
            {
              'connections': jsonEncode([
                for (final connection in connections)
                  {
                    'personId': connection.personId == from
                        ? to
                        : connection.personId,
                    'closeness': connection.closeness.value,
                  },
              ]),
            },
            where: 'namespace = ? AND id = ?',
            whereArgs: [namespace, row['id']],
          );
        }
        for (final ref in const [
          ('money_expense_share', 'person_id'),
          ('money_settlement', 'person_id'),
          ('money_group_member', 'person_id'),
          // Their record follows them too. A note written offline against the
          // id this device invented has to end up on the person the server
          // matched, not orphaned against an id nothing points at any more.
          ('person_place', 'person_id'),
          ('person_channel', 'person_id'),
          ('person_note', 'person_id'),
          ('person_gift', 'person_id'),
        ]) {
          await txn.update(
            ref.$1,
            {ref.$2: to},
            where: 'namespace = ? AND ${ref.$2} = ?',
            whereArgs: [namespace, from],
            // One bill or group can hold both ids of what is one person.
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await txn.update(
          'money_expense',
          {'paid_by': to},
          where: 'namespace = ? AND paid_by = ?',
          whereArgs: [namespace, from],
        );
      }
      if (table == 'money_group') {
        await txn.update(
          'money_group_member',
          {'group_id': to},
          where: 'namespace = ? AND group_id = ?',
          whereArgs: [namespace, from],
        );
        await txn.update(
          'money_expense',
          {'group_id': to},
          where: 'namespace = ? AND group_id = ?',
          whereArgs: [namespace, from],
        );
      }
      if (table == 'money_expense') {
        await txn.update(
          'money_expense_share',
          {'expense_id': to},
          where: 'namespace = ? AND expense_id = ?',
          whereArgs: [namespace, from],
        );
      }
    });
  }

  /// The id [id] became, if the server renamed it while a screen was still
  /// holding the one this device invented.
  Future<String?> resolve(String table, String? id) async => id == null
      ? null
      : _store.resolveId(namespace: namespace, kind: table, id: id);

  // ------------------------------------------------------------ delta sync

  /// True when this device has changed the row and is still waiting on the
  /// server. A delta must leave it alone; the local copy is newer.
  Future<Set<String>> _pendingIds(DatabaseExecutor db, String table) async {
    final rows = await db.query(
      table,
      columns: ['id'],
      where: 'namespace = ? AND pending = 1',
      whereArgs: [namespace],
    );
    return {for (final row in rows) row['id']! as String};
  }

  Future<void> applyPeople(List<Person> rows, List<String> deleted) async {
    final db = await _db;
    await db.transaction((txn) async {
      final pending = await _pendingIds(txn, 'person');
      for (final person in rows) {
        if (pending.contains(person.id)) continue;
        await putPerson(person, pending: false, txn: txn);
      }
      await _applyDeletions(txn, 'person', deleted, pending);
    });
  }

  Future<void> applyGroups(List<PersonGroup> rows, List<String> deleted) async {
    final db = await _db;
    await db.transaction((txn) async {
      final pending = await _pendingIds(txn, 'money_group');
      for (final group in rows) {
        if (pending.contains(group.id)) continue;
        await putGroup(group, pending: false, txn: txn);
      }
      await _applyDeletions(txn, 'money_group', deleted, pending);
    });
  }

  Future<void> applyExpenses(List<Expense> rows, List<String> deleted) async {
    final db = await _db;
    await db.transaction((txn) async {
      final pending = await _pendingIds(txn, 'money_expense');
      for (final expense in rows) {
        if (pending.contains(expense.id)) continue;
        await putExpense(expense, pending: false, txn: txn);
      }
      await _applyDeletions(txn, 'money_expense', deleted, pending);
    });
  }

  Future<void> applySettlements(
    List<Settlement> rows,
    List<String> deleted,
  ) async {
    final db = await _db;
    await db.transaction((txn) async {
      final pending = await _pendingIds(txn, 'money_settlement');
      for (final settlement in rows) {
        if (pending.contains(settlement.id)) continue;
        await putSettlement(settlement, pending: false, txn: txn);
      }
      await _applyDeletions(txn, 'money_settlement', deleted, pending);
    });
  }

  /// A row the server says is gone is gone here too — unless this device has
  /// since changed it, in which case the change is still on its way and gets
  /// to argue its case first.
  Future<void> _applyDeletions(
    DatabaseExecutor txn,
    String table,
    List<String> deleted,
    Set<String> pending,
  ) async {
    for (final id in deleted) {
      if (pending.contains(id)) continue;
      await txn.delete(
        table,
        where: 'namespace = ? AND id = ?',
        whereArgs: [namespace, id],
      );
      if (table == 'money_expense') {
        await txn.delete(
          'money_expense_share',
          where: 'namespace = ? AND expense_id = ?',
          whereArgs: [namespace, id],
        );
      }
      if (table == 'money_group') {
        await txn.delete(
          'money_group_member',
          where: 'namespace = ? AND group_id = ?',
          whereArgs: [namespace, id],
        );
      }
    }
  }

  Future<String?> cursor(String collection) async {
    final db = await _db;
    final rows = await db.query(
      'sync_cursor',
      columns: ['cursor'],
      where: 'namespace = ? AND collection = ?',
      whereArgs: [namespace, collection],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['cursor'] as String;
  }

  Future<void> setCursor(String collection, String cursor) async {
    final db = await _db;
    await db.insert('sync_cursor', {
      'namespace': namespace,
      'collection': collection,
      'cursor': cursor,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Has a collection sync from the beginning again.
  Future<void> clearCursor(String collection) async {
    final db = await _db;
    await db.delete(
      'sync_cursor',
      where: 'namespace = ? AND collection = ?',
      whereArgs: [namespace, collection],
    );
  }

  /// The account's currency, as the last sync reported it.
  ///
  /// Kept here because the money screen is rendered entirely from this device
  /// now, and it cannot format an amount without knowing what the amount is
  /// in. Defaults to euros until a sync says otherwise.
  Future<String> get currency async => await _syncedCurrency ?? 'EUR';

  Future<String?> get _syncedCurrency => _store.readDocument(
    namespace: namespace,
    collection: 'money',
    key: 'currency',
  );

  Future<void> setCurrency(String value) => _store.writeDocument(
    namespace: namespace,
    collection: 'money',
    key: 'currency',
    value: value,
  );

  /// True when the server has never answered this device about money, so a
  /// screen knows the difference between "nothing yet" and "nothing at all".
  ///
  /// Told by the currency, which every answer carries. The cursors cannot say:
  /// the other features keep theirs in the same table.
  Future<bool> get isEmpty async => await _syncedCurrency == null;

  // ------------------------------------------------------------- internals

  /// Every person, with the whole record hanging off them.
  ///
  /// The children are read in four flat queries and grouped in memory rather
  /// than per person: a hundred people would otherwise be four hundred round
  /// trips to sqlite to render one list.
  Future<List<Person>> _people(DatabaseExecutor db) async {
    final rows = await db.query(
      'person',
      where: 'namespace = ? AND removed = 0',
      whereArgs: [namespace],
      orderBy: 'ord ASC, name ASC',
    );
    if (rows.isEmpty) return const [];

    // Four queries at once rather than one after another: they do not depend
    // on each other, and reading a roster should not cost four sequential
    // round trips to sqlite. Keyed by table rather than positional, so
    // reordering `personChildTables` cannot quietly swap notes for gifts.
    final children = {
      for (final entry in await Future.wait([
        for (final table in personChildTables)
          _childrenByPerson(db, table).then((rows) => (table, rows)),
      ]))
        entry.$1: entry.$2,
    };
    final places = children['person_place']!;
    final channels = children['person_channel']!;
    final notes = children['person_note']!;
    final gifts = children['person_gift']!;

    return [
      for (final row in rows)
        _personFromRow(
          row,
          places: places[row['id']] ?? const [],
          channels: channels[row['id']] ?? const [],
          notes: notes[row['id']] ?? const [],
          gifts: gifts[row['id']] ?? const [],
        ),
    ];
  }

  Future<Map<Object?, List<Map<String, Object?>>>> _childrenByPerson(
    DatabaseExecutor db,
    String table,
  ) async {
    final rows = await db.query(
      table,
      where: 'namespace = ?',
      whereArgs: [namespace],
      orderBy: 'ord ASC',
    );
    final grouped = <Object?, List<Map<String, Object?>>>{};
    for (final row in rows) {
      grouped.putIfAbsent(row['person_id'], () => []).add(row);
    }
    return grouped;
  }

  Person _personFromRow(
    Map<String, Object?> row, {
    required List<Map<String, Object?>> places,
    required List<Map<String, Object?>> channels,
    required List<Map<String, Object?>> notes,
    required List<Map<String, Object?>> gifts,
  }) {
    final month = row['birthday_month'] as int?;
    final day = row['birthday_day'] as int?;
    final seen = row['last_seen_at'] as int?;

    return Person(
      id: row['id']! as String,
      name: row['name']! as String,
      colorValue: row['color']! as int,
      emoji: row['emoji'] as String?,
      defaultPercent: row['default_percent'] as int?,
      order: row['ord']! as int,
      archived: (row['archived']! as int) == 1,
      nickname: row['nickname'] as String?,
      photoUrl: row['photo_url'] as String?,
      // Half a birthday is no birthday: a month with no day is nothing anyone
      // can count down to, and the server refuses to store one.
      birthday: month != null && day != null
          ? Birthday(month: month, day: day, year: row['birthday_year'] as int?)
          : null,
      cadenceDays: row['cadence_days'] as int?,
      closeness: Closeness.fromValue(row['closeness'] as int?),
      connections: _connections(row['connections']),
      lastSeenAt: seen == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(seen, isUtc: true).toLocal(),
      googleResourceName: row['google_resource_name'] as String?,
      places: [
        for (final place in places)
          PersonPlace(
            id: place['id']! as String,
            label: place['label']! as String,
            city: place['city']! as String,
            region: place['region'] as String?,
            country: place['country'] as String?,
            address: place['address'] as String?,
            cityId: place['city_id'] as int?,
            timezone: place['timezone'] as String?,
            latitude: place['latitude'] as double?,
            longitude: place['longitude'] as double?,
            isPrimary: (place['is_primary']! as int) == 1,
            source: place['source'] == 'GOOGLE'
                ? PlaceSource.google
                : PlaceSource.manual,
          ),
      ],
      channels: [
        for (final channel in channels)
          PersonChannel(
            id: channel['id']! as String,
            kind: switch (channel['kind']) {
              'email' || 'EMAIL' => ChannelKind.email,
              'handle' || 'HANDLE' => ChannelKind.handle,
              _ => ChannelKind.phone,
            },
            label: channel['label'] as String?,
            value: channel['value']! as String,
          ),
      ],
      notes: [
        for (final note in notes)
          PersonNote(
            id: note['id']! as String,
            body: note['body']! as String,
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              note['created_at']! as int,
              isUtc: true,
            ).toLocal(),
            pinned: (note['pinned']! as int) == 1,
            happenedOn: note['happened_on'] as String?,
          ),
      ],
      gifts: [
        for (final gift in gifts)
          GiftIdea(
            id: gift['id']! as String,
            idea: gift['idea']! as String,
            url: gift['url'] as String?,
            givenAt: gift['given_at'] == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(
                    gift['given_at']! as int,
                    isUtc: true,
                  ).toLocal(),
          ),
      ],
    );
  }

  static List<PersonConnection> _connections(Object? encoded) {
    if (encoded is! String) return const [];
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! List<Object?>) return const [];
      return [
        for (final item in decoded)
          if (item is Map<String, Object?> &&
              item['personId'] is String &&
              item['closeness'] is int &&
              Closeness.fromValue(item['closeness']! as int) != null)
            PersonConnection(
              personId: item['personId']! as String,
              closeness: Closeness.fromValue(item['closeness']! as int)!,
            ),
      ];
    } on FormatException {
      return const [];
    }
  }

  Future<List<PersonGroup>> _groups(DatabaseExecutor db) async {
    final rows = await db.query(
      'money_group',
      where: 'namespace = ? AND removed = 0 AND archived = 0',
      whereArgs: [namespace],
      orderBy: 'ord ASC, name ASC',
    );
    // Only members who are still somebody. Deleting a person takes them out of
    // their groups on the server without the groups themselves changing, so no
    // delta says so, and a group saved with them still in it is refused.
    final members = await db.rawQuery(
      'SELECT m.* FROM money_group_member m JOIN person p '
      'ON p.namespace = m.namespace AND p.id = m.person_id AND p.removed = 0 '
      'WHERE m.namespace = ? ORDER BY m.rowid',
      [namespace],
    );
    final byGroup = <String, List<String>>{};
    for (final member in members) {
      byGroup
          .putIfAbsent(member['group_id']! as String, () => [])
          .add(member['person_id']! as String);
    }
    return [
      for (final row in rows)
        PersonGroup(
          id: row['id']! as String,
          name: row['name']! as String,
          colorValue: row['color']! as int,
          emoji: row['emoji'] as String?,
          order: row['ord']! as int,
          archived: (row['archived']! as int) == 1,
          memberIds: byGroup[row['id']] ?? const [],
        ),
    ];
  }

  static const _maxIdsPerQuery = 500;

  Future<Map<String, List<ExpenseShare>>> _sharesFor(
    DatabaseExecutor db,
    List<String> expenseIds,
  ) async {
    // In batches: a query may only carry so many ids, and on an older Android
    // that is 999 — a few years of bills.
    final rows = <Map<String, Object?>>[];
    for (var i = 0; i < expenseIds.length; i += _maxIdsPerQuery) {
      final batch = expenseIds.sublist(
        i,
        min(i + _maxIdsPerQuery, expenseIds.length),
      );
      rows.addAll(
        await db.rawQuery(
          'SELECT * FROM money_expense_share WHERE namespace = ? '
          'AND expense_id IN (${List.filled(batch.length, '?').join(',')}) '
          // As they were saved. The order decides who absorbs the odd cent, so
          // reopening a bill in another one would move it.
          'ORDER BY rowid',
          [namespace, ...batch],
        ),
      );
    }
    final byExpense = <String, List<ExpenseShare>>{};
    for (final row in rows) {
      byExpense
          .putIfAbsent(row['expense_id']! as String, () => [])
          .add(
            ExpenseShare(
              personId: row['person_id']! as String,
              amountCents: row['amount_cents']! as int,
              percentBp: row['percent_bp'] as int?,
              gifted: (row['gifted']! as int) == 1,
            ),
          );
    }
    return byExpense;
  }

  /// Every bill and payback folded into per-person totals.
  ///
  /// The rules, all from the user's point of view, and the same ones the
  /// server applies:
  ///   · the user paid → each other participant's share is owed to the user
  ///   · someone else paid → only the user's own share matters; what the
  ///     others owe in that case is between them and whoever paid
  ///   · a gifted share moves no balance, it only adds to "covered"
  ///   · a payback moves the balance back toward zero
  Future<Map<String, _Totals>> _totals(DatabaseExecutor db) async {
    final totals = <String, _Totals>{};
    _Totals forPerson(String id) => totals.putIfAbsent(id, _Totals.new);

    final expenses = await db.query(
      'money_expense',
      columns: ['id', 'date_key', 'paid_by', 'my_share_cents'],
      where: 'namespace = ? AND removed = 0',
      whereArgs: [namespace],
    );
    final shares = await _sharesFor(db, [
      for (final row in expenses) row['id']! as String,
    ]);

    final thisYear = '${DateTime.now().toUtc().year}';

    for (final row in expenses) {
      final dateKey = row['date_key']! as String;
      final paidBy = row['paid_by'] as String?;
      if (paidBy == null) {
        for (final share in shares[row['id']] ?? const <ExpenseShare>[]) {
          final totalsFor = forPerson(share.personId);
          if (share.gifted) {
            totalsFor.coveredCents += share.amountCents;
            if (dateKey.startsWith(thisYear)) {
              totalsFor.coveredThisYearCents += share.amountCents;
            }
          } else {
            totalsFor.balanceCents += share.amountCents;
          }
          totalsFor.touch(dateKey);
        }
      } else {
        final totalsFor = forPerson(paidBy);
        totalsFor.balanceCents -= row['my_share_cents']! as int;
        totalsFor.touch(dateKey);
      }
    }

    final settlements = await db.query(
      'money_settlement',
      columns: ['person_id', 'amount_cents', 'direction', 'date_key'],
      where: 'namespace = ? AND removed = 0',
      whereArgs: [namespace],
    );
    for (final row in settlements) {
      final totalsFor = forPerson(row['person_id']! as String);
      final amount = row['amount_cents']! as int;
      totalsFor.balanceCents += row['direction'] == 'TO_ME' ? -amount : amount;
      totalsFor.touch(row['date_key']! as String);
    }

    return totals;
  }

  Expense _expenseFromRow(
    Map<String, Object?> row,
    List<ExpenseShare> shares,
  ) => Expense(
    id: row['id']! as String,
    description: row['description']! as String,
    amountCents: row['amount_cents']! as int,
    dateKey: row['date_key']! as String,
    paidByPersonId: row['paid_by'] as String?,
    groupId: row['group_id'] as String?,
    splitMode: SplitMode.fromWire(row['split_mode'] as String?),
    myShareCents: row['my_share_cents']! as int,
    notes: row['notes']! as String,
    shares: shares,
    createdAt: DateTime.parse(row['created_at']! as String).toLocal(),
  );

  Settlement _settlementFromRow(Map<String, Object?> row) => Settlement(
    id: row['id']! as String,
    personId: row['person_id']! as String,
    amountCents: row['amount_cents']! as int,
    direction: SettlementDirection.fromWire(row['direction'] as String?),
    dateKey: row['date_key']! as String,
    notes: row['notes']! as String,
    createdAt: DateTime.parse(row['created_at']! as String).toLocal(),
  );

  static String _encodeCursor(String dateKey, String createdAt, String id) =>
      '$dateKey|$createdAt|$id';

  static ({String dateKey, String createdAt, String id})? _decodeCursor(
    String? value,
  ) {
    if (value == null) return null;
    final parts = value.split('|');
    if (parts.length != 3) return null;
    return (dateKey: parts[0], createdAt: parts[1], id: parts[2]);
  }
}

class _Totals {
  int balanceCents = 0;
  int coveredCents = 0;
  int coveredThisYearCents = 0;
  String? lastActivity;

  void touch(String dateKey) {
    if (lastActivity == null || dateKey.compareTo(lastActivity!) > 0) {
      lastActivity = dateKey;
    }
  }
}
