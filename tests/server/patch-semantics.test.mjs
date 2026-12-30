import assert from "node:assert/strict";
import test from "node:test";

import { account, mintId } from "./support/app.mjs";

// A PATCH says only what changed. Everything it leaves out has to come back
// exactly as it was; a default filled in by a schema once emptied real workouts.

/** The row after a PATCH is the row before it, apart from [change]. */
function onlyChanged(after, before, change) {
  const strip = (row) => ({ ...row, updatedAt: null });
  assert.deepEqual(strip(after), strip({ ...before, ...change }));
}

async function ok(response) {
  const { status, body } = await response;
  assert.ok(status < 300, `${status} ${JSON.stringify(body)}`);
  return body;
}

async function filledPerson(a) {
  const other = mintId();
  await ok(a.call("people", "POST", {}, { id: other, name: "Jo" }));
  const id = mintId();
  await ok(a.call("people", "POST", {}, {
    id, name: "Mira", color: "#112233", emoji: "🦊", defaultPercent: 40,
    nickname: "Mi", birthdayYear: 1990, birthdayMonth: 3, birthdayDay: 14,
    cadenceDays: 30, closeness: 2, lastSeenAt: "2026-05-01T10:00:00.000Z",
  }));
  await ok(a.call("people/[id]", "PATCH", { id }, {
    connections: [{ personId: other, closeness: 3 }],
  }));
  const noteId = mintId();
  await ok(a.call("people/[id]/notes", "POST", { id }, {
    id: noteId, body: "Likes tea", pinned: true, happenedOn: "2026-04-01",
  }));
  await ok(a.call("people/[id]/places", "POST", { id }, {
    id: mintId(), label: "Home", city: "Berlin",
  }));
  const giftId = mintId();
  const { person } = await ok(a.call("people/[id]/gifts", "POST", { id }, {
    id: giftId, idea: "Kettle", url: "https://example.test/kettle",
  }));
  return { id, noteId, giftId, person };
}

test("no update schema invents a value for a field left out", async () => {
  const schemas = await import("../../src/lib/validations.ts");
  const updates = Object.entries(schemas).filter(([name]) => /^update\w+Schema$/.test(name));
  assert.ok(updates.length >= 12, "the schemas are found by name");
  for (const [name, schema] of updates) {
    const parsed = schema.parse({});
    const invented = Object.entries(parsed).filter(([, value]) => value !== undefined);
    assert.deepEqual(invented, [], name);
  }
});

test("editing one field of a person leaves the profile and everything under it", async () => {
  const a = await account();
  const { id, person } = await filledPerson(a);
  for (const path of ["people/[id]", "money/people/[id]"]) {
    const { person: after } = await ok(a.call(path, "PATCH", { id }, {}));
    onlyChanged(after, person, {});
  }
  const { person: renamed } = await ok(a.call("people/[id]", "PATCH", { id }, { nickname: "M" }));
  onlyChanged(renamed, person, { nickname: "M" });
  const web = await ok(a.web("money/people/[id]", "PATCH", { id }, { color: "#000000" }));
  onlyChanged(web.person, renamed, { color: "#000000" });
});

test("pinning a note or giving a gift leaves their other fields", async () => {
  const a = await account();
  const { id, noteId, giftId, person } = await filledPerson(a);
  const { person: unpinned } = await ok(
    a.call("people/[id]/notes/[noteId]", "PATCH", { id, noteId }, { pinned: false }),
  );
  onlyChanged(unpinned.notes[0], person.notes[0], { pinned: false });
  const givenAt = "2026-06-01T00:00:00.000Z";
  const { person: given } = await ok(
    a.call("people/[id]/gifts/[giftId]", "PATCH", { id, giftId }, { givenAt }),
  );
  onlyChanged(given.gifts[0], person.gifts[0], { givenAt });
});

test("renaming a group leaves members, colour and emoji", async () => {
  const a = await account();
  const mira = mintId();
  await ok(a.call("people", "POST", {}, { id: mira, name: "Mira" }));
  const id = mintId();
  const { group } = await ok(a.call("money/groups", "POST", {}, {
    id, name: "Flat", color: "#112233", emoji: "🏠", memberIds: [mira],
  }));
  const { group: after } = await ok(a.call("money/groups/[id]", "PATCH", { id }, { name: "Home" }));
  onlyChanged(after, group, { name: "Home" });
});

test("renaming a habit leaves its goal, schedule and category", async () => {
  const a = await account();
  const { category } = await ok(a.call("categories", "POST", {}, { name: "Sport" }));
  const id = mintId();
  const { habit } = await ok(a.call("habits", "POST", {}, {
    id, name: "Run", icon: "run", color: "#112233", goalType: "TIME",
    goalPeriod: "WEEK", targetSeconds: 3600, categoryId: category.id,
    scheduleType: "WEEKDAYS", weekdays: [1, 3], weekInterval: 2,
    excludedDates: ["2026-05-01"],
  }));
  const { habit: after } = await ok(a.call("habits/[id]", "PATCH", { id }, { name: "Jog" }));
  onlyChanged(after, habit, { name: "Jog" });
  const web = await ok(a.web("habits/[id]", "PATCH", { id }, { order: 4 }));
  onlyChanged(web.habit, after, { order: 4 });
});

test("archiving a category leaves its name and colour", async () => {
  const a = await account();
  const { category } = await ok(a.call("categories", "POST", {}, {
    name: "Work", color: "#112233",
  }));
  const id = category.id;
  const { category: after } = await ok(a.web("categories/[id]", "PATCH", { id }, { archived: true }));
  onlyChanged(after, category, { archived: true });
});

test("rewording a time entry leaves its times, category and people", async () => {
  const a = await account();
  const mira = mintId();
  await ok(a.call("people", "POST", {}, { id: mira, name: "Mira" }));
  const { category } = await ok(a.call("categories", "POST", {}, { name: "Work" }));
  const id = mintId();
  const { entry } = await ok(a.call("time-entries", "POST", {}, {
    id, description: "Call", categoryId: category.id, personIds: [mira],
    startTime: "2026-05-01T10:00:00.000Z", endTime: "2026-05-01T11:00:00.000Z",
  }));
  const { entry: after } = await ok(
    a.call("time-entries/[id]", "PATCH", { id }, { description: "Long call" }),
  );
  onlyChanged(after, entry, { description: "Long call" });
});

test("one-field gym edits leave the workout, the gym and the exercise", async () => {
  const a = await account();
  const { location } = await ok(a.call("gym/locations", "POST", {}, {
    code: "STR", name: "Strong", color: "#112233",
  }));
  const id = mintId();
  const { session } = await ok(a.call("gym/sessions", "POST", {}, {
    id, date: "2026-05-01", locationId: location.id, notes: "heavy",
    exercises: [{ name: "Squat", notes: "deep", sets: [{ weight: 100, reps: 5 }] }],
    endedAt: "2026-05-01T12:00:00.000Z",
  }));
  const { session: noted } = await ok(a.call("gym/sessions/[id]", "PATCH", { id }, { notes: "PR" }));
  onlyChanged(noted, session, { notes: "PR" });
  const { session: moved } = await ok(
    a.web("gym/sessions/[id]", "PATCH", { id }, { date: "2026-05-02" }),
  );
  onlyChanged(moved, noted, { date: "2026-05-02" });

  const { location: renamed } = await ok(
    a.call("gym/locations/[id]", "PATCH", { id: location.id }, { name: "Stronger" }),
  );
  onlyChanged(renamed, location, { name: "Stronger" });

  const exerciseId = session.exercises[0].exerciseId;
  await ok(a.call("gym/exercises/[id]", "PATCH", { id: exerciseId }, { notes: "belt" }));
  const { exercise } = await ok(
    a.call("gym/exercises/[id]", "PATCH", { id: exerciseId }, { archived: true }),
  );
  assert.equal(exercise.name, "Squat");
  assert.equal(exercise.notes, "belt");
});
