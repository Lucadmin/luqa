import { NextResponse } from "next/server";
import { getUserId } from "@/lib/api-auth";
import { expenseLimitFrom, listExpenses } from "@/lib/server/money";
import { createExpense } from "@/lib/server/money-writes";
import { createExpenseSchema } from "@/lib/validations";

// GET /api/money/expenses — newest first, optionally narrowed to one person or
// one group. The opaque cursor keeps ordering stable even when several bills
// share a date.
export async function GET(request: Request) {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const url = new URL(request.url);
  const page = await listExpenses(userId, {
    personId: url.searchParams.get("personId"),
    groupId: url.searchParams.get("groupId"),
    cursor: url.searchParams.get("cursor"),
    limit: expenseLimitFrom(url.searchParams.get("limit")),
  });
  if (!page) return NextResponse.json({ error: "Invalid cursor" }, { status: 400 });

  return NextResponse.json(page);
}

// POST /api/money/expenses — log a bill and who carries what.
export async function POST(request: Request) {
  const userId = await getUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "Invalid JSON" }, { status: 400 });
  }

  const parsed = createExpenseSchema.safeParse(body);
  if (!parsed.success) {
    return NextResponse.json(
      { error: "Invalid input", issues: parsed.error.flatten() },
      { status: 400 },
    );
  }

  const result = await createExpense(userId, parsed.data);
  if (!result.ok) {
    return NextResponse.json(
      { error: result.error },
      { status: result.conflict ? 409 : 400 },
    );
  }

  return NextResponse.json({ expense: result.expense }, { status: 201 });
}
