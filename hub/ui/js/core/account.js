// The signed-in Lio Tweaks account inside Lio Hub: session, Pro membership and owned products.
// Ownership uses the website's own entitlements.mjs (getEntitlements) - the same rules the
// server uses before it hands out a download. Paid content itself is always checked by the
// server (downloads) or the database (Pro guides); this only decides what the hub SHOWS.

import { getEntitlements, GRANTS } from "../../shared/entitlements.mjs";

const SESSION_KEY = (envId) => `lio-hub:session:v1:${envId}`;
export const ENGINE_PACKS = ["fps", "input", "network"];
export const PRODUCT_NAMES = {
  "ultimate-tweaks": "Lio Ultimate Tweaks", bundle: "Ultimate Bundle", aim: "Lio Aim Optimizer", macro: "Lio Macro Studio",
  controller: "Lio Controller Optimizer", fps: "Lio FPS Boost", network: "Lio Ping Reducer", playstation: "PlayStation Optimization",
  xbox: "Xbox Optimization", "macro-elite": "Controller Macro Elite Edition", ultimate: "Lio Ultimate Tweaks (earlier version)", input: "Input Delay Pack",
};
export const PACK_NAMES = { fps: "Lio FPS Boost", input: "Input Delay Pack", network: "Lio Ping Reducer" };

/** Which Optimizer packs a set of entitlement keys unlocks. */
export function enginePacks(keys) {
  return ENGINE_PACKS.filter((p) => keys.has(`pack:${p}`));
}

/** Which pack zip to ask the download server for (any owned pack contains the engine). */
export function downloadProduct(keys) {
  for (const p of ["ultimate", "fps", "network", "input"]) if (keys.has(`pack:${p}`)) return p;
  return null;
}

export function createAccount({ supabase, envId, storage, now = () => Date.now() }) {
  let session = null;      // { access_token, refresh_token, expires_at (ms), user: { id, email } }
  let remember = false;
  let ent = { pro: false, gifted: false, keys: new Set(), products: [] };
  let status = "signed-out"; // signed-out | loading | signed-in
  let refreshTimer = null;
  const listeners = new Set();
  const emit = () => listeners.forEach((fn) => { try { fn(snapshot()); } catch (e) { console.error(e); } });

  const snapshot = () => ({
    status, email: session?.user?.email || null, userId: session?.user?.id || null,
    pro: ent.pro, keys: new Set(ent.keys), products: ent.products.slice(), packs: enginePacks(ent.keys), remember,
  });

  function save() {
    try {
      if (remember && session) storage?.setItem(SESSION_KEY(envId), JSON.stringify({ refresh_token: session.refresh_token }));
      else storage?.removeItem(SESSION_KEY(envId));
    } catch { /* storage unavailable: session lasts until the hub closes */ }
  }

  function accept(data) {
    if (!data?.access_token || !data?.refresh_token || !data?.user?.id) throw new Error("Lio Tweaks returned an unexpected sign-in response.");
    session = {
      access_token: data.access_token, refresh_token: data.refresh_token,
      expires_at: now() + Math.max(60, Number(data.expires_in) || 3600) * 1000,
      user: { id: data.user.id, email: data.user.email || "" },
    };
    save();
    schedule();
  }

  function schedule() {
    clearTimeout(refreshTimer);
    if (!session) return;
    const wait = Math.max(5_000, session.expires_at - now() - 60_000);
    refreshTimer = setTimeout(() => { refreshSession().catch(() => {}); }, Math.min(wait, 2_147_000_000));
    refreshTimer?.unref?.();   // never keeps a test process (Node) alive; no effect in the app
  }

  async function refreshSession() {
    if (!session) return null;
    try { accept(await supabase.auth.refresh(session.refresh_token)); return session.access_token; }
    catch (e) { if (e.status === 400 || e.status === 401) await signOut(); throw e; }
  }

  async function token() {
    if (!session) throw new Error("Please sign in first.");
    if (session.expires_at - now() < 60_000) await refreshSession();
    return session.access_token;
  }

  async function loadEntitlements() {
    const e = await getEntitlements(supabase.db(await token()), session.user.id);
    ent = { pro: e.pro, keys: e.keys, products: e.products };
  }

  async function signIn(email, password, keep) {
    email = String(email || "").trim();
    if (!validEmail(email)) throw fail("Enter the email address you use for Lio Tweaks.");
    if (!password) throw fail("Enter your password.");
    status = "loading"; emit();
    try {
      remember = !!keep;
      accept(await supabase.auth.signIn(email, password));
      await loadEntitlements();
      status = "signed-in"; emit();
      return snapshot();
    } catch (e) {
      session = null; ent = { pro: false, keys: new Set(), products: [] }; status = "signed-out"; save(); emit();
      throw e;
    }
  }

  const validEmail = (e) => /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e);
  const fail = (message, code = "validation") => Object.assign(new Error(message), { code });

  /**
   * Creates an account with the same Supabase sign-up the website uses.
   * Returns { result: "signed-in" } when the project doesn't require email confirmation,
   * otherwise { result: "confirm-email" } (also used when the email may already exist,
   * because Supabase deliberately doesn't reveal which emails are registered).
   */
  async function signUp(email, password, password2, keep) {
    email = String(email || "").trim();
    if (!validEmail(email)) throw fail("Enter a valid email address.");
    if (String(password || "").length < 8) throw fail("Password must be at least 8 characters.");
    if (password !== password2) throw fail("Passwords don't match.");
    const data = await supabase.auth.signUp(email, password);
    if (data?.access_token) {
      remember = !!keep;
      accept(data);
      await loadEntitlements();
      status = "signed-in"; emit();
      return { result: "signed-in", email };
    }
    return { result: "confirm-email", email };
  }

  async function resetPassword(email) {
    email = String(email || "").trim();
    if (!validEmail(email)) throw fail("Enter a valid email address.");
    await supabase.auth.recover(email);
    return { result: "sent" };
  }

  /** Can Lio Hub reach this environment's accounts server, and how is it set up? */
  async function connection() {
    try {
      const s = await supabase.auth.settings();
      return { reachable: true, signupOpen: !s?.disable_signup && s?.external?.email !== false, confirmEmail: !s?.mailer_autoconfirm };
    } catch (e) {
      return { reachable: e.code !== "network", error: e.code || "unknown" };
    }
  }

  async function restore() {
    let saved = null;
    try { saved = JSON.parse(storage?.getItem(SESSION_KEY(envId)) || "null"); } catch { /* damaged: ignore */ }
    if (!saved?.refresh_token || typeof saved.refresh_token !== "string") return snapshot();
    remember = true; status = "loading"; emit();
    try {
      accept(await supabase.auth.refresh(saved.refresh_token));
      await loadEntitlements();
      status = "signed-in";
    } catch {
      session = null; status = "signed-out"; remember = false; save();
    }
    emit();
    return snapshot();
  }

  async function reload() {
    if (!session) return snapshot();
    await loadEntitlements();
    emit();
    return snapshot();
  }

  async function signOut() {
    const t = session?.access_token;
    clearTimeout(refreshTimer);
    session = null; ent = { pro: false, keys: new Set(), products: [] }; status = "signed-out"; remember = false; save();
    emit();
    if (t) await supabase.auth.signOut(t);
  }

  return {
    signIn, signUp, resetPassword, connection, signOut, restore, reload, token, snapshot,
    proGuides: async () => supabase.proGuides(await token()),
    subscribe(fn) { listeners.add(fn); return () => listeners.delete(fn); },
    get grants() { return GRANTS; },
  };
}
