import assert from "node:assert/strict";
import test from "node:test";

import { account, dbWithDeleted, mintId } from "./support/app.mjs";

// The server runs on UTC, the owner in Berlin. In July that is two hours, so
// the 03:00 start of a day is 01:00 UTC.

async function ok(response) {
  const { status, body } = await response;
  assert.ok(status < 300, `${status} ${JSON.stringify(body)}`);
  return body;
}

/** An hour from 03:30 Berlin on 1 July: today, though 01:30 UTC. */
async function earlyHour(a, fields) {
  await ok(a.call("time-entries", "POST", {}, {
    id: mintId(), startTime: "2026-07-01T01:30:00.000Z",
    endTime: "2026-07-01T02:30:00.000Z", ...fields,
  }));
}

for (const goalPeriod of ["DAY", "WEEK"]) {
  test(`time tracked just after the day starts counts for that day (${goalPeriod})`, async () => {
    const a = await account();
    const { category } = await ok(a.call("categories", "POST", {}, { name: "Reading" }));
    await ok(a.call("habits", "POST", {}, {
      id: mintId(), name: "Read", goalType: "TIME", goalPeriod, targetSeconds: 3600,
      categoryId: category.id,
    }));
    await earlyHour(a, { categoryId: category.id });
    // 2026-06-29 is a Monday, so the week holds both days.
    const day = await ok(a.web("habits/day", "GET", {}, undefined, "?date=2026-07-01"));
    assert.equal(day.habits[0].seconds, 3600);
    const stats = await ok(
      a.web("habits/stats", "GET", {}, undefined, "?from=2026-06-30&to=2026-07-01"),
    );
    if (goalPeriod === "DAY") {
      assert.deepEqual(stats.stats[0].fractions, { "2026-06-30": 0, "2026-07-01": 1 });
    }
  });
}

test("a habit made just after midnight counts its interval from that day", async () => {
  const a = await account();
  const id = mintId();
  await ok(a.call("habits", "POST", {}, {
    id, name: "Shave", scheduleType: "INTERVAL", intervalDays: 2,
  }));
  // 00:30 on 1 July in Berlin.
  await dbWithDeleted.habit.update({
    where: { id }, data: { createdAt: new Date("2026-06-30T22:30:00.000Z") },
  });
  const first = await ok(a.web("habits/day", "GET", {}, undefined, "?date=2026-07-01"));
  assert.equal(first.habits.length, 1);
  const next = await ok(a.web("habits/day", "GET", {}, undefined, "?date=2026-07-02"));
  assert.equal(next.habits.length, 0);
});

test("the report files an early hour under the day it happened", async () => {
  const a = await account();
  await earlyHour(a, {});
  const report = await ok(a.web(
    "reports", "GET", {}, undefined,
    "?from=2026-06-29T00:00:00.000Z&to=2026-07-03T00:00:00.000Z",
  ));
  assert.match(JSON.stringify(report), /2026-07-01/);
  assert.doesNotMatch(JSON.stringify(report), /2026-06-30/);
});
