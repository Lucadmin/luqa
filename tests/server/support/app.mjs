/** Real routes, real services, real SQL — in one process. */
import { after } from "node:test";
import "./hooks.mjs";

process.env.AUTH_SECRET = "test-only-secret";
process.env.APP_ALLOWED_EMAILS = "a@example.test,b@example.test";
// Vercel runs in UTC. A test that passes only on a laptop in Berlin is how the
// day-boundary bugs got through.
process.env.TZ = "UTC";

export const { rawSql, statements } = await import("./neon.mjs");
after(async () => (await import("./neon.mjs")).close());
export const { signInAs } = await import("./api-auth.mjs");
export const { pushed } = await import("./push-sync.mjs");
export const { db, dbWithDeleted } = await import("../../../src/lib/db.ts");
const tokens = await import("../../../src/lib/mobile-auth-tokens.ts");

let users = 0;

/** A fresh account with a signed-in phone. */
export async function account() {
  users += 1;
  // Only two addresses are allowed in; the case-insensitive allowlist means a
  // new user per test needs its own entry.
  const email = `user${users}@example.test`;
  process.env.APP_ALLOWED_EMAILS += `,${email}`;
  const user = await db.user.create({ data: { email, passwordHash: "x" } });
  const pair = tokens.createMobileTokenPair();
  await db.mobileSession.create({
    data: {
      userId: user.id,
      deviceId: `device-${users}`,
      accessTokenHash: pair.accessTokenHash,
      accessExpiresAt: pair.accessExpiresAt,
      refreshTokenHash: pair.refreshTokenHash,
      refreshExpiresAt: pair.refreshExpiresAt,
    },
  });

  /** Calls a route handler the way the phone does. */
  async function call(path, method, params = {}, body, search = "") {
    const route = await import(`../../../src/app/api/v1/${path}/route.ts`);
    const request = new Request(`https://luqa.test/api/v1/${path}${search}`, {
      method,
      headers: { authorization: `Bearer ${pair.accessToken}` },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
    const response = await route[method](request, {
      params: Promise.resolve(params),
    });
    const text = await response.text();
    return { status: response.status, body: text ? JSON.parse(text) : null };
  }

  /** Calls one of the older routes the browser uses. */
  async function web(path, method, params = {}, body, search = "") {
    signInAs(user.id);
    const route = await import(`../../../src/app/api/${path}/route.ts`);
    const request = new Request(`https://luqa.test/api/${path}${search}`, {
      method,
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
    const response = await route[method](request, {
      params: Promise.resolve(params),
    });
    const text = await response.text();
    return { status: response.status, body: text ? JSON.parse(text) : null };
  }

  /** One page of the delta feed for one collection. */
  async function sync(collection, cursor) {
    const query = new URLSearchParams({ collections: collection });
    if (cursor) query.set(`cursor.${collection}`, cursor);
    const { body } = await call("sync", "GET", {}, undefined, `?${query}`);
    return body.collections[collection];
  }

  return { userId: user.id, tokens: pair, call, web, sync };
}

let ids = 0;
/** An id shaped like the ones the phone mints. */
export function mintId() {
  ids += 1;
  return `01TESTCLIENTID${String(ids).padStart(12, "0")}`;
}
