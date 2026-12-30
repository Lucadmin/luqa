import assert from "node:assert/strict";
import test from "node:test";

import { account, mintId } from "./support/app.mjs";

async function ok(response) {
  const { status, body } = await response;
  assert.ok(status < 300, `${status} ${JSON.stringify(body)}`);
  return body;
}

async function person(a, name = "Mira") {
  const id = mintId();
  await ok(a.call("people", "POST", {}, { id, name }));
  return id;
}

async function category(a, name = "Work") {
  const body = await ok(a.call("categories", "POST", {}, { id: mintId(), name }));
  return body.category.id;
}

async function gym(a, code = "STR") {
  const body = await ok(a.call("gym/locations", "POST", {}, {
    id: mintId(), code, name: code,
  }));
  return body.location.id;
}

async function workout(a, fields = {}) {
  const id = mintId();
  const body = await ok(a.call("gym/sessions", "POST", {}, {
    id, date: "2026-05-01", ...fields,
  }));
  return body.session;
}

const hour = {
  startTime: "2026-05-01T10:00:00.000Z",
  endTime: "2026-05-01T11:00:00.000Z",
};

async function timeEntry(a, fields = {}) {
  const id = mintId();
  await ok(a.call("time-entries", "POST", {}, { id, ...hour, ...fields }));
  return id;
}

// --- children move their parent ------------------------------------------------

test("changing only who was there reaches the other device", async () => {
  const a = await account();
  const mira = await person(a);
  const id = await timeEntry(a);
  const { cursor } = await a.sync("timeEntries");
  await ok(a.call("time-entries/[id]", "PATCH", { id }, { personIds: [mira] }));
  const delta = await a.sync("timeEntries", cursor);
  assert.deepEqual(delta.rows[0]?.personIds, [mira]);
});

for (const [client, patch] of [
  ["phone", (a, ...args) => a.call(...args)],
  ["browser", (a, ...args) => a.web(...args)],
]) {
  test(`changing only a workout's exercises on the ${client} reaches the other device`, async () => {
    const a = await account();
    const { id } = await workout(a);
    const { cursor } = await a.sync("gymSessions");
    await ok(patch(a, "gym/sessions/[id]", "PATCH", { id }, {
      exercises: [{ name: "Squat", sets: [{ reps: 5 }] }],
    }));
    const delta = await a.sync("gymSessions", cursor);
    assert.equal(delta.rows[0]?.exercises[0]?.name, "Squat");
  });
}

test("renaming an exercise refreshes the workouts that spell it out", async () => {
  const a = await account();
  const session = await workout(a, { exercises: [{ name: "Squad" }] });
  const { cursor } = await a.sync("gymSessions");
  await ok(a.call("gym/exercises/[id]", "PATCH", { id: session.exercises[0].exerciseId }, {
    name: "Squat",
  }));
  const delta = await a.sync("gymSessions", cursor);
  assert.equal(delta.rows[0]?.exercises[0]?.name, "Squat");
});

test("removing a note, gift or place reaches the other device", async () => {
  const a = await account();
  const id = await person(a);
  for (const [path, key, list, body] of [
    ["notes", "noteId", "notes", { body: "hi" }],
    ["gifts", "giftId", "gifts", { idea: "tea" }],
    ["places", "placeId", "places", { label: "Home", city: "Berlin" }],
  ]) {
    const child = mintId();
    await ok(a.call(`people/[id]/${path}`, "POST", { id }, { id: child, ...body }));
    const { cursor } = await a.sync("people");
    await ok(a.call(`people/[id]/${path}/[${key}]`, "DELETE", { id, [key]: child }));
    const delta = await a.sync("people", cursor);
    assert.deepEqual(delta.rows[0]?.[list], [], path);
  }
});

test("every delete leaves a tombstone", async () => {
  const a = await account();
  const mira = await person(a);
  const group = mintId();
  await ok(a.call("money/groups", "POST", {}, { id: group, name: "Flat" }));
  const bill = mintId();
  await ok(a.call("money/expenses", "POST", {}, { id: bill, amountCents: 100 }));
  const jo = await person(a, "Jo");
  const payback = mintId();
  await ok(a.call("money/settlements", "POST", {}, {
    id: payback, personId: jo, amountCents: 100,
  }));
  const tag = await category(a);
  const location = await gym(a);
  const session = await workout(a, { exercises: [{ name: "Squat" }] });
  const entry = await timeEntry(a);

  await ok(a.call("money/expenses/[id]", "DELETE", { id: bill }));
  await ok(a.call("money/settlements/[id]", "DELETE", { id: payback }));
  await ok(a.call("money/groups/[id]", "DELETE", { id: group }));
  await ok(a.call("people/[id]", "DELETE", { id: mira }));
  await ok(a.web("categories/[id]", "DELETE", { id: tag }));
  await ok(a.call("gym/sessions/[id]", "DELETE", { id: session.id }));
  await ok(a.web("gym/locations/[id]", "DELETE", { id: location }));
  // Only a lift nothing was logged against is deleted rather than archived.
  const unused = await workout(a, { exercises: [{ name: "Curl" }] });
  const curl = unused.exercises[0].exerciseId;
  await ok(a.call("gym/sessions/[id]", "PATCH", { id: unused.id }, { exercises: [] }));
  await ok(a.call("gym/exercises/[id]", "DELETE", { id: curl }));
  await ok(a.call("time-entries/[id]", "DELETE", { id: entry }));

  for (const [collection, id] of [
    ["expenses", bill], ["settlements", payback], ["groups", group], ["people", mira],
    ["categories", tag], ["gymSessions", session.id], ["gymLocations", location],
    ["exercises", curl], ["timeEntries", entry],
  ]) {
    assert.deepEqual((await a.sync(collection)).deleted, [id], collection);
  }
});

// --- somebody else's ids -------------------------------------------------------

test("another account's ids cannot be attached to anything", async () => {
  const a = await account();
  const b = await account();
  const theirs = {
    person: await person(b),
    category: await category(b),
    location: await gym(b),
    exercise: (await workout(b, { exercises: [{ name: "Squat" }] })).exercises[0].exerciseId,
    group: mintId(),
  };
  await ok(b.call("money/groups", "POST", {}, { id: theirs.group, name: "Flat" }));

  const entry = await timeEntry(a, { personIds: [theirs.person] });
  const tagged = await ok(a.call("time-entries/[id]", "PATCH", { id: entry }, {
    personIds: [theirs.person],
  }));
  assert.deepEqual(tagged.entry.personIds, []);
  const session = await workout(a);
  const habit = mintId();
  await ok(a.call("habits", "POST", {}, { id: habit, name: "Read", goalType: "TIME" }));
  const mine = await person(a, "Jo");
  const bill = mintId();
  await ok(a.call("money/expenses", "POST", {}, { id: bill, amountCents: 100 }));

  const attempts = [
    ["time-entries", "POST", {}, { ...hour, categoryId: theirs.category }],
    ["time-entries/[id]", "PATCH", { id: entry }, { categoryId: theirs.category }],
    ["habits", "POST", {}, { name: "Run", goalType: "TIME", categoryId: theirs.category }],
    ["habits/[id]", "PATCH", { id: habit }, { categoryId: theirs.category }],
    ["money/expenses", "POST", {}, { amountCents: 100, groupId: theirs.group }],
    ["money/expenses/[id]", "PATCH", { id: bill }, { groupId: theirs.group }],
    ["money/expenses/[id]", "PATCH", { id: bill }, { paidByPersonId: theirs.person }],
    ["money/groups", "POST", {}, { name: "Trip", memberIds: [theirs.person] }],
    ["money/settlements", "POST", {}, { personId: theirs.person, amountCents: 1 }],
    ["people/[id]", "PATCH", { id: mine }, {
      connections: [{ personId: theirs.person, closeness: 1 }],
    }],
    ["gym/sessions", "POST", {}, { locationId: theirs.location }],
    ["gym/sessions", "POST", {}, { exercises: [{ exerciseId: theirs.exercise }] }],
    ["gym/sessions/[id]", "PATCH", { id: session.id }, { locationId: theirs.location }],
    ["gym/sessions/[id]", "PATCH", { id: session.id }, {
      exercises: [{ exerciseId: theirs.exercise }],
    }],
  ];
  for (const [path, method, params, body] of attempts) {
    const response = await a.call(path, method, params, body);
    assert.equal(response.status, 400, `${method} ${path} ${JSON.stringify(body)}`);
  }
});

// --- things deleted on another device ------------------------------------------

test("a block of time filed under a category deleted elsewhere is kept", async () => {
  const a = await account();
  const tag = await category(a);
  const existing = await timeEntry(a);
  await ok(a.web("categories/[id]", "DELETE", { id: tag }));

  const id = await timeEntry(a, { categoryId: tag });
  const { rows } = await a.sync("timeEntries");
  assert.equal(rows.find((e) => e.id === id).categoryId, null);

  const { entry } = await ok(a.call("time-entries/[id]", "PATCH", { id: existing }, {
    categoryId: tag, description: "Kept",
  }));
  assert.equal(entry.description, "Kept");
  assert.equal(entry.categoryId, null);

  const habit = await ok(a.call("habits", "POST", {}, {
    id: mintId(), name: "Read", goalType: "TIME", categoryId: tag,
  }));
  assert.equal(habit.habit.categoryId, null);
  const renamed = await ok(a.call("habits/[id]", "PATCH", { id: habit.habit.id }, {
    name: "Books", categoryId: tag,
  }));
  assert.equal(renamed.habit.categoryId, null);
});

test("a workout at a gym or lift deleted elsewhere is kept", async () => {
  const a = await account();
  const location = await gym(a);
  const first = await workout(a, { exercises: [{ name: "Squat" }] });
  const exerciseId = first.exercises[0].exerciseId;
  const other = await workout(a);
  await ok(a.call("gym/sessions/[id]", "PATCH", { id: first.id }, { exercises: [] }));
  await ok(a.web("gym/locations/[id]", "DELETE", { id: location }));
  await ok(a.call("gym/exercises/[id]", "DELETE", { id: exerciseId }));

  const started = await workout(a, { locationId: location, exercises: [{ exerciseId }] });
  assert.equal(started.locationId, location);
  assert.equal(started.exercises[0]?.name, "Squat");
  const patched = await ok(a.call("gym/sessions/[id]", "PATCH", { id: other.id }, {
    locationId: location, exercises: [{ exerciseId }],
  }));
  assert.equal(patched.session.exercises.length, 1);

  const gyms = await a.sync("gymLocations");
  assert.equal(gyms.rows.find((l) => l.id === location)?.archived, true);
});

test("replaying the create of a deleted workout does not fail for ever", async () => {
  const a = await account();
  const { id } = await workout(a);
  await ok(a.call("gym/sessions/[id]", "DELETE", { id }));
  const replay = await a.call("gym/sessions", "POST", {}, { id, date: "2026-05-01" });
  assert.equal(replay.status, 200);
  assert.deepEqual((await a.sync("gymSessions")).deleted, [id]);
});

test("replaying the create of a deleted category or gym does not bring it back", async () => {
  const a = await account();
  const tag = await category(a);
  const location = await gym(a);
  await ok(a.web("categories/[id]", "DELETE", { id: tag }));
  await ok(a.web("gym/locations/[id]", "DELETE", { id: location }));
  await ok(a.call("categories", "POST", {}, { id: tag, name: "Work" }));
  await ok(a.call("gym/locations", "POST", {}, { id: location, code: "STR", name: "STR" }));
  assert.deepEqual((await a.sync("categories")).deleted, [tag]);
  assert.deepEqual((await a.sync("gymLocations")).deleted, [location]);
});

// --- names held by deleted or other rows ---------------------------------------

test("a category can take a deleted one's name, and is refused a living one's", async () => {
  const a = await account();
  const old = await category(a, "Work");
  const study = await category(a, "Study");
  await category(a, "Play");
  await ok(a.web("categories/[id]", "DELETE", { id: old }));
  const renamed = await ok(a.web("categories/[id]", "PATCH", { id: study }, { name: "Work" }));
  assert.equal(renamed.category.name, "Work");
  const clash = await a.web("categories/[id]", "PATCH", { id: study }, { name: "Play" });
  assert.equal(clash.status, 409);
});

test("a gym can take a deleted one's code, and is refused a living one's", async () => {
  const a = await account();
  const old = await gym(a, "OLD");
  const older = await gym(a, "ODD");
  const id = await gym(a, "NEW");
  await gym(a, "BUSY");
  await ok(a.web("gym/locations/[id]", "DELETE", { id: old }));
  await ok(a.web("gym/locations/[id]", "DELETE", { id: older }));
  await ok(a.call("gym/locations/[id]", "PATCH", { id }, { code: "OLD" }));
  await ok(a.web("gym/locations/[id]", "PATCH", { id }, { code: "ODD" }));
  const clash = await a.call("gym/locations/[id]", "PATCH", { id }, { code: "BUSY" });
  assert.equal(clash.status, 400);
});

test("a lift can be renamed to a spelling that was merged away", async () => {
  const a = await account();
  const session = await workout(a, {
    exercises: [{ name: "Latzug" }, { name: "Pulldown" }, { name: "Row" }],
  });
  const [alias, target, row] = session.exercises.map((e) => e.exerciseId);
  await ok(a.call("gym/exercises/[id]/merge", "POST", { id: alias }, {
    targetExerciseId: target,
  }));
  // Onto the lift that swallowed it: simply a rename.
  const back = await ok(a.call("gym/exercises/[id]", "PATCH", { id: target }, { name: "Latzug" }));
  assert.equal(back.exercise.name, "Latzug");

  await ok(a.call("gym/exercises/[id]/merge", "POST", { id: target }, { targetExerciseId: row }));
  const third = await workout(a, { exercises: [{ name: "Curl" }] });
  // Onto a spelling that means another lift: the same as typing it there.
  const merged = await ok(a.call(
    "gym/exercises/[id]", "PATCH", { id: third.exercises[0].exerciseId }, { name: "Latzug" },
  ));
  assert.equal(merged.mergedInto, row);
});
