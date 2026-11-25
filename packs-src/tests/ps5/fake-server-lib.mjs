// Test stand-in for netlify/lib/server.mjs: a fake database keyed by test tokens.
export const USERS = {
  "tok-free": { id: "u-free", profile: { membership: "free" }, purchases: [] },
  "tok-fps": { id: "u-fps", profile: { membership: "free" }, purchases: ["fps"] },
  "tok-ult": { id: "u-ult", profile: { membership: "free" }, purchases: ["ultimate"] },
  "tok-pro": { id: "u-pro", profile: { membership: "pro" }, purchases: [] },
  "tok-gift": { id: "u-gift", profile: { membership: "free", gift_pro_until: "2999-01-01T00:00:00Z" }, purchases: [] },
  "tok-giftold": { id: "u-giftold", profile: { membership: "free", gift_pro_until: "2020-01-01T00:00:00Z" }, purchases: [] },
  "tok-nogiftcol": { id: "u-nogiftcol", profile: { membership: "free" }, purchases: ["ultimate"], noGiftColumn: true },
  "tok-dberror": { id: "u-dberror", dbError: true },
  // store v2 products
  "tok-aim": { id: "u-aim", profile: { membership: "free" }, purchases: ["aim"] },
  "tok-bundle": { id: "u-bundle", profile: { membership: "free" }, purchases: ["bundle"] },
  "tok-tweaks": { id: "u-tweaks", profile: { membership: "free" }, purchases: ["ultimate-tweaks"] }
};
const byId = Object.fromEntries(Object.values(USERS).map(u => [u.id, u]));
export const calls = [];

function query(table) {
  const f = { table, eq: {}, cols: "" };
  const q = {
    select(c) { f.cols = c; return q; },
    eq(k, v) { f.eq[k] = v; return q; },
    in(k, v) { f.in = [k, v]; return q; },
    limit() { return q; },
    maybeSingle() { f.single = true; return q; },
    then(res, rej) { return Promise.resolve(run()).then(res, rej); }
  };
  function run() {
    calls.push(JSON.parse(JSON.stringify(f)));
    const uid = f.eq.id || f.eq.user_id, u = byId[uid];
    if (u?.dbError) return { data: null, error: { message: "database offline" } };
    if (table === "profiles") {
      if (u?.noGiftColumn && /gift_pro_until/.test(f.cols)) return { data: null, error: { message: 'column profiles.gift_pro_until does not exist' } };
      return { data: u ? { ...u.profile } : null, error: null };
    }
    if (table === "purchases") {
      let rows = (u?.purchases || []).map((p, i) => ({ id: "p" + i, product_id: p }));
      if (f.eq.product_id) rows = rows.filter(r => r.product_id === f.eq.product_id);
      if (f.in) rows = rows.filter(r => f.in[1].includes(r.product_id));
      return { data: rows, error: null };
    }
    return { data: null, error: { message: "unknown table" } };
  }
  return q;
}
export function supabaseAdmin() { return { from: query }; }
export function json(status, body) { return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } }); }
export async function getUserFromRequest(req) {
  const h = req.headers.get("authorization") || "";
  const t = h.startsWith("Bearer ") ? h.slice(7) : "";
  return USERS[t] ? { id: USERS[t].id } : null;
}
export function missingEnv(names) { return names.filter(n => !process.env[n]); }
