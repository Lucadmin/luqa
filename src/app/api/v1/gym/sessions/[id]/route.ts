import { db } from "@/lib/db";
import {
  invalidInput,
  invalidJson,
  mobileAuthError,
  mobileJson,
  readJson,
} from "@/lib/mobile-api-response";
import { toGymSessionDTO } from "@/lib/serializers";
import {
  namesToResolve,
  canonicalExerciseIds,
  resolveExerciseIds,
  sessionInclude,
  writeSessionExercises,
} from "@/lib/server/gym";
import { authenticateMobileRequest } from "@/lib/server/mobile-auth";
import { dateFromKey } from "@/lib/server/money";
import { claimGymLocation } from "@/lib/server/tombstones";
import { updateGymSessionSchema } from "@/lib/validations";

export async function GET(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  try {
    const mobileSession = await authenticateMobileRequest(request);
    const { id } = await params;
    const session = await db.gymSession.findFirst({
      where: { id, userId: mobileSession.userId },
      include: sessionInclude,
    });
    if (!session) {
      return mobileJson(
        { error: { code: "not_found", message: "Workout not found" } },
        { status: 404 },
      );
    }
    return mobileJson({ session: toGymSessionDTO(session) });
  } catch (error) {
    const response = mobileAuthError(error);
    if (response) return response;
    throw error;
  }
}

export async function PATCH(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  let mobileSession;
  try {
    mobileSession = await authenticateMobileRequest(request);
  } catch (error) {
    const response = mobileAuthError(error);
    if (response) return response;
    throw error;
  }
  const { id } = await params;
  const existing = await db.gymSession.findFirst({
    where: { id, userId: mobileSession.userId },
    select: { id: true },
  });
  if (!existing) {
    return mobileJson(
      { error: { code: "not_found", message: "Workout not found" } },
      { status: 404 },
    );
  }

  let body: unknown;
  try {
    body = await readJson(request);
  } catch {
    return invalidJson();
  }
  const parsed = updateGymSessionSchema.safeParse(body);
  if (!parsed.success) return invalidInput(parsed.error.flatten());
  const input = parsed.data;

  if (input.locationId) {
    if (!(await claimGymLocation(mobileSession.userId, input.locationId))) {
      return mobileJson(
        { error: { code: "unknown_gym", message: "Unknown gym" } },
        { status: 400 },
      );
    }
  }

  let idByKey = new Map<string, string>();
  let canonicalIds = new Map<string, string>();
  if (input.exercises) {
    const referenced = input.exercises.flatMap((exercise) =>
      exercise.exerciseId ? [exercise.exerciseId] : [],
    );
    canonicalIds = await canonicalExerciseIds(
      mobileSession.userId,
      referenced,
    );
    if (referenced.some((exerciseId) => !canonicalIds.has(exerciseId))) {
      return mobileJson(
        { error: { code: "unknown_exercise", message: "Unknown exercise" } },
        { status: 400 },
      );
    }
    idByKey = await resolveExerciseIds(
      mobileSession.userId,
      namesToResolve(input.exercises),
    );
  }

  const session = await db.$transaction(async (tx) => {
    await tx.gymSession.update({
      where: { id },
      data: {
        // Sets live in child rows, and the delta feed goes by this column.
        ...(input.exercises ? { updatedAt: new Date() } : {}),
        ...(input.date !== undefined
          ? { date: dateFromKey(input.date) }
          : {}),
        ...(input.locationId !== undefined
          ? { locationId: input.locationId ?? null }
          : {}),
        ...(input.notes !== undefined ? { notes: input.notes } : {}),
        ...(input.endedAt !== undefined
          ? { endedAt: input.endedAt ? new Date(input.endedAt) : null }
          : {}),
      },
    });
    if (input.exercises) {
      await writeSessionExercises(
        tx,
        id,
        input.exercises,
        idByKey,
        canonicalIds,
      );
    }
    return tx.gymSession.findUniqueOrThrow({
      where: { id },
      include: sessionInclude,
    });
  });
  return mobileJson({ session: toGymSessionDTO(session) });
}

// Soft-deletes a workout, including one that was only just started and has
// nothing in it yet. The exercise library is untouched: a lift stays in the
// vocabulary even when the day it was logged on is thrown away.
export async function DELETE(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  let mobileSession;
  try {
    mobileSession = await authenticateMobileRequest(request);
  } catch (error) {
    const response = mobileAuthError(error);
    if (response) return response;
    throw error;
  }

  const { id } = await params;
  const existing = await db.gymSession.findFirst({
    where: { id, userId: mobileSession.userId },
    select: { id: true },
  });
  if (!existing) {
    return mobileJson(
      { error: { code: "not_found", message: "Workout not found" } },
      { status: 404 },
    );
  }

  await db.gymSession.update({
    where: { id },
    data: { deletedAt: new Date() },
  });
  return new Response(null, { status: 204 });
}
