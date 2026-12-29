// node --test Tests/server
import assert from "node:assert/strict";
import { generateKeyPairSync, verify } from "node:crypto";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { beforeEach, afterEach, test } from "node:test";
import worker from "../../server/worker.js";

const { privateKey, publicKey } = generateKeyPairSync("ed25519");
const env = {
  PAYMENT_LINK_URL: "https://buy.stripe.com/test",
  PAYMENT_LINK_ID: "plink_tabmux",
  STRIPE_KEY: "test",
  LICENSE_KEY: Buffer.from(privateKey.export({ format: "jwk" }).d, "base64url").toString("base64"),
  ASSETS: { fetch: () => new Response("file") },
};
const realFetch = globalThis.fetch;
const realError = console.error;
let sent, stripeCalls;

// The parts of Cloudflare's database that the worker uses, on SQLite.
function database() {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(readFileSync(new URL("../../server/migrations/0001_orders.sql", import.meta.url), "utf8"));
  const prepare = (sql) => ({
    bind: (...values) => ({ run: async () => ({ meta: { changes: Number(sqlite.prepare(sql).run(...values).changes) } }) }),
  });
  return { sqlite, prepare, batch: async (list) => { const out = []; for (const one of list) out.push(await one.run()); return out; } };
}

beforeEach(() => {
  sent = [];
  console.error = () => {};
  env.DB = database();
  env.EMAIL = { send: async (message) => { sent.push(message); } };
  env.LOOKUPS = { limit: async () => ({ success: true }) };
});
afterEach(() => { globalThis.fetch = realFetch; console.error = realError; });

const get = (path, settings = env) => worker.fetch(new Request(`https://tabmux.sh${path}`), settings);
const stripe = (session, status = 200) => { globalThis.fetch = async () => Response.json(session, { status }); };
const id = "cs_test_abcdefghijkl";
const link = `/thanks?session_id=${id}`;
const paid = { id, status: "complete", payment_status: "paid", payment_link: "plink_tabmux", customer_details: { email: "Buyer@Example.com" } };
const keyIn = (text) => text.match(/dGFi[\w-]+\.[\w-]+/)?.[0];

// Stripe's list of checkouts, one per page, with exact matching on the email address.
function stripeList(sessions) {
  stripeCalls = [];
  globalThis.fetch = async (address) => {
    const query = new URL(address).searchParams;
    stripeCalls.push(query);
    const email = query.get("customer_details[email]");
    if (email && query.has("payment_link")) return Response.json({ error: { message: `Not both for ${email}` } }, { status: 400 });
    const found = sessions.filter((s) => !email || s.customer_details.email === email);
    const next = found.findIndex((s) => s.id === query.get("starting_after")) + 1;
    return Response.json({ data: found.slice(next, next + 1), has_more: next + 1 < found.length });
  };
}

async function askFor(email, settings = env) {
  const work = [];
  const answer = await worker.fetch(
    new Request("https://tabmux.sh/lost-key", { method: "POST", body: new URLSearchParams({ email }) }),
    settings, { waitUntil: (promise) => work.push(promise) });
  await Promise.all(work);
  return answer;
}

test("a paid checkout shows a valid key once and emails the same key", async () => {
  stripe(paid);
  const first = await (await get(link)).text();
  const key = first.match(/unlock\?key=([\w.-]+)/)[1];
  const [payload, signature] = key.split(".").map((part) => Buffer.from(part, "base64url"));
  assert.match(payload.toString(), /^tabmux:[0-9a-f]{24}$/);
  assert.ok(verify(null, payload, publicKey, signature));
  assert.ok(first.includes("mailto:support@nerdypros.com?subject=TabMux%20Support"));
  assert.ok(first.includes("also emailed"));

  const again = await (await get(link)).text();
  assert.equal(keyIn(again), undefined);
  assert.ok(!again.includes("Buyer@Example.com") && again.includes("/lost-key"));

  assert.equal(sent.length, 1);
  assert.equal(sent[0].to, "Buyer@Example.com");
  assert.ok(sent[0].text.includes(key) && sent[0].html.includes(key));
});

test("two people opening the page together get one key between them", async () => {
  stripe(paid);
  const pages = await Promise.all([1, 2, 3, 4].map(async () => (await get(link)).text()));
  assert.equal(pages.filter(keyIn).length, 1);
  assert.equal(sent.length, 1);
});

test("only opening the page uses up the showing", async () => {
  stripe(paid);
  assert.equal((await worker.fetch(new Request(`https://tabmux.sh${link}`, { method: "HEAD" }), env)).status, 405);
  assert.ok(keyIn(await (await get(link)).text()));
});

test("if email is down the key still shows, and the timer emails it later", async () => {
  stripe(paid);
  const working = env.EMAIL;
  env.EMAIL = { send: async () => { throw new Error("down"); } };
  const text = await (await get(link)).text();
  assert.ok(keyIn(text) && text.includes("couldn’t email"));
  env.EMAIL = working;
  stripeList([paid]);
  await worker.scheduled({}, env);
  await worker.scheduled({}, env);
  assert.equal(sent.length, 1);
  assert.equal(keyIn(sent[0].text), keyIn(text));
});

test("the timer emails every new buyer once, and nobody else", async () => {
  stripeList([
    paid,
    { ...paid, id: "cs_test_second000000", customer_details: { email: "two@example.com" } },
    { ...paid, id: "cs_test_unpaid000000", payment_status: "unpaid" },
    { ...paid, id: "cs_test_other0000000", payment_link: "plink_other" },
  ]);
  await worker.scheduled({}, env);
  await worker.scheduled({}, env);
  assert.deepEqual(sent.map((m) => m.to), ["Buyer@Example.com", "two@example.com"]);
  assert.equal(stripeCalls[0].get("payment_link"), "plink_tabmux");
});

test("a lost key goes only to the address on the purchase", async () => {
  stripeList([
    paid,
    { ...paid, id: "cs_test_second000000", customer_details: { email: "two@example.com" } },
    { ...paid, id: "cs_test_other0000000", payment_link: "plink_other" },
    { ...paid, id: "cs_test_unpaid000000", payment_status: "unpaid", status: "open" },
  ]);
  const known = await askFor("Buyer@Example.com");
  const unknown = await askFor("stranger@example.com");
  const [a, b] = [await known.text(), await unknown.text()];
  assert.equal(a, b);
  assert.equal(known.status, unknown.status);
  assert.equal(keyIn(a), undefined);
  assert.deepEqual(sent.map((m) => m.to), ["Buyer@Example.com"]);
});

test("asking again within ten minutes sends nothing more", async () => {
  stripeList([paid]);
  await askFor("Buyer@Example.com");
  await askFor("buyer@example.com");
  assert.equal(sent.length, 1);
  env.DB.sqlite.exec("UPDATE lookups SET at = at - 601000");
  await askFor("Buyer@Example.com");
  assert.equal(sent.length, 2);
});

test("a failed lost key request can be tried again at once", async () => {
  stripe({}, 500);
  assert.equal((await askFor("Buyer@Example.com")).status, 200);
  stripeList([paid]);
  await askFor("Buyer@Example.com");
  assert.equal(sent.length, 1);
});

test("bad and repeated lost key requests never reach Stripe", async () => {
  globalThis.fetch = () => assert.fail("asked Stripe");
  for (const email of ["", "x", "a@b", "a b@example.com", `${"a".repeat(250)}@example.com`]) assert.equal((await askFor(email)).status, 400);
  assert.equal((await askFor("a@example.com", { ...env, LOOKUPS: { limit: async () => ({ success: false }) } })).status, 429);
  assert.equal((await get("/lost-key")).status, 200);
});

test("no address or key is stored", async () => {
  stripe(paid);
  await get(link);
  stripeList([paid]);
  await askFor("Buyer@Example.com");
  const stored = JSON.stringify([env.DB.sqlite.prepare("SELECT * FROM orders").all(), env.DB.sqlite.prepare("SELECT * FROM lookups").all()]);
  assert.ok(!/example|cs_test|dGFi/i.test(stored));
});

test("an order that a coupon makes free gets a key", async () => {
  stripe({ ...paid, payment_status: "no_payment_required" });
  assert.ok(keyIn(await (await get(link)).text()));
});

test("nobody else gets a key", async () => {
  for (const [session, status, expected] of [
    [{ ...paid, payment_status: "unpaid" }, 200, 402],
    [{ ...paid, status: "open", payment_status: "no_payment_required" }, 200, 402],
    [{ ...paid, payment_status: "no_payment_required", payment_link: "plink_other" }, 200, 404],
    [{ ...paid, payment_link: "plink_other" }, 200, 404],
    [{ ...paid, payment_link: null }, 200, 404],
    [{}, 404, 404],
    [{}, 500, 502],
  ]) {
    stripe(session, status);
    const answer = await get(link);
    assert.equal(answer.status, expected);
    assert.equal(keyIn(await answer.text()), undefined);
  }
  stripe({ ...paid, payment_link: undefined });
  assert.equal((await get(link, { ...env, PAYMENT_LINK_ID: "" })).status, 404);
  assert.equal(sent.length, 0);
});

test("bad checkout ids never reach Stripe", async () => {
  globalThis.fetch = () => assert.fail("asked Stripe");
  for (const id of ["", "x", "cs_../../customers", "cs_test_abc?expand=1234567", "%3Cscript%3E"]) {
    assert.equal((await get(`/thanks?session_id=${id}`)).status, 404);
  }
});

test("buying", async () => {
  assert.equal((await get("/buy")).headers.get("location"), env.PAYMENT_LINK_URL);
  assert.equal((await get("/buy", { ...env, PAYMENT_LINK_URL: "" })).status, 503);
  assert.equal(await (await get("/")).text(), "file");
});
