// Hub preferences, kept on this computer only (the window's local storage).
// Every value is checked against its allowed type, so a damaged or edited file
// can't break the hub - bad values fall back to the defaults.

const KEY = "lio-hub:settings:v1";

export const DEFAULTS = Object.freeze({
  startPage: "home",
  reduceMotion: false,
  compactSidebar: false,
});

export function sanitize(raw, moduleIds = []) {
  const s = { ...DEFAULTS };
  if (!raw || typeof raw !== "object") return s;
  if (typeof raw.startPage === "string" && (moduleIds.length === 0 || moduleIds.includes(raw.startPage))) s.startPage = raw.startPage;
  if (typeof raw.reduceMotion === "boolean") s.reduceMotion = raw.reduceMotion;
  if (typeof raw.compactSidebar === "boolean") s.compactSidebar = raw.compactSidebar;
  return s;
}

export function createStore(storage, moduleIds = []) {
  const read = () => {
    try { return sanitize(JSON.parse(storage?.getItem(KEY) || "null"), moduleIds); } catch { return { ...DEFAULTS }; }
  };
  let current = read();
  const listeners = new Set();
  return {
    get: () => ({ ...current }),
    set(patch) {
      current = sanitize({ ...current, ...patch }, moduleIds);
      try { storage?.setItem(KEY, JSON.stringify(current)); } catch { /* storage unavailable: keep in memory */ }
      listeners.forEach((fn) => fn({ ...current }));
      return { ...current };
    },
    reset() {
      try { storage?.removeItem(KEY); } catch { /* ignore */ }
      current = { ...DEFAULTS };
      listeners.forEach((fn) => fn({ ...current }));
      return { ...current };
    },
    subscribe(fn) { listeners.add(fn); return () => listeners.delete(fn); },
  };
}
