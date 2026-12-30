/**
 * Neon's `Pool`, backed by an in-process Postgres (PGlite) instead of a
 * network. The real migrations build the schema, so constraints, nulls and
 * timestamp precision behave as they do in production — which is the point:
 * the bugs these tests pin down live in exactly those details.
 *
 * PGlite is not a dependency of this app; it arrives with the `prisma` CLI.
 */
import { EventEmitter } from "node:events";
import { readdirSync, readFileSync } from "node:fs";
import { PGlite } from "@electric-sql/pglite";

export * from "@neondatabase/serverless";

const MIGRATIONS = new URL("../../../prisma/migrations/", import.meta.url);

// Postgres keeps housekeeping timers running, which would hold every test file
// open for ten seconds after its last assertion.
const { setTimeout: schedule } = globalThis;
globalThis.setTimeout = Object.assign(
  (callback, delay, ...args) => {
    const timer = schedule(callback, delay, ...args);
    if (delay >= 10_000) timer.unref();
    return timer;
  },
  schedule,
);

const ready = (async () => {
  const pg = await PGlite.create();
  for (const name of readdirSync(MIGRATIONS).sort()) {
    if (!/^\d/.test(name)) continue;
    await pg.exec(readFileSync(new URL(`${name}/migration.sql`, MIGRATIONS), "utf8"));
  }
  // PGlite merges these by key, so every type has to be spelled out: Prisma's
  // adapter does its own decoding and must be handed the raw text.
  const { rows } = await pg.query("SELECT oid::int AS oid FROM pg_type");
  return { pg, oids: rows.map((row) => row.oid) };
})();

/** Every statement sent, so a test can assert on query counts. */
export const statements = [];

function encode(value) {
  if (value === null || value === undefined) return null;
  if (Array.isArray(value)) {
    const items = value.map((item) =>
      item === null ? "NULL" : `"${encode(item).replace(/(["\\])/g, "\\$1")}"`,
    );
    return `{${items.join(",")}}`;
  }
  if (typeof value === "object") return JSON.stringify(value);
  return String(value);
}

async function run(query, values = []) {
  const { pg, oids } = await ready;
  statements.push(query.text);
  const parsers = {};
  const serializers = {};
  for (const oid of oids) {
    parsers[oid] = (raw) => query.types.getTypeParser(oid, "text")(raw);
    serializers[oid] = encode;
  }
  const result = await pg.query(query.text, values, {
    rowMode: "array",
    parsers,
    serializers,
  });
  return {
    fields: result.fields,
    rows: result.rows,
    rowCount: result.rows.length || result.affectedRows || 0,
  };
}

// One connection, so a transaction has to hold everyone else off, the way
// separate connections would isolate it.
let tail = Promise.resolve();
function exclusive() {
  let release;
  const mine = new Promise((resolve) => (release = resolve));
  const turn = tail.then(() => release);
  tail = tail.then(() => mine);
  return turn;
}

export class Pool extends EventEmitter {
  async query(query, values) {
    const release = await exclusive();
    try {
      return await run(query, values);
    } finally {
      release();
    }
  }

  async connect() {
    const release = await exclusive();
    const client = new EventEmitter();
    client.query = run;
    client.release = () => release();
    return client;
  }

  async end() {}
}

/** Shuts Postgres down, so the process ends with the tests' own exit code. */
export async function close() {
  await (await ready).pg.close();
}

export async function rawSql(text, values) {
  const release = await exclusive();
  try {
    return (await (await ready).pg.query(text, values)).rows;
  } finally {
    release();
  }
}
