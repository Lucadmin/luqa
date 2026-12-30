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
import { updateGroup } from "@/lib/server/money-writes";
import { updateGroupSchema } from "@/lib/validations";

type Params = { params: Promise<{ id: string }> };

// PATCH /api/v1/money/groups/[id] — rename, restyle, change membership, archive.
export const PATCH = moneyRoute<[Params]>(
  async (session, request, { params }) => {
    const { id } = await params;
    const existing = await db.personGroup.findFirst({
      where: { id, userId: session.userId },
      include: { members: true },
    });
    if (!existing) return notFound();

    let body: unknown;
    try {
      body = await readJson(request);
    } catch {
      return invalidJson();
    }
    const parsed = updateGroupSchema.safeParse(body);
    if (!parsed.success) return invalidInput(parsed.error.flatten());

    const result = await updateGroup(session.userId, existing, parsed.data);
    if (!result.ok) return rejected(result.error);
    return mobileJson({ group: result.group });
  },
);

// DELETE /api/v1/money/groups/[id] — remove a group. Past expenses keep their
// people and amounts; they simply lose the group label.
export const DELETE = moneyRoute<[Params]>(
  async (session, _request, { params }) => {
    const { id } = await params;
    await db.personGroup.updateMany({
      where: { id, userId: session.userId, deletedAt: null },
      data: { deletedAt: new Date() },
    });
    return new Response(null, { status: 204 });
  },
);
