// Who gets the full Lio PS5 Optimizer?
// Same rule the store uses for the Ultimate Bundle (public/assets/js/store.js):
// a paid or admin-gifted Pro member, or anyone who bought "ultimate".
// `db` is a Supabase client that bypasses RLS (service_role) — server only.

export async function hasPs5FullAccess(db, userId) {
  if (!userId) return { allowed: false, via: null };

  let { data: profile, error } = await db.from("profiles")
    .select("membership, gift_pro_until").eq("id", userId).maybeSingle();
  if (error && /gift_pro_until/.test(error.message || "")) {
    // admin.sql not run yet — the gift column doesn't exist
    ({ data: profile, error } = await db.from("profiles").select("membership").eq("id", userId).maybeSingle());
  }
  if (error) throw error;

  const giftActive = !!(profile?.gift_pro_until && new Date(profile.gift_pro_until) > new Date());
  if (profile?.membership === "pro" || giftActive) return { allowed: true, via: "pro" };

  const { data: owned, error: pErr } = await db.from("purchases")
    .select("id").eq("user_id", userId).eq("product_id", "ultimate").limit(1);
  if (pErr) throw pErr;
  if ((owned || []).length > 0) return { allowed: true, via: "ultimate" };

  return { allowed: false, via: null };
}
