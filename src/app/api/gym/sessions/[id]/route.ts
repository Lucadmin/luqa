import { NextResponse } from "next/server";
import { getUserId } from "@/lib/api-auth";
import { db } from "@/lib/db";
import { toGymSessionDTO } from "@/lib/serializers";
import { dateFromKey } from "@/lib/server/money";
import { claimGymLocation } from "@/lib/server/tombstones";
import {
  namesToResolve,
  canonicalExerciseIds,
  resolveExerciseIds,
  sessionInclude,
  writeSessionExercises,
} from "@/lib/server/gym";
import { updateGymSessionSchema } from "@/lib/validations";

async function ownedSession(userId: string, id: string) {
  return db.gymSession.findFirst({ where: { id, userId }, select: { id: true } });
}

// GET /api/gym/sessions/:id
export async function GET(
  _request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const { id } = await params;
  const session = await db.gymSession.findFirst({
    where: { id, userId },
    include: sessionInclude,
  });
  if (!session) return NextResponse.json({ error: "Not found" }, { status: 404 });

  return NextResponse.json({ session: toGymSessionDTO(session) });
}

// PATCH /api/gym/sessions/:id — sending `exercises` replaces the whole list,
// which is how the editor saves: the form owns the session's contents.
export async function PATCH(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const { id } = await params;
  if (!(await ownedSession(userId, id))) {
    return NextResponse.json({ error: "Not found" }, { status: 404 });
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "Invalid JSON" }, { status: 400 });
  }

  const parsed = updateGymSessionSchema.safeParse(body);
  if (!parsed.success) {
    return NextResponse.json(
      { error: "Invalid input", issues: parsed.error.flatten() },
      { status: 400 },
    );
  }
  const d = parsed.data;

  if (d.locationId && !(await claimGymLocation(userId, d.locationId))) {
    return NextResponse.json({ error: "Unknown gym" }, { status: 400 });
  }

  const exercises = d.exercises;
  let idByKey = new Map<string, string>();
  let canonicalIds = new Map<string, string>();

  if (exercises) {
    const referenced = exercises.flatMap((e) => (e.exerciseId ? [e.exerciseId] : []));
    canonicalIds = await canonicalExerciseIds(userId, referenced);
    if (referenced.some((eid) => !canonicalIds.has(eid))) {
      return NextResponse.json({ error: "Unknown exercise" }, { status: 400 });
    }
    idByKey = await resolveExerciseIds(userId, namesToResolve(exercises));
  }

  const session = await db.$transaction(async (tx) => {
    await tx.gymSession.update({
      where: { id },
      data: {
        // Sets live in child rows, and the delta feed goes by this column.
        ...(exercises ? { updatedAt: new Date() } : {}),
        ...(d.date !== undefined ? { date: dateFromKey(d.date) } : {}),
        ...(d.locationId !== undefined ? { locationId: d.locationId ?? null } : {}),
        ...(d.notes !== undefined ? { notes: d.notes } : {}),
        ...(d.endedAt !== undefined
          ? { endedAt: d.endedAt ? new Date(d.endedAt) : null }
          : {}),
      },
    });

    if (exercises) {
      await writeSessionExercises(tx, id, exercises, idByKey, canonicalIds);
    }

    return tx.gymSession.findUniqueOrThrow({
      where: { id },
      include: sessionInclude,
    });
  });

  return NextResponse.json({ session: toGymSessionDTO(session) });
}

// DELETE /api/gym/sessions/:id
export async function DELETE(
  _request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const { id } = await params;
  if (!(await ownedSession(userId, id))) {
    return NextResponse.json({ error: "Not found" }, { status: 404 });
  }

  await db.gymSession.update({
    where: { id },
    data: { deletedAt: new Date() },
  });

  return NextResponse.json({ deleted: true });
}
