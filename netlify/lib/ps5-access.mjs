// Who gets the full Lio PS5 Optimizer?
// Pro members (paid or admin-gifted), and buyers of PlayStation Optimization,
// the Ultimate Bundle, or the previous Ultimate Bundle ("ultimate").
// `db` is a Supabase client that bypasses RLS (service_role) — server only.
import { hasKey } from "./entitlements.mjs";

export async function hasPs5FullAccess(db, userId) {
  if (!userId) return { allowed: false, via: null };
  return hasKey(db, userId, "ps5");
}
