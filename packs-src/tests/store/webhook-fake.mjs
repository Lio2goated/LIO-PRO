// Test stand-in for netlify/lib/server.mjs used by the Stripe webhook tests:
// an in-memory database and a fake Stripe that only accepts the test signature.
import { readFileSync } from "node:fs";
export const db = { purchases: [], profiles: {} };
export const fakeStripe = { subs: {}, links: {} };
export function reset() { db.purchases = []; db.profiles = {}; fakeStripe.subs = {}; fakeStripe.links = {}; productsRequests.length = 0; }

export function stripe() {
  return {
    webhooks: { constructEvent(raw, sig, secret) { if (sig !== "t=1,v1=good" || secret !== "whsec_test") throw new Error("No signatures found matching the expected signature"); return JSON.parse(raw); } },
    subscriptions: { async retrieve(id) { const s = fakeStripe.subs[id]; if (!s) throw new Error("No such subscription"); return s; } },
    paymentLinks: { async retrieve(id) { const l = fakeStripe.links[id]; if (!l) throw new Error("No such payment link"); return l; } }
  };
}
export function supabaseAdmin() {
  return { from(table) {
    const f = { eq: {} }; let op = "select", row = null;
    const q = {
      select() { return q; }, eq(k, v) { f.eq[k] = v; return q; }, maybeSingle() { f.single = true; return q; },
      upsert(r, opt) { op = "upsert"; row = r; f.opt = opt; return q; }, delete() { op = "delete"; return q; },
      then(res, rej) { return Promise.resolve(run()).then(res, rej); }
    };
    function run() {
      if (table === "purchases") {
        if (op === "upsert") { const i = db.purchases.findIndex(p => p.stripe_session_id === row.stripe_session_id); if (i >= 0) db.purchases[i] = row; else db.purchases.push(row); return { error: null }; }
        if (op === "delete") { db.purchases = db.purchases.filter(p => p.stripe_payment_intent !== f.eq.stripe_payment_intent); return { error: null }; }
      }
      if (table === "profiles") {
        if (op === "upsert") { db.profiles[row.id] = { ...(db.profiles[row.id] || {}), ...row }; return { error: null }; }
        if (f.eq.id) return { data: db.profiles[f.eq.id] || null, error: null };
        if (f.eq.stripe_customer_id) { const p = Object.values(db.profiles).find(x => x.stripe_customer_id === f.eq.stripe_customer_id); return { data: p ? { id: p.id } : null, error: null }; }
      }
      return { data: null, error: { message: "unexpected query" } };
    }
    return q;
  } };
}
export const json = (status, body) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
export const missingEnv = (names) => names.filter(n => !process.env[n]);
export { siteUrlFor } from "../../../netlify/lib/site-url.mjs";

// A different products.json for each copy of the site, like the real deploys:
//   LIVE_URL   -> exactly what liostweaks.netlify.app serves today (snapshot of main: 4 packs, live links)
//   BRANCH_URL -> the store-test copy: this branch's catalog with ONLY Controller on (test) sale,
//                 shaped the way tools/make_preview.py builds it (no live links)
//   anything else (local tests without a deploy) -> this branch's public/products.json, as before
export const LIVE_URL = "https://liostweaks.netlify.app";
export const BRANCH_URL = "https://store-test--liostweaks.netlify.app";
export const CONTROLLER_TEST_LINK = "https://buy.stripe.com/test_6oU8wPecEaUc513arr0Jq00";
const read = (rel) => JSON.parse(readFileSync(new URL(rel, import.meta.url)));
export function liveProducts() { return read("./fixtures/live-products.json"); }
export function branchProducts() {
  return read("../../../public/products.json").map(({ previousPaymentLinks, ...p }) =>
    p.id === "controller" ? { ...p, status: "on-sale", paymentLink: CONTROLLER_TEST_LINK } : { ...p, paymentLink: "" });
}
// Records which copy of the site the webhook asked for
export const productsRequests = [];
export async function loadProducts(base) {
  productsRequests.push(base);
  if (base === LIVE_URL) return liveProducts();
  if (base === BRANCH_URL) return branchProducts();
  return read("../../../public/products.json");
}
