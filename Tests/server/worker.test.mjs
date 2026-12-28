// node --test Tests/server
import assert from "node:assert/strict";
import { generateKeyPairSync, verify } from "node:crypto";
import { afterEach, test } from "node:test";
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
afterEach(() => { globalThis.fetch = realFetch; });

const get = (path, settings = env) => worker.fetch(new Request(`https://tabmux.sh${path}`), settings);
const stripe = (session, status = 200) => { globalThis.fetch = async () => Response.json(session, { status }); };
const paid = { payment_status: "paid", payment_link: "plink_tabmux" };
const link = "/thanks?session_id=cs_test_abcdefghijkl";

test("a paid checkout gets a valid key, the same one each time", async () => {
  stripe(paid);
  const first = await (await get(link)).text();
  const key = first.match(/unlock\?key=([\w.-]+)/)[1];
  const [payload, signature] = key.split(".").map((part) => Buffer.from(part, "base64url"));
  assert.match(payload.toString(), /^tabmux:[0-9a-f]{24}$/);
  assert.ok(verify(null, payload, publicKey, signature));
  assert.ok((await (await get(link)).text()).includes(key));
  assert.ok(first.includes("mailto:support@nerdypros.com?subject=TabMux%20Support"));
});

test("an order that a coupon makes free gets a key", async () => {
  stripe({ ...paid, status: "complete", payment_status: "no_payment_required" });
  assert.match(await (await get(link)).text(), /unlock\?key=/);
});

test("nobody else gets a key", async () => {
  for (const [session, status, expected] of [
    [{ ...paid, payment_status: "unpaid" }, 200, 402],
    [{ ...paid, status: "open", payment_status: "no_payment_required" }, 200, 402],
    [{ ...paid, status: "complete", payment_status: "no_payment_required", payment_link: "plink_other" }, 200, 404],
    [{ ...paid, payment_link: "plink_other" }, 200, 404],
    [{ ...paid, payment_link: null }, 200, 404],
    [{}, 404, 404],
    [{}, 500, 502],
  ]) {
    stripe(session, status);
    const answer = await get(link);
    assert.equal(answer.status, expected);
    assert.ok(!(await answer.text()).includes("unlock?key"));
  }
  stripe({ payment_status: "paid", payment_link: undefined });
  assert.equal((await get(link, { ...env, PAYMENT_LINK_ID: "" })).status, 404);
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
