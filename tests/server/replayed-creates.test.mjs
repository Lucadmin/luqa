import assert from "node:assert/strict";
import test from "node:test";

import { account, mintId } from "./support/app.mjs";

// The phone folds an edit into a time entry or habit create that is still
// queued, including one that landed but whose answer was lost.

test("a timer stopped before its create was acknowledged stays stopped", async () => {
  const a = await account();
  const id = mintId();
  const running = {
    id, description: "Read", categoryId: null, personIds: [],
    startTime: "2026-05-01T10:00:00.000Z", endTime: null,
  };
  await a.call("time-entries", "POST", {}, running);
  const retry = await a.call("time-entries", "POST", {}, {
    ...running, description: "Reading", endTime: "2026-05-01T11:00:00.000Z",
  });
  assert.equal(retry.status, 200);
  assert.equal(retry.body.entry.description, "Reading");
  assert.equal(retry.body.entry.endTime, "2026-05-01T11:00:00.000Z");
  const { rows } = await a.sync("timeEntries");
  assert.equal(rows.length, 1);
  assert.equal(rows[0].endTime, "2026-05-01T11:00:00.000Z");
});

test("an identical retry of a time entry or habit changes nothing", async () => {
  const a = await account();
  const entry = {
    id: mintId(), description: "Read", categoryId: null, personIds: [],
    startTime: "2026-05-01T10:00:00Z", endTime: null,
  };
  const habit = {
    id: mintId(), name: "Read", icon: null, color: "#112233", goalType: "TASK",
    goalPeriod: "DAY", targetCount: 1, targetSeconds: 0, categoryId: null,
    scheduleType: "DAILY", weekdays: [], weekInterval: 1, intervalDays: 2,
    intervalFromLastDone: false, timesPerPeriod: 3, anchorDate: null,
    dates: [], excludedDates: [],
  };
  for (const [path, collection, body] of [
    ["time-entries", "timeEntries", entry],
    ["habits", "habits", habit],
  ]) {
    await a.call(path, "POST", {}, body);
    const { cursor } = await a.sync(collection);
    await a.call(path, "POST", {}, body);
    assert.equal((await a.sync(collection, cursor)).rows.length, 0, path);
  }
});

test("an edit folded into a retried habit create is kept", async () => {
  const a = await account();
  const id = mintId();
  await a.call("habits", "POST", {}, { id, name: "Raed", color: "#112233" });
  const retry = await a.call("habits", "POST", {}, {
    id, name: "Read", goalType: "COUNT", targetCount: 3,
  });
  assert.equal(retry.status, 200);
  assert.equal(retry.body.habit.name, "Read");
  assert.equal(retry.body.habit.targetCount, 3);
  assert.equal(retry.body.habit.color, "#112233");
});
