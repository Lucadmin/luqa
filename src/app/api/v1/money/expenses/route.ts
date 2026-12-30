import {
  invalidInput,
  invalidJson,
  mobileJson,
} from "@/lib/mobile-api-response";
import { createMobileExpenseSchema } from "@/lib/mobile-api-validation";
import { expenseLimitFrom, listExpenses } from "@/lib/server/money";
import { moneyRoute, readJson, rejected } from "@/lib/server/money-routes";
import { createExpense } from "@/lib/server/money-writes";

// GET /api/v1/money/expenses — the bill feed, newest first, optionally
// narrowed to one person or one group.
export const GET = moneyRoute(async (session, request) => {
  const url = new URL(request.url);
  const page = await listExpenses(session.userId, {
    personId: url.searchParams.get("personId"),
    groupId: url.searchParams.get("groupId"),
    cursor: url.searchParams.get("cursor"),
    limit: expenseLimitFrom(url.searchParams.get("limit")),
  });
  if (!page) return rejected("Invalid cursor", "invalid_cursor");
  return mobileJson(page);
});

// POST /api/v1/money/expenses — log a bill and who carries what.
export const POST = moneyRoute(async (session, request) => {
  let body: unknown;
  try {
    body = await readJson(request);
  } catch {
    return invalidJson();
  }
  const parsed = createMobileExpenseSchema.safeParse(body);
  if (!parsed.success) return invalidInput(parsed.error.flatten());

  const result = await createExpense(session.userId, parsed.data);
  if (!result.ok) return rejected(result.error);
  return mobileJson(
    { expense: result.expense },
    { status: result.created ? 201 : 200 },
  );
});
