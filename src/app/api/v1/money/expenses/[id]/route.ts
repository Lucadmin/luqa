import { db } from "@/lib/db";
import {
  invalidInput,
  invalidJson,
  mobileJson,
} from "@/lib/mobile-api-response";
import {
  moneyRoute,
  notFound,
  readJson,
  rejected,
} from "@/lib/server/money-routes";
import { updateExpense } from "@/lib/server/money-writes";
import { updateExpenseSchema } from "@/lib/validations";

type Params = { params: Promise<{ id: string }> };

// PATCH /api/v1/money/expenses/[id] — edit a bill. Anything that can move the
// numbers re-runs the split, so shares never drift out of step with the total.
export const PATCH = moneyRoute<[Params]>(
  async (session, request, { params }) => {
    const { id } = await params;
    const existing = await db.expense.findFirst({
      where: { id, userId: session.userId },
      include: { shares: true },
    });
    if (!existing) return notFound();

    let body: unknown;
    try {
      body = await readJson(request);
    } catch {
      return invalidJson();
    }
    const parsed = updateExpenseSchema.safeParse(body);
    if (!parsed.success) return invalidInput(parsed.error.flatten());

    const result = await updateExpense(session.userId, existing, parsed.data);
    if (!result.ok) return rejected(result.error);
    return mobileJson({ expense: result.expense });
  },
);

// DELETE /api/v1/money/expenses/[id] — drop a bill and every share on it.
//
// Answering 204 for a bill that is already gone keeps a delete replayed from
// a phone's queue from failing permanently on its second attempt.
export const DELETE = moneyRoute<[Params]>(async (session, _request, { params }) => {
  const { id } = await params;
  await db.expense.updateMany({
    where: { id, userId: session.userId, deletedAt: null },
    data: { deletedAt: new Date() },
  });
  return new Response(null, { status: 204 });
});
