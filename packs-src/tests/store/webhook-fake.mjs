// Test stand-in for netlify/lib/server.mjs used by the Stripe webhook tests:
// an in-memory database and a fake Stripe that only accepts the test signature.
import { readFileSync } from "node:fs";
export const db = { purchases: [], profiles: {} };
export const fakeStripe = { subs: {}, links: {} };
export function reset() { db.purchases = []; db.profiles = {}; fakeStripe.subs = {}; fakeStripe.links = {}; }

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
export async function loadProducts() { return JSON.parse(readFileSync(new URL("../../../public/products.json", import.meta.url))); }
