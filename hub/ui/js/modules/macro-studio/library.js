// The macro library: several named profiles, saved on this computer only.
// Free (no Lio Macro Studio / Pro): 1 profile, up to 3 macros, no import/export - same as the
// website's free preview. Full version (owns Lio Macro Studio, or Pro): unlimited.
import { clean, blankProfile, FREE_LIMIT } from "./model.js";

export const KEY = "lio-hub:macros:v1";
export const MAX_PROFILES = 50;

export function sanitizeLibrary(raw) {
  const profiles = (Array.isArray(raw?.profiles) ? raw.profiles : []).slice(0, MAX_PROFILES).map((p) => clean(p));
  if (!profiles.length) profiles.push(blankProfile());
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
export const macroCount = (lib) => lib.profiles.reduce((n, p) => n + p.macros.length, 0);
export const canAddMacro = (lib, lim) => (lim.full ? lib.profiles[lib.active].macros.length < lim.maxMacros : macroCount(lib) < lim.maxMacros);
export const canAddProfile = (lib, lim) => lib.profiles.length < lim.maxProfiles;
