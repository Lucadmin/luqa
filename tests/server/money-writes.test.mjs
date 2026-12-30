import assert from "node:assert/strict";
import test from "node:test";

import { account, dbWithDeleted, mintId, rawSql } from "./support/app.mjs";

async function person(a, name, extra = {}) {
  const { body } = await a.call("people", "POST", {}, { id: mintId(), name, ...extra });
  return body.person.id;
}

async function bill(a, fields) {
  const id = mintId();
  const response = await a.call("money/expenses", "POST", {}, { id, ...fields });
  assert.equal(response.status, 201, JSON.stringify(response.body));
  return id;
}

/** Pretends a row was written a while ago and not touched since. */
async function backdate(table, id, column = "createdAt") {
  await rawSql(
    `UPDATE ${table} SET "createdAt" = "createdAt" - interval '1 hour'` +
      (column === "both" ? `, "updatedAt" = "updatedAt" - interval '1 hour'` : "") +
      ` WHERE id = $1`,
    [id],
  );
}

// --- PATCH leaves what it was not told about alone --------------------------

test("archiving a group from the phone keeps its members", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const id = mintId();
  await a.call("money/groups", "POST", {}, { id, name: "Flat", memberIds: [mira] });
  const { body } = await a.call("money/groups/[id]", "PATCH", { id }, { archived: true });
  assert.deepEqual(body.group.memberIds, [mira]);
});

test("changing only a bill's date keeps its split, notes and title", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const id = await bill(a, {
    description: "Dinner",
    notes: "with wine",
    amountCents: 1000,
    splitMode: "AMOUNT",
    participants: [{ personId: mira, amountCents: 700 }],
  });
  const { body } = await a.call("money/expenses/[id]", "PATCH", { id }, { date: "2026-03-04" });
  assert.equal(body.expense.date, "2026-03-04");
  assert.equal(body.expense.description, "Dinner");
  assert.equal(body.expense.notes, "with wine");
  assert.equal(body.expense.splitMode, "AMOUNT");
  assert.equal(body.expense.myShareCents, 300);
  assert.equal(body.expense.shares[0]?.amountCents, 700);
});

test("correcting a payback's amount keeps which way the money went", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const id = mintId();
  await a.call("money/settlements", "POST", {}, {
    id, personId: mira, amountCents: 500, direction: "FROM_ME", notes: "cash",
  });
  const { body } = await a.call("money/settlements/[id]", "PATCH", { id }, { amountCents: 600 });
  assert.equal(body.settlement.direction, "FROM_ME");
  assert.equal(body.settlement.notes, "cash");
});

// --- a create sent again -----------------------------------------------------

test("a bill deleted elsewhere does not jam the queue when its create is replayed", async () => {
  const a = await account();
  const id = await bill(a, { amountCents: 1000 });
  await a.call("money/expenses/[id]", "DELETE", { id });
  const replay = await a.call("money/expenses", "POST", {}, { id, amountCents: 1000 });
  assert.equal(replay.status, 200);
  const feed = await a.sync("expenses");
  assert.deepEqual(feed.deleted, [id], "and it stays deleted");
});

for (const [name, path, body, table] of [
  ["person", "people", { name: "Replay" }, "person"],
  ["group", "money/groups", { name: "Replay", memberIds: [] }, "personGroup"],
]) {
  test(`replaying the create of a deleted ${name} neither fails nor brings it back`, async () => {
    const a = await account();
    const id = mintId();
    await a.call(path, "POST", {}, { id, ...body });
    await dbWithDeleted[table].update({ where: { id }, data: { deletedAt: new Date() } });
    const replay = await a.call(path, "POST", {}, { id, ...body });
    assert.equal(replay.status, 200);
    const row = await dbWithDeleted[table].findUnique({ where: { id } });
    assert.notEqual(row.deletedAt, null);
  });
}

test("replaying the create of a deleted payback does not fail for ever", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const id = mintId();
  const body = { id, personId: mira, amountCents: 500 };
  await a.call("money/settlements", "POST", {}, body);
  await a.call("money/settlements/[id]", "DELETE", { id });
  assert.equal((await a.call("money/settlements", "POST", {}, body)).status, 200);
});

// The phone folds an edit into a create that is still queued — including one
// that already landed but whose answer was lost. The second POST then carries
// the edit, and answering with the first version throws it away.
test("an edit folded into a retried bill create is kept", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const id = await bill(a, { description: "Diner", amountCents: 1000 });
  const retry = await a.call("money/expenses", "POST", {}, {
    id, description: "Dinner", amountCents: 1200, participants: [{ personId: mira }],
  });
  assert.equal(retry.status, 200);
  assert.equal(retry.body.expense.description, "Dinner");
  assert.equal(retry.body.expense.amountCents, 1200);
  assert.equal(retry.body.expense.shares[0].amountCents, 600);
  const { rows } = await a.sync("expenses");
  assert.equal(rows.length, 1);
  assert.equal(rows[0].description, "Dinner");
});

test("an identical retry changes nothing at all", async () => {
  const a = await account();
  const id = await bill(a, { description: "Dinner", amountCents: 1000, date: "2026-05-01" });
  const { cursor } = await a.sync("expenses");
  await a.call("money/expenses", "POST", {}, {
    id, description: "Dinner", amountCents: 1000, date: "2026-05-01",
  });
  assert.equal((await a.sync("expenses", cursor)).rows.length, 0);
});

test("a stale create cannot undo an edit made since", async () => {
  const a = await account();
  const id = await bill(a, { description: "Diner", amountCents: 1000 });
  await backdate("expenses", id);
  await a.call("money/expenses/[id]", "PATCH", { id }, { description: "Dinner" });
  const retry = await a.call("money/expenses", "POST", {}, {
    id, description: "Diner", amountCents: 1000,
  });
  assert.equal(retry.body.expense.description, "Dinner");
});

test("edits folded into a retried person or group create are kept", async () => {
  const a = await account();
  const id = mintId();
  await a.call("people", "POST", {}, { id, name: "Mria" });
  const saved = await a.call("people", "POST", {}, { id, name: "Mira", nickname: "Mi" });
  assert.equal(saved.body.person.name, "Mira");
  assert.equal(saved.body.person.nickname, "Mi");

  const group = mintId();
  await a.call("money/groups", "POST", {}, { id: group, name: "Flat", memberIds: [] });
  const again = await a.call("money/groups", "POST", {}, {
    id: group, name: "Flat", memberIds: [id],
  });
  assert.deepEqual(again.body.group.memberIds, [id]);
});

// --- people who were deleted on another device --------------------------------

test("a bill naming someone deleted elsewhere is kept, and they come back archived", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  await a.call("people/[id]", "DELETE", { id: mira });
  const id = await bill(a, { amountCents: 1000, participants: [{ personId: mira }] });
  assert.ok(id);
  const { rows } = await a.sync("people");
  assert.equal(rows.find((p) => p.id === mira)?.archived, true);
});

test("a payback from someone deleted elsewhere is kept too", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  await a.call("people/[id]", "DELETE", { id: mira });
  const { status } = await a.call("money/settlements", "POST", {}, {
    id: mintId(), personId: mira, amountCents: 100,
  });
  assert.equal(status, 201);
});

test("somebody else's person is still refused on a bill", async () => {
  const a = await account();
  const b = await account();
  const theirs = await person(b, "Theirs");
  const { status } = await a.call("money/expenses", "POST", {}, {
    id: mintId(), amountCents: 1000, participants: [{ personId: theirs }],
  });
  assert.equal(status, 400);
});

test("a bill in a group deleted elsewhere loses the label, not the bill", async () => {
  const a = await account();
  const group = mintId();
  await a.call("money/groups", "POST", {}, { id: group, name: "Trip" });
  await a.call("money/groups/[id]", "DELETE", { id: group });
  const id = await bill(a, { amountCents: 1000, groupId: group });
  const { rows } = await a.sync("expenses");
  assert.equal(rows.find((e) => e.id === id).groupId, null);
});

test("deleting someone tells other devices their groups changed", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const jo = await person(a, "Jo");
  const group = mintId();
  await a.call("money/groups", "POST", {}, { id: group, name: "Flat", memberIds: [mira, jo] });
  const { cursor } = await a.sync("groups");
  await a.call("people/[id]", "DELETE", { id: mira });
  const delta = await a.sync("groups", cursor);
  assert.deepEqual(delta.rows[0]?.memberIds, [jo]);
});

test("a group edit still naming someone deleted elsewhere is not refused", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const jo = await person(a, "Jo");
  const group = mintId();
  await a.call("money/groups", "POST", {}, { id: group, name: "Flat", memberIds: [mira, jo] });
  await a.call("people/[id]", "DELETE", { id: mira });
  const { status, body } = await a.call("money/groups/[id]", "PATCH", { id: group }, {
    name: "Home", memberIds: [mira, jo],
  });
  assert.equal(status, 200);
  assert.deepEqual(body.group.memberIds, [jo]);
});

test("a connection to someone deleted does not block editing the other person", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const jo = await person(a, "Jo");
  const connections = [{ personId: mira, closeness: 2 }];
  await a.call("people/[id]", "PATCH", { id: jo }, { connections });
  const { cursor } = await a.sync("people");
  await a.call("people/[id]", "DELETE", { id: mira });
  const delta = await a.sync("people", cursor);
  assert.deepEqual(delta.rows.find((p) => p.id === jo)?.connections, []);

  const { status, body } = await a.call("people/[id]", "PATCH", { id: jo }, {
    nickname: "J", connections,
  });
  assert.equal(status, 200);
  assert.equal(body.person.nickname, "J");
  assert.deepEqual(body.person.connections, []);
});

// --- names held by deleted rows ------------------------------------------------

test("renaming onto a name only a deleted row holds works", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const jo = await person(a, "Jo");
  await a.call("people/[id]", "DELETE", { id: mira });
  const renamed = await a.call("people/[id]", "PATCH", { id: jo }, { name: "Mira" });
  assert.equal(renamed.body.person.name, "Mira");

  const [one, two] = [mintId(), mintId()];
  await a.call("money/groups", "POST", {}, { id: one, name: "Flat" });
  await a.call("money/groups", "POST", {}, { id: two, name: "Trip" });
  await a.call("money/groups/[id]", "DELETE", { id: one });
  const group = await a.call("money/groups/[id]", "PATCH", { id: two }, { name: "Flat" });
  assert.equal(group.body.group.name, "Flat");
});

test("re-creating a deleted group uses the members just picked", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const jo = await person(a, "Jo");
  const old = mintId();
  await a.call("money/groups", "POST", {}, { id: old, name: "Flat", memberIds: [mira] });
  await a.call("money/groups/[id]", "DELETE", { id: old });
  const { body } = await a.call("money/groups", "POST", {}, {
    id: mintId(), name: "Flat", memberIds: [jo],
  });
  assert.deepEqual(body.group.memberIds, [jo]);
});

test("re-adding a deleted person keeps what was just typed about them", async () => {
  const a = await account();
  const mira = await person(a, "Mira", { nickname: "Old" });
  await a.call("people/[id]", "DELETE", { id: mira });
  const { body } = await a.call("people", "POST", {}, {
    id: mintId(), name: "Mira", nickname: "Mi", emoji: null, birthdayMonth: 3, birthdayDay: 14,
  });
  assert.equal(body.person.id, mira);
  assert.equal(body.person.nickname, "Mi");
  assert.equal(body.person.birthdayMonth, 3);
});

test("the browser gets a proper group and gym back when it revives one", async () => {
  const a = await account();
  const { body } = await a.web("money/groups", "POST", {}, { name: "Flat", memberIds: [] });
  await a.web("money/groups/[id]", "DELETE", { id: body.group.id });
  const again = await a.web("money/groups", "POST", {}, { name: "Flat", memberIds: [] });
  assert.deepEqual(again.body.group.memberIds, []);
  assert.equal("userId" in again.body.group, false);

  const gym = await a.web("gym/locations", "POST", {}, { code: "STR", name: "Strong" });
  await a.web("gym/locations/[id]", "DELETE", { id: gym.body.location.id });
  const back = await a.web("gym/locations", "POST", {}, { code: "STR", name: "Strong" });
  assert.equal(back.body.location.archived, false);
});

// --- places --------------------------------------------------------------------

test("a replayed place does not take the primary mark off a newer one", async () => {
  const a = await account();
  const mira = await person(a, "Mira");
  const berlin = { id: mintId(), label: "Home", city: "Berlin", isPrimary: true };
  await a.call("people/[id]/places", "POST", { id: mira }, berlin);
  await a.call("people/[id]/places", "POST", { id: mira }, {
    id: mintId(), label: "Work", city: "Potsdam", isPrimary: true,
  });
  const { body } = await a.call("people/[id]/places", "POST", { id: mira }, berlin);
  assert.deepEqual(
    body.person.places.filter((p) => p.isPrimary).map((p) => p.city),
    ["Potsdam"],
  );
});

// --- cents ---------------------------------------------------------------------

test("shares always add up to the bill, whatever the odd cent", async () => {
  const { computeSplit } = await import("../../src/lib/split.ts");
  for (const mode of ["EQUAL", "PERCENT"]) {
    for (const amountCents of [1, 2, 100, 1001, 99999999, 7]) {
      for (let people = 1; people <= 7; people++) {
        for (const includeMe of [true, false]) {
          const result = computeSplit({
            amountCents,
            mode,
            includeMe,
            participants: Array.from({ length: people }, (_, i) => ({
              personId: String(i),
              percentBp: Math.floor(10000 / people),
            })),
          });
          const sum = result.shares.reduce((n, s) => n + s.amountCents, result.myShareCents);
          assert.equal(sum, amountCents);
          if (mode === "EQUAL" && !includeMe) assert.equal(result.myShareCents, 0);
        }
      }
    }
  }
});
