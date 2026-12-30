import { db } from "@/lib/db";
import {
  invalidInput,
  invalidJson,
  mobileJson,
} from "@/lib/mobile-api-response";
import { deletePerson, updatePerson } from "@/lib/server/people";
import {
  moneyRoute,
  notFound,
  readJson,
  rejected,
} from "@/lib/server/money-routes";
import { updatePersonSchema } from "@/lib/validations";

type Params = { params: Promise<{ id: string }> };

// PATCH /api/v1/money/people/[id] — rename, restyle, change the default cut,
// reorder, archive or restore.
export const PATCH = moneyRoute<[Params]>(
  async (session, request, { params }) => {
    const { id } = await params;
    const existing = await db.person.findFirst({
      where: { id, userId: session.userId },
    });
    if (!existing) return notFound();

    let body: unknown;
    try {
      body = await readJson(request);
    } catch {
      return invalidJson();
    }
    const parsed = updatePersonSchema.safeParse(body);
    if (!parsed.success) return invalidInput(parsed.error.flatten());

    const result = await updatePerson(session.userId, existing, parsed.data);
    if (!result.ok) return rejected(result.error);
    return mobileJson({ person: result.person });
  },
);

// DELETE /api/v1/money/people/[id] — remove someone.
//
// Shares its rules with `/v1/people/[id]`: anyone who has been on a bill is
// archived so the history that produced everyone else's balances survives,
// and someone with nothing attached is tombstoned. One implementation, so the
// two contracts cannot come to disagree about what "remove" means.
export const DELETE = moneyRoute<[Params]>(
  async (session, _request, { params }) => {
    const { id } = await params;
    const result = await deletePerson(session.userId, id);
    return mobileJson({ deleted: result.kind === "gone" });
  },
);
