import { NextResponse } from "next/server";
import { getUserId } from "@/lib/api-auth";
import { db } from "@/lib/db";
import { toGroupDTO } from "@/lib/serializers";
import { createGroup } from "@/lib/server/money-writes";
import { createGroupSchema } from "@/lib/validations";

// GET /api/money/groups — the user's groups with their member ids.
export async function GET() {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const groups = await db.personGroup.findMany({
    where: { userId },
    orderBy: [{ order: "asc" }, { createdAt: "asc" }],
    include: { members: true },
  });

  return NextResponse.json({ groups: groups.map(toGroupDTO) });
}

// POST /api/money/groups — create a group from a set of people.
export async function POST(request: Request) {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "Invalid JSON" }, { status: 400 });
  }

  const parsed = createGroupSchema.safeParse(body);
  if (!parsed.success) {
    return NextResponse.json(
      { error: "Invalid input", issues: parsed.error.flatten() },
      { status: 400 },
    );
  }

  const result = await createGroup(userId, parsed.data);
  if (!result.ok) {
    return NextResponse.json(
      { error: result.error },
      { status: result.conflict ? 409 : 400 },
    );
  }
  // A phone adopts a group that was already there; the browser refuses it.
  if (result.outcome === "found") {
    return NextResponse.json(
      { error: `You already have a group called ${parsed.data.name}` },
      { status: 409 },
    );
  }

  return NextResponse.json({ group: result.group }, { status: 201 });
}
