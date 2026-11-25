// Stripe webhook: paid, unpaid, refunded, old links, subscriptions (active, past_due, cancelled, expired).
// node --import ./packs-src/tests/store/register-webhook.mjs --test packs-src/tests/store/webhook.test.mjs
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
for (const [k, v] of Object.entries({ STRIPE_SECRET_KEY: "sk_test_x", STRIPE_WEBHOOK_SECRET: "whsec_test", SUPABASE_URL: "https://x.supabase.co", SUPABASE_SERVICE_ROLE_KEY: "x" })) process.env[k] = v;
const { default: hook } = await import("../../../netlify/functions/stripe-webhook.mjs");
const F = await import("./webhook-fake.mjs");
const { keysForPurchases } = await import("../../../netlify/lib/entitlements.mjs");
const send = (event, sig = "t=1,v1=good") => hook(new Request("http://x/api/stripe-webhook", { method: "POST", headers: { "stripe-signature": sig }, body: JSON.stringify(event) }));
const paid = (o) => ({ type: "checkout.session.completed", data: { object: { id: "cs_" + Math.random().toString(36).slice(2), mode: "payment", payment_status: "paid", client_reference_id: "u1", payment_intent: "pi_1", amount_total: 1799, currency: "usd", ...o } } });
beforeEach(() => F.reset());

test("forged or unsigned events are refused and change nothing", async () => {
  assert.equal((await send(paid({ metadata: { product_id: "bundle" } }), "t=1,v1=forged")).status, 400);
  assert.equal(F.db.purchases.length, 0);
});
test("GET is refused", async () => assert.equal((await hook(new Request("http://x/api/stripe-webhook"))).status, 405));
test("missing Netlify secrets -> 500 so Stripe retries later", async () => {
  const k = process.env.STRIPE_WEBHOOK_SECRET; delete process.env.STRIPE_WEBHOOK_SECRET;
  const r = await send(paid({})); process.env.STRIPE_WEBHOOK_SECRET = k; assert.equal(r.status, 500);
});
test("paid checkout with the payment link's product_id records the purchase and unlocks it", async () => {
  F.fakeStripe.links.plink_aim = { id: "plink_aim", url: "https://buy.stripe.com/test_aim", metadata: { product_id: "aim" } };
  assert.equal((await send(paid({ payment_link: "plink_aim" }))).status, 200);
  assert.equal(F.db.purchases.length, 1); assert.equal(F.db.purchases[0].product_id, "aim"); assert.equal(F.db.purchases[0].user_id, "u1");
  assert.ok(keysForPurchases(F.db.purchases.map(p => p.product_id)).has("aim"));
});
test("the same event delivered twice is recorded once", async () => {
  const e = paid({ metadata: { product_id: "bundle" } });
  await send(e); await send(e); assert.equal(F.db.purchases.length, 1);
});
test("unpaid / pending bank payment is not recorded", async () => {
  await send(paid({ payment_status: "unpaid", metadata: { product_id: "bundle" } }));
  assert.equal(F.db.purchases.length, 0);
});
test("payment that succeeds later (async) is recorded then", async () => {
  await send({ ...paid({ metadata: { product_id: "fps" } }), type: "checkout.session.async_payment_succeeded" });
  assert.equal(F.db.purchases[0]?.product_id, "fps");
});
test("purchase without a Lio Tweaks user id is not recorded", async () => {
  await send(paid({ client_reference_id: null, metadata: { product_id: "bundle" } })); assert.equal(F.db.purchases.length, 0);
});
test("unknown product is not recorded", async () => {
  F.fakeStripe.links.plink_x = { id: "plink_x", url: "https://buy.stripe.com/test_unknown", metadata: {} };
  await send(paid({ payment_link: "plink_x" })); assert.equal(F.db.purchases.length, 0);
});
test("old live links still record what they sold (customers protected during migration)", async () => {
  const old = { "https://buy.stripe.com/3cI9AT8SkbYgctv0QR0Jq02": "fps", "https://buy.stripe.com/28EeVdc4w1jCfFH7ff0Jq04": "network", "https://buy.stripe.com/5kQ3cvecE1jCctvbvv0Jq05": "ultimate", "https://buy.stripe.com/dRmcN53y0d2kgJLczz0Jq03": "input" };
  let i = 0;
  for (const [url, id] of Object.entries(old)) { F.fakeStripe.links["pl" + i] = { id: "pl" + i, url, metadata: {} }; await send(paid({ payment_link: "pl" + i, payment_intent: "pi_" + i })); assert.equal(F.db.purchases.at(-1).product_id, id, url); i++; }
});
test("refund removes the purchase (access ends)", async () => {
  await send(paid({ metadata: { product_id: "macro" }, payment_intent: "pi_9" }));
  await send({ type: "charge.refunded", data: { object: { refunded: true, payment_intent: "pi_9" } } });
  assert.equal(F.db.purchases.length, 0);
});
test("partial refund keeps the purchase", async () => {
  await send(paid({ metadata: { product_id: "macro" }, payment_intent: "pi_8" }));
  await send({ type: "charge.refunded", data: { object: { refunded: false, payment_intent: "pi_8" } } });
  assert.equal(F.db.purchases.length, 1);
});
const sub = (id, status, customer = "cus_1") => (F.fakeStripe.subs[id] = { id, status, customer, metadata: { supabase_user_id: "u2" } });
test("Pro: checkout -> pro; failed renewal (past_due) keeps access while Stripe retries", async () => {
  sub("sub_1", "active");
  await send({ type: "checkout.session.completed", data: { object: { mode: "subscription", subscription: "sub_1", client_reference_id: "u2" } } });
  assert.equal(F.db.profiles.u2.membership, "pro");
  await send({ type: "customer.subscription.updated", data: { object: sub("sub_1", "past_due") } });
  assert.equal(F.db.profiles.u2.membership, "pro");
});
test("Pro: unpaid / incomplete_expired / cancelled -> free", async () => {
  for (const st of ["unpaid", "incomplete_expired", "canceled"]) {
    F.reset(); sub("sub_1", "active");
    await send({ type: "checkout.session.completed", data: { object: { mode: "subscription", subscription: "sub_1", client_reference_id: "u2" } } });
    await send({ type: "customer.subscription.updated", data: { object: sub("sub_1", st) } });
    assert.equal(F.db.profiles.u2.membership, "free", st);
  }
  F.reset(); sub("sub_1", "active");
  await send({ type: "checkout.session.completed", data: { object: { mode: "subscription", subscription: "sub_1", client_reference_id: "u2" } } });
  await send({ type: "customer.subscription.deleted", data: { object: sub("sub_1", "active") } });
  assert.equal(F.db.profiles.u2.membership, "free", "deleted");
});
test("Pro: a late event about an OLD subscription doesn't downgrade a new one", async () => {
  sub("sub_new", "active");
  await send({ type: "checkout.session.completed", data: { object: { mode: "subscription", subscription: "sub_new", client_reference_id: "u2" } } });
  await send({ type: "customer.subscription.deleted", data: { object: sub("sub_old", "canceled") } });
  assert.equal(F.db.profiles.u2.membership, "pro");
});
test("one-time purchases never change Pro membership", async () => {
  F.db.profiles.u1 = { id: "u1", membership: "pro" };
  await send(paid({ metadata: { product_id: "fps" } }));
  assert.equal(F.db.profiles.u1.membership, "pro");
});
