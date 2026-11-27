// The macro library: several named profiles, saved on this computer only.
// Free (no Lio Macro Studio / Pro): 1 profile, up to 3 macros, no import/export - same as the
// website's free preview. Full version (owns Lio Macro Studio, or Pro): up to 200 macros per profile.
import { clean, blankProfile, FREE_LIMIT } from "./model.js";

export const KEY = "lio-hub:macros:v1";
export const MAX_PROFILES = 50;

// Accessing localStorage itself can throw in restricted browser contexts (for example,
// when storage is disabled by the user or the webview policy). Keep the editor usable.
export function getStorage(root = globalThis) {
  try {
    const storage = root?.localStorage;
    return storage && typeof storage.getItem === "function" && typeof storage.setItem === "function" ? storage : null;
  } catch {
    return null;
  }
}

export function sanitizeLibrary(raw) {
  const profiles = (Array.isArray(raw?.profiles) ? raw.profiles : []).slice(0, MAX_PROFILES).map((p) => clean(p));
  if (!profiles.length) profiles.push(blankProfile());
  // Damaged or older saved libraries can contain duplicate/blank profile names.
  // Give each profile a stable, readable unique name without changing its contents.
  const usedNames = new Set();
  profiles.forEach((profile) => {
    const base = String(profile.name || "My macros").replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim().slice(0, 40) || "My macros";
    let name = base, suffix = 2;
    while (usedNames.has(name.toLowerCase())) name = `${base.slice(0, 40 - ` (${suffix})`.length)} (${suffix++})`;
    profile.name = name;
    usedNames.add(name.toLowerCase());
  });
  const active = Number.isInteger(raw?.active) && raw.active >= 0 && raw.active < profiles.length ? raw.active : 0;
  return { profiles, active };
}

export function loadLibrary(storage) {
  try { return sanitizeLibrary(JSON.parse(storage?.getItem(KEY) || "null")); } catch { return sanitizeLibrary(null); }
}

export function saveLibrary(storage, lib) {
  if (!storage || typeof storage.setItem !== "function") return false;
  try { storage.setItem(KEY, JSON.stringify(sanitizeLibrary(lib))); return true; } catch { return false; }
}

/** What this account may do (decided from the same entitlements as the website). */
export function limits(full) {
  return full
    ? { full: true, maxMacros: 200, maxProfiles: MAX_PROFILES, importExport: true }
    : { full: false, maxMacros: FREE_LIMIT, maxProfiles: 1, importExport: false };
}
export const macroCount = (lib) => Array.isArray(lib?.profiles)
  ? lib.profiles.reduce((n, p) => n + (Array.isArray(p?.macros) ? p.macros.length : 0), 0)
  : 0;
export const canAddMacro = (lib, lim) => {
  const profiles = Array.isArray(lib?.profiles) ? lib.profiles : [];
  const active = Number.isInteger(lib?.active) ? profiles[lib.active] : null;
  if (!active || !Array.isArray(active.macros) || !lim) return false;
  return lim.full
    ? active.macros.length < lim.maxMacros
    : macroCount(lib) < lim.maxMacros;
};
export const canAddProfile = (lib, lim) =>
  Array.isArray(lib?.profiles) && !!lim && lib.profiles.length < lim.maxProfiles;


/** Return a readable profile name that is unique without regard to letter case. */
export function uniqueProfileName(profiles, requested) {
  const base = String(requested || "New profile").replace(/[\\u0000-\\u001f\\u007f]/g, " ").replace(/\\s+/g, " ").trim().slice(0, 40) || "New profile";
  const used = new Set((Array.isArray(profiles) ? profiles : []).map((p) => String(p?.name || "").toLowerCase()));
  if (!used.has(base.toLowerCase())) return base;
  for (let suffix = 2; suffix < 10000; suffix++) {
    const ending = ` (${suffix})`;
    const candidate = base.slice(0, 40 - ending.length) + ending;
    if (!used.has(candidate.toLowerCase())) return candidate;
  }
  return `Profile ${Date.now()}`.slice(0, 40);
}
