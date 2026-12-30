import { db } from "@/lib/db";
import {
  invalidInput,
  invalidJson,
  mobileJson,
} from "@/lib/mobile-api-response";
import { createMobileSettlementSchema } from "@/lib/mobile-api-validation";
import { toSettlementDTO } from "@/lib/serializers";
import { moneyRoute, readJson, rejected } from "@/lib/server/money-routes";
import { createSettlement } from "@/lib/server/money-writes";

// GET /api/v1/money/settlements?personId= — paybacks, newest first.
export const GET = moneyRoute(async (session, request) => {
  const personId = new URL(request.url).searchParams.get("personId");
  const settlements = await db.settlement.findMany({
    where: { userId: session.userId, ...(personId ? { personId } : {}) },
    orderBy: [{ date: "desc" }, { createdAt: "desc" }],
    take: 100,
  });
  return mobileJson({ settlements: settlements.map(toSettlementDTO) });
});

// POST /api/v1/money/settlements — record a payback. It moves the balance
// without touching any of the expenses behind it, so history stays readable.
export const POST = moneyRoute(async (session, request) => {
  let body: unknown;
  try {
    body = await readJson(request);
  } catch {
    return invalidJson();
  }
  const parsed = createMobileSettlementSchema.safeParse(body);
  if (!parsed.success) return invalidInput(parsed.error.flatten());

  const result = await createSettlement(session.userId, parsed.data);
  if (!result.ok) return rejected(result.error);
  return mobileJson(
    { settlement: result.settlement },
    { status: result.created ? 201 : 200 },
  );
});
