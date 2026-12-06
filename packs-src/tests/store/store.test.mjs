// Store v2 rules.  node --test packs-src/tests/store/store.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { GRANTS, keysForPurchases, getEntitlements, hasKey } from "../../../netlify/lib/entitlements.mjs";
import * as DDATA from "../../../netlify/lib/downloads-data.mjs";
const DOWNLOADS = DDATA.DOWNLOADS, PAUSED = DDATA.PAUSED || [];

const products = JSON.parse(readFileSync(new URL("../../../public/products.json", import.meta.url)));
const listed = products.filter(p => p.status !== "retired");
const OLD_LINKS = ["https://buy.stripe.com/3cI9AT8SkbYgctv0QR0Jq02", "https://buy.stripe.com/dRmcN53y0d2kgJLczz0Jq03", "https://buy.stripe.com/28EeVdc4w1jCfFH7ff0Jq04", "https://buy.stripe.com/5kQ3cvecE1jCctvbvv0Jq05"];

test("the 10 requested products are listed with the requested prices", () => {
  const want = { "Lio Ultimate Tweaks": 34.99, "Ultimate Bundle": 59.99, "Lio Aim Optimizer": 14.99, "Lio Macro Studio": 29.99, "Lio Controller Optimizer": 9.99,
    "Lio FPS Boost": 17.99, "Lio Ping Reducer": 19.99, "PlayStation Optimization": 9.99, "Xbox Optimization": 9.99, "Controller Macro Elite Edition": null };
  assert.deepEqual(Object.fromEntries(listed.map(p => [p.name, p.price])), want);
});
test("every listed product has description, features, art, compatibility, a details page and testing status", () => {
  for (const p of listed) {
    for (const k of ["slug", "description", "tagline", "art", "tested"]) assert.ok(p[k], `${p.id} needs ${k}`);
    assert.ok(p.features?.length && p.compat?.length, `${p.id} needs features and compatibility`);
  }
  assert.equal(new Set(listed.map(p => p.slug)).size, listed.length, "slugs are unique");
});
test("nothing can be bought until its Stripe checkout is set up", () => {
  for (const p of products) {
    if (p.status === "on-sale") assert.ok(p.paymentLink && typeof p.price === "number", `${p.id} on sale needs a link and price`);
    else assert.ok(!p.paymentLink, `${p.id} is ${p.status} but has a payment link`);
  }
  assert.equal(products.filter(p => p.status === "on-sale").length, 0, "no checkout is active yet");
});
test("an original (crossed-out) price only appears for a real discount", () => {
  for (const p of products) if ("compareAt" in p) assert.ok(typeof p.compareAt === "number" && p.compareAt > p.price, p.id);
});
test("old Stripe links still record the right product (webhook), and are never shown as a buy link", () => {
  const prev = Object.fromEntries(products.flatMap(p => (p.previousPaymentLinks || []).map(l => [l, p.id])));
  assert.deepEqual(prev, { [OLD_LINKS[0]]: "fps", [OLD_LINKS[1]]: "input", [OLD_LINKS[2]]: "network", [OLD_LINKS[3]]: "ultimate" });
  const site = readFileSync(new URL("../../../public/assets/js/store.js", import.meta.url), "utf8");
  for (const l of OLD_LINKS) assert.ok(!site.includes(l));
});
test("grants in products.json match the server's entitlement rules exactly", () => {
  for (const p of products) assert.deepEqual([...(p.grants || [])].sort(), [...(GRANTS[p.id] || [])].sort(), p.id);
  assert.deepEqual(Object.keys(GRANTS).sort(), products.map(p => p.id).sort());
});
test("every download a product promises exists on the server (or is listed as being rebuilt)", () => {
  for (const p of products) for (const d of p.downloads || []) { assert.ok(DOWNLOADS[d] || PAUSED.includes(d), `${p.id} -> ${d}`); assert.ok((p.grants || []).includes(`pack:${d}`), `${p.id} grants ${d}`); }
});
test("bundles really contain what they say", () => {
  const b = products.find(p => p.id === "bundle"), t = products.find(p => p.id === "ultimate-tweaks");
  for (const id of b.includes) for (const g of GRANTS[id]) assert.ok(GRANTS.bundle.includes(g), `bundle includes ${id} (${g})`);
  for (const id of ["fps", "network"]) for (const g of GRANTS[id]) assert.ok(GRANTS["ultimate-tweaks"].includes(g), `Ultimate Tweaks includes ${id}`);
  assert.ok(!GRANTS["ultimate-tweaks"].includes("ps5") && !GRANTS["ultimate-tweaks"].includes("aim"), "Ultimate Tweaks is PC packs only");
  for (const p of products.filter(x => x.status === "in-development")) for (const g of p.grants) assert.ok(!GRANTS.bundle.includes(g), `bundle must not promise ${p.id} before it's released`);
  assert.ok(!/later|future|when (they are|it is) released/i.test(b.features.join(" ")), "no promise of future products");
});
test("past buyers keep exactly what they bought", () => {
  assert.deepEqual([...keysForPurchases(["ultimate"])].sort(), ["pack:fps", "pack:input", "pack:network", "pack:ultimate", "ps5"]);
  assert.deepEqual([...keysForPurchases(["fps"])], ["pack:fps"]);
  assert.deepEqual([...keysForPurchases(["network"])], ["pack:network"]);
  assert.deepEqual([...keysForPurchases(["input"])], ["pack:input"]);
});

function fakeDb({ membership = "free", gift = null, purchases = [], noGiftColumn = false }) {
  return { from(table) {
    const q = { _cols: "", select(c) { this._cols = c; return this; }, eq() { return this; },
      async maybeSingle() { if (noGiftColumn && /gift_pro_until/.test(this._cols)) return { data: null, error: { message: "column profiles.gift_pro_until does not exist" } }; return { data: { membership, gift_pro_until: gift }, error: null }; },
      then(res) { return Promise.resolve({ data: purchases.map(product_id => ({ product_id })), error: null }).then(res); } };
    return q;
  } };
}
test("server: Pro and admin-gifted Pro get everything; expired gift doesn't", async () => {
  assert.ok((await getEntitlements(fakeDb({ membership: "pro" }), "u")).keys.has("macro"));
  assert.ok((await getEntitlements(fakeDb({ gift: new Date(Date.now() + 864e5).toISOString() }), "u")).keys.has("pack:ultimate"));
  assert.equal((await getEntitlements(fakeDb({ gift: "2020-01-01T00:00:00Z" }), "u")).keys.size, 0);
  assert.equal((await getEntitlements(fakeDb({ noGiftColumn: true }), "u")).keys.size, 0);
});
test("server: purchases unlock only their own downloads and tools", async () => {
  const tw = await getEntitlements(fakeDb({ purchases: ["ultimate-tweaks"] }), "u");
  assert.ok(tw.keys.has("pack:ultimate") && tw.keys.has("pack:fps") && !tw.keys.has("ps5") && !tw.keys.has("aim"));
  const aim = await getEntitlements(fakeDb({ purchases: ["aim"] }), "u");
  assert.ok(aim.keys.has("aim") && !aim.keys.has("pack:fps"));
  assert.deepEqual(await hasKey(fakeDb({ purchases: ["playstation"] }), "u", "ps5"), { allowed: true, via: "playstation" });
  assert.deepEqual(await hasKey(fakeDb({ purchases: ["ultimate"] }), "u", "ps5"), { allowed: true, via: "ultimate" });
  assert.deepEqual(await hasKey(fakeDb({ purchases: ["fps"] }), "u", "ps5"), { allowed: false, via: null });
  assert.equal((await getEntitlements(fakeDb({}), null)).keys.size, 0);
});
test("purchases table migration allows every product id", () => {
  const sql = readFileSync(new URL("../../../supabase/store-v2.sql", import.meta.url), "utf8");
  for (const p of products) assert.ok(sql.includes(`'${p.id}'`), p.id);
});
