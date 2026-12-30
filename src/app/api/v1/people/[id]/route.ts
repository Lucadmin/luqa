import { db } from "@/lib/db";
import { invalidInput, invalidJson, mobileJson } from "@/lib/mobile-api-response";
import { toPersonDTO } from "@/lib/serializers";
import {
  moneyRoute,
  notFound,
  readJson,
  rejected,
} from "@/lib/server/money-routes";
import { deletePerson, findPerson, updatePerson } from "@/lib/server/people";
import { updatePersonSchema } from "@/lib/validations";

type Params = { params: Promise<{ id: string }> };

// GET /api/v1/people/[id] — one person, whole profile.
export const GET = moneyRoute<[Params]>(async (session, _request, { params }) => {
  const { id } = await params;
  const person = await findPerson(session.userId, id);
  if (!person) return notFound();
  return mobileJson({ person: toPersonDTO(person) });
});

// PATCH /api/v1/people/[id] — identity and profile in one write.
//
// The same endpoint Money's split-defaults editor uses, because a rename is a
// rename whichever screen it was typed on.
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

// DELETE /api/v1/people/[id] — remove someone.
//
// The rules live in the people service, shared with the money contract, so the
// two can never disagree about what "remove" means.
export const DELETE = moneyRoute<[Params]>(
  async (session, _request, { params }) => {
    const { id } = await params;
    const result = await deletePerson(session.userId, id);
    return result.kind === "gone"
      ? mobileJson({ deleted: true })
      : mobileJson({ deleted: false, person: result.person });
  },
);
