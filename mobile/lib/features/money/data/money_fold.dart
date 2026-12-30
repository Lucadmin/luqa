import 'package:luqa/features/money/data/money_outbox.dart';
import 'package:luqa/features/money/data/money_repository.dart';
import 'package:luqa/features/money/domain/money_models.dart';

/// Keeping the queue of unsent money writes as small as it can honestly be.
///
/// A bill edited five times offline should leave one request behind, and a
/// bill created and deleted before it ever synced should leave none. That is
/// all this does now: the rows themselves live in the device's own tables, so
/// nothing here has to reconstruct what a screen should show.

List<MoneyMutation> foldMoney(List<MoneyMutation> queue, MoneyMutation next) {
  switch (next) {
    case UpdateExpense(:final expenseId, :final write):
      return _foldInto(
        queue,
        next,
        (pending) => switch (pending) {
          // Editing a bill that has not been created yet is just a different
          // create; there is nothing on the server to patch.
          CreateExpense(expenseId: final id) when id == expenseId =>
            CreateExpense(
              expenseId: expenseId,
              write: write,
              createdAt: pending.createdAt,
              queuedAt: pending.queuedAt,
            ),
          // A bill is saved wholesale, so only the newest edit matters.
          UpdateExpense(expenseId: final id) when id == expenseId =>
            UpdateExpense(
              expenseId: expenseId,
              write: write,
              previous: pending.previous,
              queuedAt: pending.queuedAt,
            ),
          _ => null,
        },
      );

    case DeleteExpense(previous: final expense):
      // A bill created and deleted on the same offline stretch never has to
      // reach the server at all.
      final createdHere = queue.any(
        (pending) =>
            pending is CreateExpense && pending.expenseId == expense.id,
      );
      final kept = [
        for (final pending in queue)
          if (!_touchesExpense(pending, expense.id)) pending,
      ];
      return createdHere ? kept : [...kept, next];

    case UpdatePerson(:final personId):
      return _foldInto(
        queue,
        next,
        (pending) => switch (pending) {
          CreatePerson(:final person)
              when person.id == personId && _fitsInACreate(next) =>
            CreatePerson(
              person: next.applyTo(person),
              queuedAt: pending.queuedAt,
            ),
          UpdatePerson(personId: final id) when id == personId =>
            next.mergedOver(pending),
          _ => null,
        },
      );

    case DeletePerson(:final personId):
      final createdHere = queue.any(
        (pending) => pending is CreatePerson && pending.person.id == personId,
      );
      // Somebody already on a bill is archived rather than erased, and that is
      // the server's to do: dropping their create would leave the bill behind
      // it naming a person nobody has heard of, and lose the bill.
      if (createdHere && _isNamedInQueue(queue, personId)) {
        return [...queue, next];
      }
      // Everything about somebody the server has still goes: they may only be
      // archived, and a note written the minute before is part of what stays.
      if (!createdHere) return [...queue, next];
      return [
        for (final pending in queue)
          if (!_touchesPerson(pending, personId)) pending,
      ];

    case UpdateGroup(:final groupId):
      return _foldInto(
        queue,
        next,
        (pending) => switch (pending) {
          CreateGroup(:final group) when group.id == groupId => CreateGroup(
            group: next.applyTo(group),
            queuedAt: pending.queuedAt,
          ),
          UpdateGroup(groupId: final id) when id == groupId => next.mergedOver(
            pending,
          ),
          _ => null,
        },
      );

    case DeleteGroup(:final groupId):
      final createdHere = queue.any(
        (pending) => pending is CreateGroup && pending.group.id == groupId,
      );
      final kept = [
        for (final pending in queue)
          if (!_touchesGroup(pending, groupId)) pending,
      ];
      return createdHere ? kept : [...kept, next];

    case DeleteSettlement(previous: final settlement):
      final createdHere = queue.any(
        (pending) =>
            pending is CreateSettlement &&
            pending.settlement.id == settlement.id,
      );
      final kept = [
        for (final pending in queue)
          if (!(pending is CreateSettlement &&
              pending.settlement.id == settlement.id))
            pending,
      ];
      return createdHere ? kept : [...kept, next];

    // A note written and then removed before either reached the server never
    // has to be sent at all — and the removal would 404 on a note the server
    // has never seen, which is a discarded write for something the user
    // already undid.
    case RemovePersonNote(:final noteId):
      return _dropOrQueue(
        queue,
        next,
        noteId,
        (pending) => pending is AddPersonNote,
      );
    case RemovePersonGift(:final giftId):
      return _dropOrQueue(
        queue,
        next,
        giftId,
        (pending) => pending is AddPersonGift,
      );
    case RemovePersonPlace(:final placeId):
      return _dropOrQueue(
        queue,
        next,
        placeId,
        (pending) => pending is AddPersonPlace,
      );

    // Only the newest matters: seeing somebody twice before a sync is one
    // sighting, and a note pinned then unpinned is one state.
    case MarkPersonSeen(:final personId):
      return _replaceMatching(
        queue,
        next,
        (pending) => pending is MarkPersonSeen && pending.personId == personId,
      );
    case UpdatePersonNote(:final noteId):
      return _replaceMatching(
        queue,
        next,
        (pending) => pending is UpdatePersonNote && pending.noteId == noteId,
      );
    case SetGiftGiven(:final giftId):
      return _replaceMatching(
        queue,
        next,
        (pending) => pending is SetGiftGiven && pending.giftId == giftId,
      );

    case CreateExpense() ||
        CreatePerson() ||
        CreateGroup() ||
        CreateSettlement() ||
        AddPersonNote() ||
        AddPersonGift() ||
        AddPersonPlace():
      return [...queue, next];
  }
}

/// Folds an edit into the newest thing already queued about the same row, or
/// queues it behind everything when there is nothing it can go into.
///
/// [absorb] answers with the entry the edit turns a pending one into, or null
/// when the two are not about the same row.
///
/// Folding moves an edit forward to where the older write stands, and that is
/// not always allowed: a bill written before somebody was added, then edited to
/// put them on it, would reach the server ahead of the person it names and be
/// refused. Such an edit waits its turn behind the create it depends on.
List<MoneyMutation> _foldInto(
  List<MoneyMutation> queue,
  MoneyMutation next,
  MoneyMutation? Function(MoneyMutation pending) absorb,
) {
  final names = _namedBy(next);
  for (var i = queue.length - 1; i >= 0; i--) {
    final pending = queue[i];
    final absorbed = absorb(pending);
    if (absorbed != null) {
      return [...queue.take(i), absorbed, ...queue.skip(i + 1)];
    }
    if ((pending is CreatePerson || pending is CreateGroup) &&
        names.contains(pending.subjectId)) {
      break;
    }
  }
  return [...queue, next];
}

/// Everyone and every group a write names besides the row it is about. They
/// have to be on the server before it is.
Set<String> _namedBy(MoneyMutation mutation) => switch (mutation) {
  CreateExpense(:final write) || UpdateExpense(:final write) => {
    for (final participant in write.participants) participant.personId,
    ?write.paidByPersonId,
    ?write.groupId,
  },
  CreateGroup(:final group) => group.memberIds.toSet(),
  UpdateGroup(:final memberIds) => {...?memberIds},
  UpdatePerson(:final connections) => {
    for (final connection in connections ?? const <PersonConnection>[])
      connection.personId,
  },
  CreateSettlement(:final settlement) => {settlement.personId},
  _ => const {},
};

bool _isNamedInQueue(List<MoneyMutation> queue, String id) =>
    queue.any((pending) => _namedBy(pending).contains(id));

/// Whether an edit says only things a create can carry.
///
/// Anything else folded into one would be on this device and never be sent:
/// the create has no field for an archived person, a corrected last-seen date
/// or a connection — and a connection can point at another person who does not
/// exist on the server yet either.
bool _fitsInACreate(UpdatePerson edit) =>
    edit.connections == null &&
    edit.closeness == null &&
    !edit.clearCloseness &&
    edit.lastSeenAt == null &&
    !edit.clearLastSeen &&
    edit.archived == null &&
    edit.order == null;

/// Drops a queued create and its removal, or queues the removal when the row
/// already exists on the server.
List<MoneyMutation> _dropOrQueue(
  List<MoneyMutation> queue,
  MoneyMutation removal,
  String rowId,
  bool Function(MoneyMutation) isCreate,
) {
  final createdHere = queue.any(
    (pending) => isCreate(pending) && pending.subjectId == rowId,
  );
  final kept = [
    for (final pending in queue)
      if (pending.subjectId != rowId) pending,
  ];
  return createdHere ? kept : [...kept, removal];
}

/// Keeps one mutation per subject, in the position the first one took, so the
/// order the user did things in survives the collapse.
List<MoneyMutation> _replaceMatching(
  List<MoneyMutation> queue,
  MoneyMutation next,
  bool Function(MoneyMutation) matches,
) {
  var absorbed = false;
  final folded = <MoneyMutation>[];
  for (final pending in queue) {
    if (matches(pending)) {
      folded.add(next);
      absorbed = true;
    } else {
      folded.add(pending);
    }
  }
  return absorbed ? folded : [...folded, next];
}

bool _touchesExpense(MoneyMutation pending, String expenseId) =>
    switch (pending) {
      CreateExpense(expenseId: final id) => id == expenseId,
      UpdateExpense(expenseId: final id) => id == expenseId,
      DeleteExpense(:final previous) => previous.id == expenseId,
      _ => false,
    };

bool _touchesPerson(
  MoneyMutation pending,
  String personId,
) => switch (pending) {
  CreatePerson(:final person) => person.id == personId,
  UpdatePerson(personId: final id) => id == personId,
  DeletePerson(personId: final id) => id == personId,
  // Their record goes with them. A note still queued against somebody removed
  // before either write synced has nowhere to land.
  MarkPersonSeen(personId: final id) => id == personId,
  AddPersonNote(personId: final id) => id == personId,
  UpdatePersonNote(personId: final id) => id == personId,
  RemovePersonNote(personId: final id) => id == personId,
  AddPersonGift(personId: final id) => id == personId,
  SetGiftGiven(personId: final id) => id == personId,
  RemovePersonGift(personId: final id) => id == personId,
  AddPersonPlace(personId: final id) => id == personId,
  RemovePersonPlace(personId: final id) => id == personId,
  _ => false,
};

bool _touchesGroup(MoneyMutation pending, String groupId) => switch (pending) {
  CreateGroup(:final group) => group.id == groupId,
  UpdateGroup(groupId: final id) => id == groupId,
  DeleteGroup(groupId: final id) => id == groupId,
  _ => false,
};

bool _touchesSettlement(MoneyMutation pending, String settlementId) =>
    switch (pending) {
      CreateSettlement(:final settlement) => settlement.id == settlementId,
      DeleteSettlement(:final previous) => previous.id == settlementId,
      _ => false,
    };

/// Whether [pending] changes the row [id] of [table].
bool touchesRow(MoneyMutation pending, String table, String id) =>
    switch (table) {
      'money_expense' => _touchesExpense(pending, id),
      'person' => _touchesPerson(pending, id),
      'money_group' => _touchesGroup(pending, id),
      'money_settlement' => _touchesSettlement(pending, id),
      _ => false,
    };

List<MoneyMutation> remapPersonId(
  List<MoneyMutation> queue,
  String from,
  String to,
) {
  if (from == to) return queue;
  return [
    for (final pending in queue)
      switch (pending) {
        CreateExpense(:final expenseId, :final write) => CreateExpense(
          expenseId: expenseId,
          write: _remapWrite(write, from, to),
          createdAt: pending.createdAt,
          queuedAt: pending.queuedAt,
        ),
        UpdateExpense(:final expenseId, :final write, :final previous) =>
          UpdateExpense(
            expenseId: expenseId,
            write: _remapWrite(write, from, to),
            previous: previous,
            queuedAt: pending.queuedAt,
          ),
        CreateGroup(:final group) when group.memberIds.contains(from) =>
          CreateGroup(
            group: group.copyWith(
              memberIds: [
                for (final id in group.memberIds) id == from ? to : id,
              ],
            ),
            queuedAt: pending.queuedAt,
          ),
        UpdateGroup(:final memberIds) when memberIds?.contains(from) ?? false =>
          UpdateGroup(
            groupId: pending.groupId,
            name: pending.name,
            colorValue: pending.colorValue,
            emoji: pending.emoji,
            clearEmoji: pending.clearEmoji,
            memberIds: [for (final id in memberIds!) id == from ? to : id],
            archived: pending.archived,
            queuedAt: pending.queuedAt,
          ),
        CreatePerson(:final person)
            when person.connections.any(
              (connection) => connection.personId == from,
            ) =>
          CreatePerson(
            person: person.copyWith(
              connections: [
                for (final connection in person.connections)
                  PersonConnection(
                    personId: connection.personId == from
                        ? to
                        : connection.personId,
                    closeness: connection.closeness,
                  ),
              ],
            ),
            queuedAt: pending.queuedAt,
          ),
        UpdatePerson(:final personId, :final connections)
            when personId == from ||
                (connections?.any(
                      (connection) => connection.personId == from,
                    ) ??
                    false) =>
          UpdatePerson(
            personId: personId == from ? to : personId,
            name: pending.name,
            colorValue: pending.colorValue,
            emoji: pending.emoji,
            clearEmoji: pending.clearEmoji,
            defaultPercent: pending.defaultPercent,
            clearDefaultPercent: pending.clearDefaultPercent,
            order: pending.order,
            archived: pending.archived,
            nickname: pending.nickname,
            clearNickname: pending.clearNickname,
            birthday: pending.birthday,
            clearBirthday: pending.clearBirthday,
            cadenceDays: pending.cadenceDays,
            clearCadence: pending.clearCadence,
            closeness: pending.closeness,
            clearCloseness: pending.clearCloseness,
            lastSeenAt: pending.lastSeenAt,
            clearLastSeen: pending.clearLastSeen,
            connections: connections == null
                ? null
                : [
                    for (final connection in connections)
                      PersonConnection(
                        personId: connection.personId == from
                            ? to
                            : connection.personId,
                        closeness: connection.closeness,
                      ),
                  ],
            queuedAt: pending.queuedAt,
          ),
        DeletePerson(:final personId) when personId == from => DeletePerson(
          personId: to,
          queuedAt: pending.queuedAt,
        ),
        // Their record follows them. A note or a gift idea still queued
        // against the id this device made up would otherwise be sent to a
        // person the server has never heard of, and discarded.
        MarkPersonSeen(:final personId) when personId == from => MarkPersonSeen(
          personId: to,
          personName: pending.personName,
          seenAt: pending.seenAt,
          queuedAt: pending.queuedAt,
        ),
        AddPersonNote(:final personId) when personId == from => AddPersonNote(
          personId: to,
          personName: pending.personName,
          noteId: pending.noteId,
          body: pending.body,
          pinned: pending.pinned,
          happenedOn: pending.happenedOn,
          queuedAt: pending.queuedAt,
        ),
        UpdatePersonNote(:final personId) when personId == from =>
          UpdatePersonNote(
            personId: to,
            personName: pending.personName,
            noteId: pending.noteId,
            body: pending.body,
            pinned: pending.pinned,
            queuedAt: pending.queuedAt,
          ),
        RemovePersonNote(:final personId) when personId == from =>
          RemovePersonNote(
            personId: to,
            personName: pending.personName,
            noteId: pending.noteId,
            queuedAt: pending.queuedAt,
          ),
        AddPersonGift(:final personId) when personId == from => AddPersonGift(
          personId: to,
          personName: pending.personName,
          giftId: pending.giftId,
          idea: pending.idea,
          url: pending.url,
          queuedAt: pending.queuedAt,
        ),
        SetGiftGiven(:final personId) when personId == from => SetGiftGiven(
          personId: to,
          personName: pending.personName,
          giftId: pending.giftId,
          givenAt: pending.givenAt,
          queuedAt: pending.queuedAt,
        ),
        RemovePersonGift(:final personId) when personId == from =>
          RemovePersonGift(
            personId: to,
            personName: pending.personName,
            giftId: pending.giftId,
            queuedAt: pending.queuedAt,
          ),
        AddPersonPlace(:final personId) when personId == from => AddPersonPlace(
          personId: to,
          personName: pending.personName,
          placeId: pending.placeId,
          label: pending.label,
          city: pending.city,
          country: pending.country,
          cityId: pending.cityId,
          isPrimary: pending.isPrimary,
          queuedAt: pending.queuedAt,
        ),
        RemovePersonPlace(:final personId) when personId == from =>
          RemovePersonPlace(
            personId: to,
            personName: pending.personName,
            placeId: pending.placeId,
            queuedAt: pending.queuedAt,
          ),
        CreateSettlement(:final settlement) when settlement.personId == from =>
          CreateSettlement(
            settlement: Settlement(
              id: settlement.id,
              personId: to,
              amountCents: settlement.amountCents,
              direction: settlement.direction,
              dateKey: settlement.dateKey,
              notes: settlement.notes,
              createdAt: settlement.createdAt,
            ),
            queuedAt: pending.queuedAt,
          ),
        _ => pending,
      },
  ];
}

ExpenseWrite _remapWrite(ExpenseWrite write, String from, String to) {
  final touchesPayer = write.paidByPersonId == from;
  final touchesParticipant = write.participants.any(
    (participant) => participant.personId == from,
  );
  if (!touchesPayer && !touchesParticipant) return write;
  return write.withPeople((id) => id == from ? to : id);
}

/// Rewrites references to a group this device named itself.
List<MoneyMutation> remapGroupId(
  List<MoneyMutation> queue,
  String from,
  String to,
) {
  if (from == to) return queue;
  return [
    for (final pending in queue)
      switch (pending) {
        CreateExpense(:final expenseId, :final write)
            when write.groupId == from =>
          CreateExpense(
            expenseId: expenseId,
            write: write.copyWith(groupId: to),
            createdAt: pending.createdAt,
            queuedAt: pending.queuedAt,
          ),
        UpdateExpense(:final expenseId, :final write, :final previous)
            when write.groupId == from =>
          UpdateExpense(
            expenseId: expenseId,
            write: write.copyWith(groupId: to),
            previous: previous,
            queuedAt: pending.queuedAt,
          ),
        UpdateGroup(:final groupId) when groupId == from => UpdateGroup(
          groupId: to,
          name: pending.name,
          colorValue: pending.colorValue,
          emoji: pending.emoji,
          clearEmoji: pending.clearEmoji,
          memberIds: pending.memberIds,
          archived: pending.archived,
          queuedAt: pending.queuedAt,
        ),
        DeleteGroup(:final groupId) when groupId == from => DeleteGroup(
          groupId: to,
          queuedAt: pending.queuedAt,
        ),
        _ => pending,
      },
  ];
}
