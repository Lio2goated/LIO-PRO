// Who can use what. Server only (uses the service_role Supabase client).
// GRANTS must match "grants" in public/products.json (a test checks this).
// Pro members (paid or admin-gifted) get everything.

export const GRANTS = {
  "ultimate-tweaks": ["pack:fps", "pack:input", "pack:network", "pack:ultimate"],
  // Released products only. When a product is officially released, add it here AND in products.json.
  "bundle": ["pack:fps", "pack:input", "pack:network", "pack:ultimate", "ps5", "aim", "controller", "macro"],
  "aim": ["aim"],
  "macro": ["macro"],
  "controller": ["controller"],
  "fps": ["pack:fps"],
  "network": ["pack:network"],
  "playstation": ["ps5"],
  "xbox": ["xbox"],
  "macro-elite": ["macro-elite"],
  // retired listings: buyers keep exactly what they bought
  "ultimate": ["pack:fps", "pack:input", "pack:network", "pack:ultimate", "ps5"],
  "input": ["pack:input"]
};
export const ALL_KEYS = [...new Set(Object.values(GRANTS).flat())];

export function keysForPurchases(productIds) {
  const keys = new Set();
  for (const id of productIds || []) for (const k of GRANTS[id] || []) keys.add(k);
  return keys;
}

export async function getEntitlements(db, userId) {
  if (!userId) return { pro: false, keys: new Set(), products: [] };
  let { data: profile, error } = await db.from("profiles").select("membership, gift_pro_until").eq("id", userId).maybeSingle();
  if (error && /gift_pro_until/.test(error.message || "")) {
    ({ data: profile, error } = await db.from("profiles").select("membership").eq("id", userId).maybeSingle());   // admin.sql not run yet
  }
  if (error) throw error;
  const giftActive = !!(profile?.gift_pro_until && new Date(profile.gift_pro_until) > new Date());
  if (profile?.membership === "pro" || giftActive) return { pro: true, keys: new Set(ALL_KEYS), products: [] };
  const { data: owned, error: pErr } = await db.from("purchases").select("product_id").eq("user_id", userId);
  if (pErr) throw pErr;
  const products = (owned || []).map(r => r.product_id);
  return { pro: false, keys: keysForPurchases(products), products };
}

export async function hasKey(db, userId, key) {
  const e = await getEntitlements(db, userId);
  if (!e.keys.has(key)) return { allowed: false, via: null };
  if (e.pro) return { allowed: true, via: "pro" };
  return { allowed: true, via: e.products.find(p => (GRANTS[p] || []).includes(key)) || "purchase" };
}
