/**
 * What to do with a create that arrives twice.
 *
 * A phone sends a create again when it never saw the answer, and by then the
 * user may have edited the row. The phone folds that edit into the create it
 * is still holding, so the second request is not always a copy of the first:
 * it can carry the newer version. Answering with the stored row loses the
 * edit; always writing the payload would let a stale retry undo an edit made
 * on another device since.
 *
 * What tells the two apart is whether anything has happened to the row since
 * it was created. If nothing has, the payload is the newest word on it.
 */

/** Prisma stamps `createdAt` and `updatedAt` from one clock reading, but a
 *  create followed by its children in one transaction may differ slightly. */
const SAME_WRITE_MS = 1000;

export function isUntouched(row: {
  createdAt: Date;
  updatedAt: Date;
  deletedAt?: Date | null;
}): boolean {
  if (row.deletedAt) return false;
  return row.updatedAt.getTime() - row.createdAt.getTime() <= SAME_WRITE_MS;
}

/** A unique key was violated: for a client-minted id, the losing half of two
 *  retries that raced each other. */
export function isUniqueViolation(error: unknown): boolean {
  return (
    typeof error === "object" &&
    error !== null &&
    "code" in error &&
    (error as { code?: unknown }).code === "P2002"
  );
}

/** Runs a create once more when it lost a race against its own retry: the row
 *  is there now, so the second pass takes the replay path. */
export async function retryOnRace<T>(create: () => Promise<T>): Promise<T> {
  try {
    return await create();
  } catch (error) {
    if (!isUniqueViolation(error)) throw error;
    return create();
  }
}

/** True when [patch] would change nothing about [current]. Keeps an exact
 *  retry from moving `updatedAt` and echoing through every device's sync. */
export function sameFields(
  current: Record<string, unknown>,
  patch: Record<string, unknown>,
): boolean {
  return Object.entries(patch).every(
    ([key, value]) =>
      value === undefined || comparable(current[key]) === comparable(value),
  );
}

function comparable(value: unknown): string {
  return JSON.stringify(value ?? null);
}
