import 'package:luqa/features/money/domain/money_models.dart';
// One write shape for a person, wherever they were added from. Identity is
// People's; money adds a person as a side effect of splitting a bill with
// them, and that is the same write.
export 'package:luqa/features/people/data/people_repository.dart'
    show PersonWrite;
import 'package:luqa/features/people/data/people_repository.dart';
import 'package:luqa/features/money/domain/money_split.dart';

/// A bill as the editor hands it over: the total, who was there, and how it is
/// to be divided. The shares themselves are never sent — both this device and
/// the server derive them from these rules, so they cannot disagree.
class ExpenseWrite {
  const ExpenseWrite({
    required this.description,
    required this.amountCents,
    required this.dateKey,
    required this.paidByPersonId,
    required this.groupId,
    required this.splitMode,
    required this.includeMe,
    required this.participants,
    required this.notes,
  });

  final String description;
  final int amountCents;
  final String dateKey;

  /// Null means the user paid.
  final String? paidByPersonId;

  final String? groupId;
  final SplitMode splitMode;
  final bool includeMe;
  final List<SplitParticipant> participants;
  final String notes;

  ExpenseWrite copyWith({
    String? description,
    int? amountCents,
    String? dateKey,
    String? paidByPersonId,
    bool clearPaidBy = false,
    String? groupId,
    bool clearGroup = false,
    SplitMode? splitMode,
    bool? includeMe,
    List<SplitParticipant>? participants,
    String? notes,
  }) => ExpenseWrite(
    description: description ?? this.description,
    amountCents: amountCents ?? this.amountCents,
    dateKey: dateKey ?? this.dateKey,
    paidByPersonId: clearPaidBy ? null : paidByPersonId ?? this.paidByPersonId,
    groupId: clearGroup ? null : groupId ?? this.groupId,
    splitMode: splitMode ?? this.splitMode,
    includeMe: includeMe ?? this.includeMe,
    participants: participants ?? this.participants,
    notes: notes ?? this.notes,
  );

  /// This bill with everyone on it known by the id [idOf] gives them.
  ///
  /// Two of the ids can turn out to be one person — somebody added here who the
  /// server already had, picked alongside themselves. A bill names nobody
  /// twice, so what the two carried goes onto the one.
  ExpenseWrite withPeople(String Function(String id) idOf) {
    final merged = <String, SplitParticipant>{};
    for (final participant in participants) {
      final id = idOf(participant.personId);
      final twin = merged[id];
      merged[id] = SplitParticipant(
        personId: id,
        percentBp: _sum(twin?.percentBp, participant.percentBp),
        amountCents: _sum(twin?.amountCents, participant.amountCents),
        gifted: participant.gifted && (twin?.gifted ?? true),
      );
    }
    final payer = paidByPersonId;
    return copyWith(
      paidByPersonId: payer == null ? null : idOf(payer),
      participants: merged.values.toList(growable: false),
    );
  }

  static int? _sum(int? a, int? b) =>
      a == null && b == null ? null : (a ?? 0) + (b ?? 0);

  /// The bill as it will be stored, computed here so the screen can show the
  /// row the instant it is saved rather than after a round trip.
  Expense resolve({required String id, required DateTime createdAt}) {
    final split = computeSplit(
      amountCents: amountCents,
      mode: splitMode,
      participants: paidByPersonId == null
          ? participants
          // A treat only means something when the user is the one who paid.
          : [for (final p in participants) p.copyWith(gifted: false)],
      includeMe: includeMe,
    );
    return Expense(
      id: id,
      description: description,
      amountCents: amountCents,
      dateKey: dateKey,
      paidByPersonId: paidByPersonId,
      groupId: groupId,
      splitMode: splitMode,
      myShareCents: split.myShareCents,
      notes: notes,
      shares: split.shares,
      createdAt: createdAt,
    );
  }
}

class SettlementWrite {
  const SettlementWrite({
    required this.personId,
    required this.amountCents,
    required this.direction,
    required this.dateKey,
    required this.notes,
  });

  final String personId;
  final int amountCents;
  final SettlementDirection direction;
  final String dateKey;
  final String notes;
}

class GroupWrite {
  const GroupWrite({
    required this.name,
    required this.colorValue,
    required this.emoji,
    required this.memberIds,
  });

  final String name;
  final int colorValue;
  final String? emoji;
  final List<String> memberIds;
}

abstract interface class MoneyRepository {
  Future<MoneyOverview> loadOverview();

  Future<ExpensePage> loadExpenses({
    String? personId,
    String? groupId,
    String? cursor,
    int limit = 20,
  });

  /// [id] is the identity the device already gave the bill. Sending it makes
  /// the create idempotent, so a retry after a lost response cannot charge
  /// everyone twice.
  Future<Expense> createExpense({String? id, required ExpenseWrite write});

  Future<Expense> updateExpense(String id, ExpenseWrite write);

  Future<void> deleteExpense(String id);

  Future<PersonLedger> loadLedger(String personId);

  Future<Person> createPerson({String? id, required PersonWrite write});

  Future<Person> updatePerson({
    required String id,
    String? name,
    int? colorValue,
    String? emoji,
    bool clearEmoji = false,
    int? defaultPercent,
    bool clearDefaultPercent = false,
    int? order,
    bool? archived,
  });

  /// Removes someone outright when nothing references them, and archives them
  /// otherwise so the history behind their balance survives.
  Future<void> deletePerson(String id);

  Future<PersonGroup> createGroup({String? id, required GroupWrite write});

  Future<PersonGroup> updateGroup({
    required String id,
    String? name,
    int? colorValue,
    String? emoji,
    bool clearEmoji = false,
    List<String>? memberIds,
    bool? archived,
  });

  Future<void> deleteGroup(String id);

  Future<Settlement> createSettlement({
    String? id,
    required SettlementWrite write,
  });

  Future<void> deleteSettlement(String id);
}
