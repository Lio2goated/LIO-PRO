// Lio Macro Studio - data model and safety rules (pure functions, no screen code).
//
// SAME file format and SAME rules as the website's Macro Studio (public/assets/js/tool-macros.js),
// so profiles move freely between the website and Lio Hub. A test loads the website's own code
// and checks both give identical answers.
//
// Accessibility and productivity only: shortcuts must use Ctrl/Alt/Win, letters and Space can
// only be typed with a Text step, waits are 50 ms-10 s, a macro finishes within 30 s, at most
// 20 steps and 10 key presses. No repeats, turbo, rapid fire, recoil or game-key combos.

export const FORMAT = "lio-macro-studio";
export const VERSION = 1;
export const FREE_LIMIT = 3;
export const SAFE_SOLO = ["Enter", "Tab", "Escape", "Backspace", "Delete", "Home", "End", "PageUp", "PageDown", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Insert",
  "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12", "VolumeUp", "VolumeDown", "VolumeMute", "MediaPlayPause", "MediaTrackNext", "MediaTrackPrevious", "PrintScreen"];
export const MODS = ["Ctrl", "Alt", "Shift", "Win"];
export const NAMED_KEYS = [...SAFE_SOLO, "Space"];
export const OPEN = { calculator: "Calculator", notepad: "Notepad", explorer: "File Explorer", settings: "Windows Settings", taskmgr: "Task Manager", snipping: "Snipping Tool" };
export const CATEGORIES = { productivity: "Productivity", accessibility: "Accessibility", media: "Media" };
export const STEP_TYPES = { keys: "Press keys", text: "Type text", wait: "Wait", open: "Open app" };
export const PAD_BUTTONS = ["A / Cross", "B / Circle", "X / Square", "Y / Triangle", "LB / L1", "RB / R1", "LT / L2", "RT / R2", "View / Share", "Menu / Options", "Left stick press", "Right stick press", "D-pad up", "D-pad down", "D-pad left", "D-pad right", "Home / PS"];

export const uid = () => "m" + Date.now().toString(36) + Math.random().toString(36).slice(2, 6);

export function parseCombo(s) {
  // Reject empty tokens and repeated modifiers instead of silently normalizing malformed input
  // such as "Ctrl++A" or "Ctrl+Ctrl+A" into a valid shortcut.
  const raw = String(s || "").split("+");
  if (!raw.length || raw.some((x) => !x.trim())) return null;
  const parts = raw.map((x) => x.trim());
  const mods = parts.slice(0, -1), rawKey = parts[parts.length - 1], key = rawKey.length === 1 ? rawKey.toUpperCase() : rawKey;
  if (mods.some((m) => !MODS.includes(m)) || new Set(mods).size !== mods.length || ["ctrl", "control", "alt", "shift", "win", "meta", "os", "altgraph"].includes(key.toLowerCase())) return null;
  if (!/^([A-Z0-9]|F([1-9]|1[0-9]|2[0-4]))$/.test(key) && !NAMED_KEYS.includes(key)) return null;
  return { mods: MODS.filter((m) => mods.includes(m)), key };
}
export const comboText = (c) => (c ? [...c.mods, c.key.length === 1 ? c.key.toUpperCase() : c.key].join(" + ") : "");
export const comboValue = (c) => (c ? [...c.mods, c.key.length === 1 ? c.key.toUpperCase() : c.key].join("+") : "");

/** Keyboard event -> combo (same as the website's recorder). */
export function fromEvent(e) {
  // Ignore missing or malformed events instead of throwing from a keyboard listener.
  if (!e || typeof e !== "object" || typeof e.key !== "string" || !e.key) return null;
  // AltGraph is commonly reported as Ctrl+Alt; do not mistake a typed character for a shortcut.
  if ("getModifierState" in e) {
    if (typeof e.getModifierState !== "function") return null;
    try { if (e.getModifierState("AltGraph")) return null; }
    catch { return null; } // Fail closed if the event cannot report its modifier state.
  }
  const k = e.key === " " ? "Space" : e.key.length === 1 ? e.key.toUpperCase() : e.key;
  if (["Control", "Alt", "Shift", "Meta", "OS"].includes(k)) return null;
  const mods = []; if (e.ctrlKey) mods.push("Ctrl"); if (e.altKey) mods.push("Alt"); if (e.shiftKey) mods.push("Shift"); if (e.metaKey) mods.push("Win");
  return { mods, key: k };
}

export function validate(m, all = []) {
  const e = [];
  // Callers may pass untrusted or stale profile data; duplicate checks only use real lists.
  const existing = Array.isArray(all) ? all : [];
  if (!m || typeof m !== "object" || Array.isArray(m)) return ["This macro is invalid. Create a new macro and try again."];
  if (!m.name || !String(m.name).trim()) e.push("Give the macro a name.");
  if (!["accessibility", "productivity", "media"].includes(m.category)) e.push("Choose Accessibility, Productivity or Media.");
  if (m.trigger?.type === "keys") {
    const c = parseCombo(m.trigger.combo);
    if (!c) e.push("The shortcut isn't a valid key combination.");
    else if (!c.mods.some((x) => x === "Ctrl" || x === "Alt" || x === "Win")) e.push("Shortcuts must use Ctrl, Alt or Win, so they never take over normal typing or game keys.");
    else if (existing.some((o) => o && typeof o === "object" && o.id !== m.id && o.trigger?.type === "keys" && comboText(parseCombo(o.trigger.combo)) === comboText(c))) e.push("Another macro already uses this shortcut.");
  } else if (m.trigger?.type === "pad") {
    const b = m.trigger.buttons;
    if (!Array.isArray(b) || b.length < 2 || b.length > 3 || new Set(b).size !== b.length || b.some((x) => !(Number.isInteger(x) && x >= 0 && x <= 16))) e.push("Controller triggers must be a combination of 2–3 different buttons (one button alone is used by games).");
  } else e.push("Choose a keyboard shortcut or a controller button combination.");
  const steps = Array.isArray(m.steps) ? m.steps : [];
  if (m.steps != null && !Array.isArray(m.steps)) e.push("Macro steps must be a list.");
  if (!steps.length) e.push("Add at least one step.");
  if (steps.length > 20) e.push("Use 20 steps or fewer.");
  let duration = 0, keySteps = 0;
  steps.forEach((s, i) => {
    const n = `Step ${i + 1}: `;
    if (!s || typeof s !== "object" || Array.isArray(s)) { e.push(n + "step is invalid."); return; }
    if (s.type === "keys") {
      duration += 120;
      keySteps++;
      const c = parseCombo(s.combo);
      if (!c) e.push(n + "not a valid key combination.");
      else if (!c.mods.some((x) => x === "Ctrl" || x === "Alt" || x === "Win") && !SAFE_SOLO.includes(c.key)) e.push(n + `"${comboText(c)}" isn't allowed: letters, numbers and Space without Ctrl, Alt or Win are game keys. Use a Text step to type words.`);
    } else if (s.type === "text") { if (!s.text || String(s.text).length > 500) e.push(n + "text must be 1–500 characters."); duration += Math.min(3000, Math.max(200, String(s.text || "").length * 40)); }
    else if (s.type === "wait") { const ms = Number(s.ms); if (!(ms >= 50 && ms <= 10000)) e.push(n + "waits must be 50–10,000 ms."); duration += ms || 0; }
    else if (s.type === "open") { if (!OPEN[s.target]) e.push(n + "choose an app to open."); duration += 600; }
    else e.push(n + "unknown step type.");
  });
  if (keySteps > 10) e.push("Use 10 key presses or fewer per macro.");
  if (duration > 30000) e.push("The whole macro must finish within 30 seconds.");
  return e;
}

export function validateRemap(r) {
  const e = [];
  if (!r || typeof r !== "object" || Array.isArray(r)) return ["This remap is invalid. Delete it and create a new one."];
  if (r.kind === "key") {
    const a = parseCombo(r.from), b = parseCombo(r.to);
    if (!a || !b) e.push("Both keys must be valid.");
    else if (comboText(a) === comboText(b)) e.push("A key can't be remapped to itself.");
  } else if (r.kind === "pad") {
    if (!Number.isInteger(r.from) || r.from < 0 || r.from > 16 || !Number.isInteger(r.to) || r.to < 0 || r.to > 16) e.push("Choose both buttons.");
    else if (r.from === r.to) e.push("A button can't be remapped to itself.");
  } else e.push("Choose keyboard or controller.");
  return e;
}

/** Same cleaning as the website: trims sizes, drops unknown fields, and switches off any macro that breaks a rule. */
export function clean(d) {
  const macroIds = new Set();
  const remapIds = new Set();
  const uniqueId = (candidate, used) => {
    let id = typeof candidate === "string" && /^[\w-]{1,40}$/.test(candidate) ? candidate : uid();
    while (used.has(id)) id = uid();
    used.add(id);
    return id;
  };
  const ms = (Array.isArray(d?.macros) ? d.macros : []).slice(0, 200).map((m) => ({
    id: uniqueId(m?.id, macroIds), name: String(m?.name || "").slice(0, 40), category: m?.category, enabled: !!m?.enabled,
    trigger: m?.trigger?.type === "pad" ? { type: "pad", buttons: (Array.isArray(m.trigger.buttons) ? m.trigger.buttons : []).map(x => Number.isInteger(x) ? x : null).slice(0, 3) } : { type: "keys", combo: String(m?.trigger?.combo || "").slice(0, 40) },
    steps: (Array.isArray(m?.steps) ? m.steps : []).slice(0, 25).map((s) => strip({ type: String(s?.type || ""), combo: s?.combo != null ? String(s.combo).slice(0, 40) : undefined, text: s?.text != null ? String(s.text).slice(0, 600) : undefined, ms: s?.ms != null ? Number(s.ms) : undefined, target: s?.target != null ? String(s.target) : undefined })),
  }));
  const rs = (Array.isArray(d?.remaps) ? d.remaps : []).slice(0, 100).map((r) => ({ id: uniqueId(r?.id, remapIds), kind: r?.kind === "pad" ? "pad" : "key", from: r?.kind === "pad" ? r.from : String(r?.from || "").slice(0, 40), to: r?.kind === "pad" ? r.to : String(r?.to || "").slice(0, 40) }));
  ms.forEach((m) => { if (m.enabled && validate(m, ms).length) m.enabled = false; });
  return { name: String(d?.name || "Imported macros").slice(0, 40), macros: ms, remaps: rs.filter((r) => !validateRemap(r).length) };
}
const strip = (o) => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined));

export const blankProfile = (name = "My macros") => ({ name, macros: [], remaps: [] });
export const newMacro = (all = []) => ({ id: uid(), name: `Macro ${all.length + 1}`, category: "productivity", enabled: false, trigger: { type: "keys", combo: "" }, steps: [{ type: "keys", combo: "" }] });
export const newStep = (type) => (type === "wait" ? { type, ms: 200 } : type === "open" ? { type, target: "calculator" } : type === "text" ? { type, text: "" } : { type: "keys", combo: "" });

export const TEMPLATES = [
  { name: "Copy (one button)", category: "accessibility", trigger: { type: "keys", combo: "Ctrl+Alt+C" }, steps: [{ type: "keys", combo: "Ctrl+C" }] },
  { name: "Paste my email", category: "productivity", trigger: { type: "keys", combo: "Ctrl+Alt+E" }, steps: [{ type: "text", text: "me@example.com" }] },
  { name: "Open Calculator", category: "productivity", trigger: { type: "keys", combo: "Ctrl+Alt+K" }, steps: [{ type: "open", target: "calculator" }] },
  { name: "Mute / unmute", category: "accessibility", trigger: { type: "keys", combo: "Ctrl+Alt+M" }, steps: [{ type: "keys", combo: "VolumeMute" }] },
  { name: "Screenshot", category: "productivity", trigger: { type: "keys", combo: "Ctrl+Alt+S" }, steps: [{ type: "keys", combo: "Win+Shift+S" }] },
  { name: "Email sign-off", category: "productivity", trigger: { type: "keys", combo: "Ctrl+Alt+G" }, steps: [{ type: "text", text: "Thanks," }, { type: "keys", combo: "Enter" }, { type: "text", text: "Alex" }] },
];

// ---------- timeline ----------
/** How long each step takes on the timeline (ms). Waits are exact; other steps use short nominal times. */
export function stepDuration(s) {
  if (s.type === "wait") return Math.max(0, Number(s.ms) || 0);
  if (s.type === "text") return Math.min(3000, Math.max(200, String(s.text || "").length * 40));
  if (s.type === "open") return 600;
  return 120;
}
export function timeline(m) {
  let t = 0;
  return (m.steps || []).map((s, i) => { const d = stepDuration(s); const item = { index: i, step: s, start: t, duration: d }; t += d; return item; });
}
export const totalDuration = (m) => (m.steps || []).reduce((a, s) => a + stepDuration(s), 0);

export function describeStep(s) {
  if (s.type === "keys") return `Press ${comboText(parseCombo(s.combo)) || s.combo || "(no keys yet)"}`;
  if (s.type === "text") { const t = String(s.text || ""); return t ? `Type “${t.slice(0, 40)}${t.length > 40 ? "…" : ""}”` : "Type (no text yet)"; }
  if (s.type === "wait") return `Wait ${Number(s.ms) || 0} ms`;
  if (s.type === "open") return `Open ${OPEN[s.target] || "?"}`;
  return "Unknown step";
}
export const describeTrigger = (t) => (t?.type === "pad" ? (t.buttons || []).map((b) => PAD_BUTTONS[b] || "?").join(" + ") || "(no buttons yet)" : comboText(parseCombo(t?.combo)) || "(no shortcut yet)");

/** Reorders a list without mutating it. */
export function move(list, from, to) {
  if (from === to || from < 0 || to < 0 || from >= list.length || to >= list.length) return list.slice();
  const out = list.slice(); const [x] = out.splice(from, 1); out.splice(to, 0, x); return out;
}

// ---------- files ----------
export const exportText = (profile) => JSON.stringify({ format: FORMAT, version: VERSION, profile: clean(profile) }, null, 1);

export function importText(text) {
  if (typeof text !== "string" || text.length > 1_000_000) return { ok: false, error: "That file is too large to be a Lio Macro Studio export." };
  let d; try { d = JSON.parse(text.replace(/^\uFEFF/, "")); } catch { return { ok: false, error: "That file isn't a Lio Macro Studio export." }; }
  if (!d || d.format !== FORMAT) return { ok: false, error: "That file isn't a Lio Macro Studio export." };
  if (Object.prototype.hasOwnProperty.call(d, "version")) {
    if (!Number.isInteger(d.version) || d.version < 1) return { ok: false, error: "That file has an unsupported version." };
    if (d.version > VERSION) return { ok: false, error: "That file was made by a newer version of Lio Macro Studio. Update Lio Hub to open it." };
  }
  const c = clean(d.profile);
  const bad = c.macros.filter((m) => validate(m, c.macros).length).length;
  return { ok: true, profile: c, disabled: bad };
}

export const safeFileName = (name) => (String(name || "macros").replace(/[^\w .-]+/g, "").replace(/^[.\s]+|[.\s]+$/g, "").slice(0, 40) || "macros") + ".lio-macros.json";
