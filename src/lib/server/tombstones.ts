import { dbWithDeleted } from "@/lib/db";
import {
  type PersonProfilePatch,
  profileUpdateData,
} from "@/lib/person-profile";

/**
 * Re-adding something you deleted gives you the original back.
 *
 * Deleting a row now leaves it in place with a `deletedAt`, and the unique
 * keys on these tables — a person's name, a gym's code — do not care whether
 * a row is deleted. So creating "Mira" again after deleting "Mira" would
 * collide with a row nobody can see.
 *
 * Reviving is the better answer anyway. The user's mental model is that they
 * are adding Mira, not a second Mira, and every bill that ever pointed at her
 * still does. A fresh row would strand all of it.
 *
 * Each helper revives a deleted row and returns it, or returns null when
 * nothing deleted is in the way. Callers keep their own handling of a live
 * duplicate — the browser refuses one, a phone answers with the row it found.
 */

export async function reviveDeletedPerson(
  userId: string,
  input: PersonProfilePatch & {
    name: string;
    color?: string;
    emoji?: string | null;
    defaultPercent?: number | null;
  },
) {
  const existing = await dbWithDeleted.person.findFirst({
    where: { userId, name: input.name },
  });
  if (!existing?.deletedAt) return null;
  return dbWithDeleted.person.update({
    where: { id: existing.id },
    data: {
      // What was typed this time wins; what was left blank keeps the value the
      // row already had, so coming back does not cost anybody their birthday.
      ...stated(profileUpdateData(input)),
      ...stated({
        color: input.color,
        emoji: input.emoji,
        defaultPercent: input.defaultPercent,
      }),
      // Deleted and archived are different states, and coming back should not
      // silently leave someone hidden from every list.
      deletedAt: null,
      archivedAt: null,
    },
  });
}

/** The fields of [values] that actually say something. */
function stated<T extends object>(values: T): Partial<T> {
  return Object.fromEntries(
    Object.entries(values).filter(([, value]) => value != null),
  ) as Partial<T>;
}

export async function reviveDeletedGroup(
  userId: string,
  input: {
    name: string;
    color?: string;
    emoji?: string | null;
    memberIds: string[];
  },
) {
  const existing = await dbWithDeleted.personGroup.findFirst({
    where: { userId, name: input.name },
  });
  if (!existing?.deletedAt) return null;
  return dbWithDeleted.personGroup.update({
    where: { id: existing.id },
    data: {
      ...stated({ color: input.color, emoji: input.emoji }),
      deletedAt: null,
      archivedAt: null,
      // Who is in it was just chosen. The old membership is not a better guess.
      members: {
        deleteMany: {},
        create: input.memberIds.map((personId) => ({ personId })),
      },
    },
    include: { members: true },
  });
}

/**
 * Lets a live row take a name that only a deleted one is still holding.
 *
 * The unique keys do not know about `deletedAt`, so renaming "Jo" to "Mira"
 * after deleting Mira violates a constraint nobody can see. That surfaces as a
 * 500, which a phone retries for ever with everything else queued behind it.
 * The deleted row gives the name up: only its id still matters to anybody.
 */
export async function releaseDeletedName(
  model: "person" | "personGroup" | "category" | "exercise",
  userId: string,
  name: string,
) {
  const where = { userId, name, deletedAt: { not: null } };
  const rename = (row: { id: string }) => ({
    where: { id: row.id },
    data: { name: `${name} [${row.id}]` },
  });
  switch (model) {
    case "person": {
      const row = await dbWithDeleted.person.findFirst({ where });
      if (row) await dbWithDeleted.person.update(rename(row));
      return;
    }
    case "personGroup": {
      const row = await dbWithDeleted.personGroup.findFirst({ where });
      if (row) await dbWithDeleted.personGroup.update(rename(row));
      return;
    }
    case "category": {
      const row = await dbWithDeleted.category.findFirst({ where });
      if (row) await dbWithDeleted.category.update(rename(row));
      return;
    }
    case "exercise": {
      const row = await dbWithDeleted.exercise.findFirst({ where });
      if (row) await dbWithDeleted.exercise.update(rename(row));
    }
  }
}

/** The same, for a gym, which is identified by its code. */
export async function releaseDeletedGymCode(userId: string, code: string) {
  const row = await dbWithDeleted.gymLocation.findFirst({
    where: { userId, code, deletedAt: { not: null } },
  });
  if (!row) return;
  await dbWithDeleted.gymLocation.update({
    where: { id: row.id },
    data: { code: `${code} [${row.id}]` },
  });
}

/**
 * People a bill or a payback names, some of whom may have been deleted on
 * another device since it was written.
 *
 * Refusing the bill over that would make the phone throw it away. Removing
 * somebody who has been on a bill archives them, so a bill arriving after the
 * removal gets them to the same place: back, archived, with their name intact.
 *
 * Returns false when an id is not one of this user's people at all.
 */
export async function ownsPeople(userId: string, ids: string[]) {
  const unique = [...new Set(ids)];
  if (unique.length === 0) return true;
  const owned = await dbWithDeleted.person.count({
    where: { userId, id: { in: unique } },
  });
  return owned === unique.length;
}

export async function restoreAsArchived(userId: string, ids: string[]) {
  if (ids.length === 0) return;
  await dbWithDeleted.person.updateMany({
    where: { userId, id: { in: ids }, deletedAt: { not: null } },
    data: { deletedAt: null, archivedAt: new Date() },
  });
}

/**
 * The still-existing people among [ids], or null when one was never this
 * user's. For memberships and connections, where a deleted person simply drops
 * out: a list that arrives a little behind is not a reason to lose the edit.
 */
export async function livingPeople(userId: string, ids: string[]) {
  const unique = [...new Set(ids)];
  if (unique.length === 0) return unique;
  const rows = await dbWithDeleted.person.findMany({
    where: { userId, id: { in: unique } },
    select: { id: true, deletedAt: true },
  });
  if (rows.length !== unique.length) return null;
  const alive = new Set(rows.filter((r) => !r.deletedAt).map((r) => r.id));
  return unique.filter((id) => alive.has(id));
}

/**
 * The category a write names. One deleted since leaves the row uncategorised,
 * which is what deleting it means for everything filed there; refusing the
 * write would lose a block of time over a label. `undefined` means it was
 * never this user's.
 */
export async function usableCategory(
  userId: string,
  categoryId: string,
): Promise<string | null | undefined> {
  const category = await dbWithDeleted.category.findFirst({
    where: { id: categoryId, userId },
    select: { deletedAt: true },
  });
  if (!category) return undefined;
  return category.deletedAt ? null : categoryId;
}

/**
 * The gym a workout names. One deleted while the workout was still on a phone
 * comes back archived: a gym with sessions behind it is never deleted, so this
 * is where removing it would have ended up had the workout arrived first.
 *
 * False when the gym was never this user's.
 */
export async function claimGymLocation(userId: string, id: string) {
  const location = await dbWithDeleted.gymLocation.findFirst({
    where: { id, userId },
    select: { deletedAt: true },
  });
  if (!location) return false;
  if (location.deletedAt) {
    await dbWithDeleted.gymLocation.update({
      where: { id },
      data: { deletedAt: null, archivedAt: new Date() },
    });
  }
  return true;
}

export async function reviveDeletedGymLocation(
  userId: string,
  code: string,
  id?: string,
) {
  const existing = await dbWithDeleted.gymLocation.findFirst({
    where: { userId, OR: [{ code }, ...(id ? [{ id }] : [])] },
  });
  if (!existing?.deletedAt) return null;
  return dbWithDeleted.gymLocation.update({
    where: { id: existing.id },
    data: { deletedAt: null, archivedAt: null },
  });
}

export async function reviveDeletedCategory(userId: string, name: string) {
  const existing = await dbWithDeleted.category.findFirst({
    where: { userId, name: { equals: name, mode: "insensitive" } },
  });
  if (!existing?.deletedAt) return null;
  return dbWithDeleted.category.update({
    where: { id: existing.id },
    data: { deletedAt: null, archived: false },
  });
}

/**
 * Brings back any of these exercises that were deleted, so the caller's own
 * "which of these already exist" pass sees them.
 *
 * Exercises are created in bulk from whatever a workout mentions, so there is
 * no single name to claim — the whole batch is reconciled at once.
 */
export async function reviveExercises(userId: string, names: string[]) {
  if (names.length === 0) return;
  await dbWithDeleted.exercise.updateMany({
    where: {
      userId,
      name: { in: names },
      deletedAt: { not: null },
      // A merged row is an alias, not an independently deleted exercise. It
      // stays retired so the old spelling can keep redirecting to its target.
      mergedIntoId: null,
    },
    data: { deletedAt: null, archivedAt: null },
  });
}
