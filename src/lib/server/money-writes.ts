import { db, dbWithDeleted } from "@/lib/db";
import { isUntouched, retryOnRace, sameFields } from "@/lib/replay";
import { toExpenseDTO, toGroupDTO, toSettlementDTO } from "@/lib/serializers";
import {
  claimMoneyId,
  dateFromKey,
  resolveSplit,
  todayKey,
} from "@/lib/server/money";
import {
  livingPeople,
  ownsPeople,
  releaseDeletedName,
  restoreAsArchived,
  reviveDeletedGroup,
} from "@/lib/server/tombstones";
import type { SplitParticipant, SplitShare } from "@/lib/split";
import type { ExpenseDTO, PersonGroupDTO, SettlementDTO } from "@/lib/types";
import type {
  CreateExpenseInput,
  CreateGroupInput,
  CreateSettlementInput,
  UpdateExpenseInput,
  UpdateGroupInput,
} from "@/lib/validations";

/**
 * Everything that writes a bill, a payback or a group.
 *
 * One implementation behind both the browser routes and the mobile contract.
 * Routes validate, authorise and choose the status code; what a write means
 * is decided here.
 */

/** A considered no. `conflict` marks the ones the browser answers with 409. */
export type Refusal = { ok: false; error: string; conflict?: boolean };

// --- Bills ---

/**
 * The group a bill is filed under. One deleted since leaves the bill without
 * a label, which is what deleting it did to every older bill; `undefined`
 * means it was never this user's.
 */
async function usableGroup(
  userId: string,
  groupId: string | null,
): Promise<string | null | undefined> {
  if (!groupId) return null;
  const group = await dbWithDeleted.personGroup.findFirst({
    where: { id: groupId, userId },
    select: { deletedAt: true },
  });
  if (!group) return undefined;
  return group.deletedAt ? null : groupId;
}

function shareRows(shares: SplitShare[]) {
  return shares.map((s) => ({
    personId: s.personId,
    amountCents: s.amountCents,
    percentBp: s.percentBp,
    gifted: s.gifted,
  }));
}

function findExpense(id: string) {
  return dbWithDeleted.expense.findUnique({
    where: { id },
    include: { shares: true },
  });
}

type ExpenseRow = NonNullable<Awaited<ReturnType<typeof findExpense>>>;

export async function createExpense(
  userId: string,
  { id, ...d }: CreateExpenseInput & { id?: string },
): Promise<{ ok: true; expense: ExpenseDTO; created: boolean } | Refusal> {
  return retryOnRace(async () => {
    const claim = await claimMoneyId(userId, id, findExpense);
    if (claim.kind === "replay") {
      if (!isUntouched(claim.row)) {
        return { ok: true, expense: toExpenseDTO(claim.row), created: false };
      }
      const saved = await updateExpense(userId, claim.row, d);
      return saved.ok ? { ...saved, created: false } : saved;
    }

    const groupId = await usableGroup(userId, d.groupId ?? null);
    if (groupId === undefined) return { ok: false, error: "Unknown group" };

    const split = await resolveSplit({
      userId,
      amountCents: d.amountCents,
      splitMode: d.splitMode,
      includeMe: d.includeMe,
      participants: d.participants,
      paidByPersonId: d.paidByPersonId ?? null,
    });
    if (!split.ok) return split;

    const expense = await db.expense.create({
      data: {
        ...(claim.id ? { id: claim.id } : {}),
        userId,
        description: d.description,
        amountCents: d.amountCents,
        date: dateFromKey(d.date ?? todayKey()),
        paidByPersonId: d.paidByPersonId ?? null,
        groupId,
        splitMode: d.splitMode,
        myShareCents: split.myShareCents,
        notes: d.notes,
        shares: { create: shareRows(split.shares) },
      },
      include: { shares: true },
    });
    return { ok: true, expense: toExpenseDTO(expense), created: true };
  });
}

/**
 * Edits a bill. Anything that can move the numbers re-runs the split, so the
 * shares never drift out of step with the total; anything left out stays as
 * it is.
 */
export async function updateExpense(
  userId: string,
  existing: ExpenseRow,
  d: UpdateExpenseInput,
): Promise<{ ok: true; expense: ExpenseDTO } | Refusal> {
  const groupId =
    d.groupId === undefined
      ? existing.groupId
      : await usableGroup(userId, d.groupId);
  if (groupId === undefined) return { ok: false, error: "Unknown group" };

  const amountCents = d.amountCents ?? existing.amountCents;
  const splitMode = d.splitMode ?? existing.splitMode;
  const paidByPersonId =
    d.paidByPersonId === undefined ? existing.paidByPersonId : d.paidByPersonId;

  const touchesSplit =
    d.amountCents !== undefined ||
    d.splitMode !== undefined ||
    d.includeMe !== undefined ||
    d.participants !== undefined ||
    d.paidByPersonId !== undefined;

  let myShareCents = existing.myShareCents;
  let shares: SplitShare[] | undefined;
  if (touchesSplit) {
    // Fields the caller left out fall back to how the expense already looks.
    const participants: SplitParticipant[] =
      d.participants ?? shareRows(existing.shares);
    const split = await resolveSplit({
      userId,
      amountCents,
      splitMode,
      includeMe: d.includeMe ?? existing.myShareCents > 0,
      participants,
      paidByPersonId,
    });
    if (!split.ok) return split;
    myShareCents = split.myShareCents;
    shares = split.shares;
  }

  const before = toExpenseDTO(existing);
  const next = { groupId, amountCents, splitMode, paidByPersonId, myShareCents };
  const text = { description: d.description, notes: d.notes };
  if (sameFields({ ...before }, { ...next, ...text, date: d.date, shares })) {
    return { ok: true, expense: before };
  }

  const expense = await db.expense.update({
    where: { id: existing.id },
    data: {
      ...next,
      ...text,
      ...(d.date !== undefined ? { date: dateFromKey(d.date) } : {}),
      ...(shares
        ? { shares: { deleteMany: {}, create: shareRows(shares) } }
        : {}),
    },
    include: { shares: true },
  });
  return { ok: true, expense: toExpenseDTO(expense) };
}

// --- Paybacks ---

export async function createSettlement(
  userId: string,
  { id, ...d }: CreateSettlementInput & { id?: string },
): Promise<
  { ok: true; settlement: SettlementDTO; created: boolean } | Refusal
> {
  return retryOnRace(async () => {
    // Without this, a payback whose response was lost is recorded twice and
    // the balance overshoots past zero.
    const claim = await claimMoneyId(userId, id, (candidate) =>
      dbWithDeleted.settlement.findUnique({ where: { id: candidate } }),
    );
    if (claim.kind === "replay") {
      const settlement = toSettlementDTO(claim.row);
      return { ok: true, settlement, created: false };
    }

    if (!(await ownsPeople(userId, [d.personId]))) {
      return { ok: false, error: "Unknown person" };
    }
    await restoreAsArchived(userId, [d.personId]);

    const settlement = await db.settlement.create({
      data: {
        ...(claim.id ? { id: claim.id } : {}),
        userId,
        personId: d.personId,
        amountCents: d.amountCents,
        direction: d.direction,
        date: dateFromKey(d.date ?? todayKey()),
        notes: d.notes,
      },
    });
    return { ok: true, settlement: toSettlementDTO(settlement), created: true };
  });
}

// --- Groups ---

function findGroup(id: string) {
  return dbWithDeleted.personGroup.findUnique({
    where: { id },
    include: { members: true },
  });
}

type GroupRow = NonNullable<Awaited<ReturnType<typeof findGroup>>>;

/**
 * Creates a group. `found` means the answer is a row that was already there,
 * which a phone adopts and the browser turns into a refusal.
 */
export async function createGroup(
  userId: string,
  { id, ...d }: CreateGroupInput & { id?: string },
): Promise<
  | { ok: true; group: PersonGroupDTO; outcome: "created" | "revived" | "found" }
  | Refusal
> {
  return retryOnRace(async () => {
    const claim = await claimMoneyId(userId, id, findGroup);
    if (claim.kind === "replay") {
      if (isUntouched(claim.row)) {
        const saved = await updateGroup(userId, claim.row, d);
        if (saved.ok) return { ...saved, outcome: "found" };
      }
      return { ok: true, group: toGroupDTO(claim.row), outcome: "found" };
    }

    const memberIds = await livingPeople(userId, d.memberIds);
    if (!memberIds) return { ok: false, error: "Unknown person" };

    // Like people: a name that already exists is the same group.
    const existing = await db.personGroup.findFirst({
      where: { userId, name: d.name },
      include: { members: true },
    });
    if (existing) {
      return { ok: true, group: toGroupDTO(existing), outcome: "found" };
    }

    const revived = await reviveDeletedGroup(userId, { ...d, memberIds });
    if (revived) {
      return { ok: true, group: toGroupDTO(revived), outcome: "revived" };
    }

    const order = await db.personGroup.count({ where: { userId } });
    const group = await db.personGroup.create({
      data: {
        ...(claim.id ? { id: claim.id } : {}),
        userId,
        name: d.name,
        color: d.color ?? "#6366f1",
        emoji: d.emoji ?? null,
        order,
        members: { create: memberIds.map((personId) => ({ personId })) },
      },
      include: { members: true },
    });
    return { ok: true, group: toGroupDTO(group), outcome: "created" };
  });
}

export async function updateGroup(
  userId: string,
  existing: GroupRow,
  d: UpdateGroupInput,
): Promise<{ ok: true; group: PersonGroupDTO } | Refusal> {
  if (d.name !== undefined && d.name !== existing.name) {
    const taken = await db.personGroup.findFirst({
      where: { userId, name: d.name, id: { not: existing.id } },
      select: { id: true },
    });
    if (taken) {
      return {
        ok: false,
        error: `You already have a group called ${d.name}`,
        conflict: true,
      };
    }
    await releaseDeletedName("personGroup", userId, d.name);
  }

  let memberIds: string[] | undefined;
  if (d.memberIds !== undefined) {
    const living = await livingPeople(userId, d.memberIds);
    if (!living) return { ok: false, error: "Unknown person" };
    memberIds = living;
  }

  const before = toGroupDTO(existing);
  if (sameFields({ ...before }, { ...d, memberIds })) {
    return { ok: true, group: before };
  }

  const group = await db.personGroup.update({
    where: { id: existing.id },
    data: {
      name: d.name,
      color: d.color,
      emoji: d.emoji,
      order: d.order,
      ...(d.archived !== undefined
        ? { archivedAt: d.archived ? new Date() : null }
        : {}),
      // Written out because a change of members alone touches no column of the
      // group itself, and the delta feed goes by `updatedAt`.
      updatedAt: new Date(),
      // Membership is replaced wholesale — the editor sends the full set.
      ...(memberIds
        ? {
            members: {
              deleteMany: {},
              create: memberIds.map((personId) => ({ personId })),
            },
          }
        : {}),
    },
    include: { members: true },
  });
  return { ok: true, group: toGroupDTO(group) };
}
