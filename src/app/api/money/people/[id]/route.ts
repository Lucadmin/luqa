import { NextResponse } from "next/server";
import { getUserId } from "@/lib/api-auth";
import { db } from "@/lib/db";
import { deletePerson, updatePerson } from "@/lib/server/people";
import { updatePersonSchema } from "@/lib/validations";

// PATCH /api/money/people/[id] — rename, restyle, change the default cut,
// reorder, archive or restore.
export async function PATCH(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const { id } = await params;
  const existing = await db.person.findFirst({ where: { id, userId } });
  if (!existing) return NextResponse.json({ error: "Not found" }, { status: 404 });

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "Invalid JSON" }, { status: 400 });
  }

  const parsed = updatePersonSchema.safeParse(body);
  if (!parsed.success) {
    return NextResponse.json(
      { error: "Invalid input", issues: parsed.error.flatten() },
      { status: 400 },
    );
  }

  const result = await updatePerson(userId, existing, parsed.data);
  if (!result.ok) {
    return NextResponse.json(
      { error: result.error },
      { status: result.conflict ? 409 : 400 },
    );
  }
  return NextResponse.json({ person: result.person });
}

// DELETE /api/money/people/[id] — remove someone.
//
// The rules live in the people service, shared with the mobile contract:
// anyone who has been on a bill is archived rather than deleted.
export async function DELETE(
  _request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const { id } = await params;
  const person = await db.person.findFirst({ where: { id, userId } });
  if (!person) return NextResponse.json({ error: "Not found" }, { status: 404 });

  const result = await deletePerson(userId, id);
  return NextResponse.json({ deleted: result.kind === "gone" });
}
