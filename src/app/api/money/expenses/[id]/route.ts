import { NextResponse } from "next/server";
import { getUserId } from "@/lib/api-auth";
import { db } from "@/lib/db";
import { updateExpense } from "@/lib/server/money-writes";
import { updateExpenseSchema } from "@/lib/validations";

// PATCH /api/money/expenses/[id] — edit a bill. Anything that can move the
// numbers re-runs the split, so shares never drift out of step with the total.
export async function PATCH(
  request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const { id } = await params;
  const existing = await db.expense.findFirst({
    where: { id, userId },
    include: { shares: true },
  });
  if (!existing) return NextResponse.json({ error: "Not found" }, { status: 404 });

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "Invalid JSON" }, { status: 400 });
  }

  const parsed = updateExpenseSchema.safeParse(body);
  if (!parsed.success) {
    return NextResponse.json(
      { error: "Invalid input", issues: parsed.error.flatten() },
      { status: 400 },
    );
  }

  const result = await updateExpense(userId, existing, parsed.data);
  if (!result.ok) {
    return NextResponse.json(
      { error: result.error },
      { status: result.conflict ? 409 : 400 },
    );
  }

  return NextResponse.json({ expense: result.expense });
}

// DELETE /api/money/expenses/[id] — drop a bill and every share on it.
export async function DELETE(
  _request: Request,
  { params }: { params: Promise<{ id: string }> },
) {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const { id } = await params;
  const expense = await db.expense.findFirst({ where: { id, userId } });
  if (!expense) return NextResponse.json({ error: "Not found" }, { status: 404 });

  await db.expense.update({ where: { id }, data: { deletedAt: new Date() } });
  return new NextResponse(null, { status: 204 });
}
