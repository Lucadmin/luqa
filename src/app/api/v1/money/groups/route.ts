import { db } from "@/lib/db";
import {
  invalidInput,
  invalidJson,
  mobileJson,
} from "@/lib/mobile-api-response";
import { createMobileGroupSchema } from "@/lib/mobile-api-validation";
import { toGroupDTO } from "@/lib/serializers";
import { moneyRoute, readJson, rejected } from "@/lib/server/money-routes";
import { createGroup } from "@/lib/server/money-writes";

// GET /api/v1/money/groups — the user's groups with their member ids.
export const GET = moneyRoute(async (session) => {
  const groups = await db.personGroup.findMany({
    where: { userId: session.userId },
    orderBy: [{ order: "asc" }, { createdAt: "asc" }],
    include: { members: true },
  });
  return mobileJson({ groups: groups.map(toGroupDTO) });
});

// POST /api/v1/money/groups — create a group from a set of people.
export const POST = moneyRoute(async (session, request) => {
  let body: unknown;
  try {
    body = await readJson(request);
  } catch {
    return invalidJson();
  }
  const parsed = createMobileGroupSchema.safeParse(body);
  if (!parsed.success) return invalidInput(parsed.error.flatten());

  const result = await createGroup(session.userId, parsed.data);
  if (!result.ok) return rejected(result.error);
  return mobileJson(
    { group: result.group },
    { status: result.outcome === "created" ? 201 : 200 },
  );
});
