/* =========================================================
   LIO TWEAKS — Lio Macro Studio (#/macros)
   Design accessibility and productivity macros, keyboard shortcuts and
   controller button remaps; test them safely in the page; check where they
   can run; save, import and export. Browsers can't press keys in other apps,
   so the website never runs macros on your PC or console.
   Rules: no mouse automation, no repeats/turbo, no game-key combos, nothing
   "undetectable". Free preview: 3 macros. Full version: unlimited, import/export.
   ========================================================= */
(function (LT) {
  const { $, esc } = LT;
  const KEY = "lt_macro_studio";
  const FREE_LIMIT = 3;
  const M = LT.macros = { tab: "macros", editing: null, testing: null };
  const full = () => !!M.fullApi;   // set only when the server sent the full version (see tool-full.js)
  M.registerFull = (api) => { M.fullApi = api; };
  const uid = () => "m" + Date.now().toString(36) + Math.random().toString(36).slice(2, 6);

  // Keys a step may press WITHOUT a modifier (navigation/editing/media only — no letters, so no game movement combos)
  const SAFE_SOLO = ["Enter", "Tab", "Escape", "Backspace", "Delete", "Home", "End", "PageUp", "PageDown", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Insert",
    "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12", "VolumeUp", "VolumeDown", "VolumeMute", "MediaPlayPause", "MediaTrackNext", "MediaTrackPrevious", "PrintScreen"];
  const MODS = ["Ctrl", "Alt", "Shift", "Win"];
  const NAMED_KEYS = [...SAFE_SOLO, "Space"];
  const OPEN = { calculator: "Calculator", notepad: "Notepad", explorer: "File Explorer", settings: "Windows Settings", taskmgr: "Task Manager", snipping: "Snipping Tool" };

  M.parseCombo = (s) => {
    const raw = String(s || "").split("+");
    if (!raw.length || raw.some(x => !x.trim())) return null;
    const parts = raw.map(x => x.trim());
    const mods = parts.slice(0, -1), rawKey = parts[parts.length - 1], key = rawKey.length === 1 ? rawKey.toUpperCase() : rawKey;
    if (mods.some(m => !MODS.includes(m)) || new Set(mods).size !== mods.length || ["ctrl", "control", "alt", "shift", "win", "meta", "os", "altgraph"].includes(key.toLowerCase())) return null;
    if (!/^([A-Z0-9]|F([1-9]|1[0-9]|2[0-4]))$/.test(key) && !NAMED_KEYS.includes(key)) return null;
    return { mods: MODS.filter(m => mods.includes(m)), key };
  };
  M.comboText = (c) => c ? [...c.mods, c.key.length === 1 ? c.key.toUpperCase() : c.key].join(" + ") : "";
  M.fromEvent = (e) => {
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
  };

  M.templates = () => [
    { name: "Copy (one button)", category: "accessibility", trigger: { type: "keys", combo: "Ctrl+Alt+C" }, steps: [{ type: "keys", combo: "Ctrl+C" }] },
    { name: "Paste my email", category: "productivity", trigger: { type: "keys", combo: "Ctrl+Alt+E" }, steps: [{ type: "text", text: "me@example.com" }] },
    { name: "Open Calculator", category: "productivity", trigger: { type: "keys", combo: "Ctrl+Alt+K" }, steps: [{ type: "open", target: "calculator" }] },
    { name: "Mute / unmute", category: "accessibility", trigger: { type: "keys", combo: "Ctrl+Alt+M" }, steps: [{ type: "keys", combo: "VolumeMute" }] },
    { name: "Screenshot", category: "productivity", trigger: { type: "keys", combo: "Ctrl+Alt+S" }, steps: [{ type: "keys", combo: "Win+Shift+S" }] },
    { name: "Undo (controller Home + Select)", category: "accessibility", trigger: { type: "pad", buttons: [16, 8] }, steps: [{ type: "keys", combo: "Ctrl+Z" }] }
  ];

  /* ---------- validation: the safety rules ---------- */
  M.validate = (m, all = []) => {
    const e = [];
    // Callers may pass untrusted or stale profile data; duplicate checks only use real lists.
    const existing = Array.isArray(all) ? all : [];
    if (!m || typeof m !== "object" || Array.isArray(m)) return ["This macro is invalid. Create a new macro and try again."];
    if (!m.name || !String(m.name).trim()) e.push("Give the macro a name.");
    if (!["accessibility", "productivity", "media"].includes(m.category)) e.push("Choose Accessibility, Productivity or Media.");
    if (m.trigger?.type === "keys") {
      const c = M.parseCombo(m.trigger.combo);
      if (!c) e.push("The shortcut isn't a valid key combination.");
      else if (!c.mods.some(x => x === "Ctrl" || x === "Alt" || x === "Win")) e.push("Shortcuts must use Ctrl, Alt or Win, so they never take over normal typing or game keys.");
      else if (existing.some(o => o && typeof o === "object" && o.id !== m.id && o.trigger?.type === "keys" && M.comboText(M.parseCombo(o.trigger.combo)) === M.comboText(c))) e.push("Another macro already uses this shortcut.");
    } else if (m.trigger?.type === "pad") {
      const b = m.trigger.buttons;
      if (!Array.isArray(b) || b.length < 2 || b.length > 3 || new Set(b).size !== b.length || b.some(x => !(Number.isInteger(x) && x >= 0 && x <= 16))) e.push("Controller triggers must be a combination of 2–3 different buttons (one button alone is used by games).");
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
        const c = M.parseCombo(s.combo);
        if (!c) e.push(n + "not a valid key combination.");
        else if (!c.mods.some(x => x === "Ctrl" || x === "Alt" || x === "Win") && !SAFE_SOLO.includes(c.key)) e.push(n + `"${M.comboText(c)}" isn't allowed: letters, numbers and Space without Ctrl, Alt or Win are game keys. Use a Text step to type words.`);
      } else if (s.type === "text") { if (!s.text || String(s.text).length > 500) e.push(n + "text must be 1–500 characters."); duration += Math.min(3000, Math.max(200, String(s.text || "").length * 40)); }
      else if (s.type === "wait") { const ms = Number(s.ms); if (!(ms >= 50 && ms <= 10000)) e.push(n + "waits must be 50–10,000 ms."); duration += ms || 0; }
      else if (s.type === "open") { if (!OPEN[s.target]) e.push(n + "choose an app to open."); duration += 600; }
      else e.push(n + "unknown step type.");
    });
    if (keySteps > 10) e.push("Use 10 key presses or fewer per macro.");
    if (duration > 30000) e.push("The whole macro must finish within 30 seconds.");
    return e;
  };
  M.validateRemap = (r) => {
    const e = [];
    if (!r || typeof r !== "object" || Array.isArray(r)) return ["This remap is invalid. Delete it and create a new one."];
    if (r.kind === "key") {
      const a = M.parseCombo(r.from), b = M.parseCombo(r.to);
      if (!a || !b) e.push("Both keys must be valid.");
      else if (M.comboText(a) === M.comboText(b)) e.push("A key can't be remapped to itself.");
    } else if (r.kind === "pad") {
      if (!Number.isInteger(r.from) || r.from < 0 || r.from > 16 || !Number.isInteger(r.to) || r.to < 0 || r.to > 16) e.push("Choose both buttons.");
      else if (r.from === r.to) e.push("A button can't be remapped to itself.");
    } else e.push("Choose keyboard or controller.");
    return e;
  };

  /* ---------- storage ---------- */
  M.blank = () => ({ name: "My macros", macros: [], remaps: [] });
  M.load = () => { try { const v = JSON.parse(localStorage.getItem(KEY) || "null"); return v && Array.isArray(v.macros) ? v : M.blank(); } catch (e) { return M.blank(); } };
  M.save = (d) => { try { localStorage.setItem(KEY, JSON.stringify(d)); return true; } catch (e) { return false; } };
  M.clean = (d) => {
    const macroIds = new Set(), remapIds = new Set();
    const uniqueId = (candidate, used) => { let id = typeof candidate === "string" && /^[\w-]{1,40}$/.test(candidate) ? candidate : uid(); while (used.has(id)) id = uid(); used.add(id); return id; };
    const ms = (Array.isArray(d?.macros) ? d.macros : []).slice(0, 200).map(m => ({ id: uniqueId(m?.id, macroIds), name: String(m?.name || "").slice(0, 40), category: m?.category, enabled: !!m?.enabled,
      trigger: m?.trigger?.type === "pad" ? { type: "pad", buttons: (Array.isArray(m.trigger.buttons) ? m.trigger.buttons : []).map(x => Number.isInteger(x) ? x : null).slice(0, 3) } : { type: "keys", combo: String(m?.trigger?.combo || "").slice(0, 40) },
      steps: (Array.isArray(m?.steps) ? m.steps : []).slice(0, 25).map(s => ({ type: String(s?.type || ""), combo: s?.combo != null ? String(s.combo).slice(0, 40) : undefined, text: s?.text != null ? String(s.text).slice(0, 600) : undefined, ms: s?.ms != null ? Number(s.ms) : undefined, target: s?.target != null ? String(s.target) : undefined })) }));
    const rs = (Array.isArray(d?.remaps) ? d.remaps : []).slice(0, 100).map(r => ({ id: uniqueId(r?.id, remapIds), kind: r?.kind === "pad" ? "pad" : "key", from: r?.kind === "pad" ? r.from : String(r?.from || "").slice(0, 40), to: r?.kind === "pad" ? r.to : String(r?.to || "").slice(0, 40) }));
    // A macro is only kept switched on if it passes every rule
    ms.forEach(m => { if (m.enabled && M.validate(m, ms).length) m.enabled = false; });
    return { name: String(d?.name || "Imported macros").slice(0, 40), macros: ms, remaps: rs.filter(r => !M.validateRemap(r).length) };
  };
  /* ---------- describing steps ---------- */
  const stepText = (s) => s.type === "keys" ? `Press ${M.comboText(M.parseCombo(s.combo)) || s.combo}` : s.type === "text" ? `Type “${String(s.text).slice(0, 40)}${String(s.text).length > 40 ? "…" : ""}”` : s.type === "wait" ? `Wait ${s.ms} ms` : s.type === "open" ? `Open ${OPEN[s.target] || "?"}` : "?";
  const trigText = (t) => t?.type === "pad" ? (t.buttons || []).map(b => LT.pad.BUTTONS[b] || "?").join(" + ") : (M.comboText(M.parseCombo(t?.combo)) || "—");
  // Where can it actually run?
  M.whereItRuns = (m) => {
    const out = [];
    const simple = m.steps.length === 1 && m.trigger.type === "keys";
    if (simple && m.steps[0].type === "keys") out.push(["Windows — Microsoft PowerToys Keyboard Manager", "Yes: remap this shortcut to the shortcut in step 1."]);
    else if (simple && m.steps[0].type === "open") out.push(["Windows — Lio Tweaks Control Center (Ultimate) or PowerToys", "Yes: a shortcut that opens an app."]);
    else out.push(["Windows", "Needs a macro app that runs multi-step macros. Lio Tweaks doesn't include one yet (planned: Controller Macro Elite Edition)."]);
    if (m.trigger.type === "pad") out.push(["Controller combinations on PC", "Needs Steam Input or a controller app. Not run by the website."]);
    out.push(["PS5 / Xbox", "Not supported: consoles don't allow system-wide macros. Button remapping is available in console accessibility settings."]);
    out.push(["Chromebook / Mac", "Limited: use the system's keyboard shortcut settings for simple shortcuts."]);
    return out;
  };

  /* ---------- page ---------- */
  let data = null;
  function render() {
    const root = $("#mcRoot"); if (!root) return;
    data = data || M.load();
    const isFull = full();
    root.innerHTML = `
      <div class="notice">${LT.toolFull.notice("macro", "Unlimited macros, import and export.", `Up to ${FREE_LIMIT} macros. The full version adds unlimited macros, import and export.`)}
        Browsers can't press keys in other apps, so <b>the website never runs macros</b> — it designs, tests and exports them. Accessibility and productivity only: no mouse automation, repeats, rapid fire or game-key combos.</div>
      <div class="ps5-tabs" role="tablist">${[["macros", "Macros"], ["remaps", "Button & key remaps"], ["devices", "Devices & compatibility"], ["profiles", "Save & import"]].map(([k, n]) => `<button type="button" class="ps5-tab${M.tab === k ? " active" : ""}" role="tab" aria-selected="${M.tab === k}" data-mctab="${k}">${n}</button>`).join("")}</div>
      <div id="mcPanel"></div>`;
    root.querySelectorAll("[data-mctab]").forEach(b => b.addEventListener("click", () => { M.tab = b.dataset.mctab; M.editing = null; stopTest(); render(); }));
    LT.toolFull.bind(root, "macro", render);
    ({ macros: panelMacros, remaps: panelRemaps, devices: panelDevices, profiles: panelProfiles })[M.tab]();
  }
  function persist() { if (!M.save(data)) LT.toast("This browser blocked saving (private mode or storage full).", "err"); }

  function panelMacros() {
    const el = $("#mcPanel");
    if (M.editing) { editor(); return; }
    el.innerHTML = `<div class="btn-row" style="margin-top:0"><button type="button" class="btn" id="mcNew">+ New macro</button>
        <select id="mcTpl" aria-label="Start from a template"><option value="">Start from a template…</option>${M.templates().map((t, i) => `<option value="${i}">${esc(t.name)}</option>`).join("")}</select></div>
      <p class="msg" id="mcMsg"></p>
      <div class="mc-list" id="mcList">${data.macros.length ? data.macros.map(m => { const errs = M.validate(m, data.macros); return `<div class="mc-item${m.enabled ? " on" : ""}" data-mid="${esc(m.id)}">
        <div class="mc-main"><b>${esc(m.name)}</b> <span class="oc-area">${esc(m.category)}</span>${errs.length ? '<span class="oc-tag bad">Needs fixing</span>' : ""}
          <div class="small muted">${esc(trigText(m.trigger))} → ${m.steps.map(s => esc(stepText(s))).join(" · ")}</div></div>
        <label class="oc-check mc-toggle"><input type="checkbox" data-mc="toggle" ${m.enabled ? "checked" : ""}> On</label>
        <div class="btn-row"><button type="button" class="btn small" data-mc="test">Test</button><button type="button" class="btn small ghost" data-mc="edit">Edit</button><button type="button" class="btn small ghost" data-mc="dup">Duplicate</button><button type="button" class="btn small ghost" data-mc="del">Delete</button></div></div>`; }).join("") : '<div class="empty">No macros yet. Create one or start from a template.</div>'}</div>
      <div id="mcTest"></div>`;
    $("#mcNew").addEventListener("click", () => startEdit({ id: uid(), name: "", category: "productivity", enabled: false, trigger: { type: "keys", combo: "Ctrl+Alt+" }, steps: [{ type: "keys", combo: "" }] }));
    $("#mcTpl").addEventListener("change", (e) => { if (e.target.value === "") return; const t = M.templates()[+e.target.value]; startEdit({ ...JSON.parse(JSON.stringify(t)), id: uid(), enabled: false }); });
    $("#mcList").addEventListener("click", (e) => {
      const b = e.target.closest("[data-mc]"); if (!b) return;
      const id = b.closest("[data-mid]").dataset.mid, m = data.macros.find(x => x.id === id); if (!m) return;
      if (b.dataset.mc === "toggle") {
        const errs = M.validate(m, data.macros);
        if (b.checked && errs.length) { b.checked = false; LT.msg("#mcMsg", `"${m.name}" can't be switched on: ${errs[0]}`, "err"); return; }
        m.enabled = b.checked; persist(); b.closest(".mc-item").classList.toggle("on", m.enabled);
      }
      if (b.dataset.mc === "edit") startEdit(JSON.parse(JSON.stringify(m)));
      if (b.dataset.mc === "dup") { if (!canAdd()) return; const c = JSON.parse(JSON.stringify(m)); c.id = uid(); c.name = (m.name + " copy").slice(0, 40); c.enabled = false; if (c.trigger.type === "keys") c.trigger.combo = ""; data.macros.push(c); persist(); render(); }
      if (b.dataset.mc === "del") { if (!window.confirm(`Delete the macro "${m.name}"?`)) return; data.macros = data.macros.filter(x => x.id !== id); persist(); render(); }
      if (b.dataset.mc === "test") startTest(m);
    });
  }
  function canAdd() {
    if (full() || data.macros.length < FREE_LIMIT) return true;
    LT.msg("#mcMsg", `The free preview holds ${FREE_LIMIT} macros. Delete one, or get the full version for unlimited macros.`, "err"); return false;
  }
  function startEdit(m) {
    if (!data.macros.some(x => x.id === m.id) && !canAdd()) return;
    M.editing = m; render();
  }
  function editor() {
    const m = M.editing, el = $("#mcPanel");
    const stepRow = (s, i) => `<div class="mc-step" data-si="${i}"><select data-f="type" aria-label="Step ${i + 1} type">${[["keys", "Press keys"], ["text", "Type text"], ["wait", "Wait"], ["open", "Open app"]].map(([v, n]) => `<option value="${v}"${s.type === v ? " selected" : ""}>${n}</option>`).join("")}</select>
      ${s.type === "keys" ? `<input data-f="combo" placeholder="e.g. Ctrl+C or Enter" value="${esc(s.combo || "")}" aria-label="Keys for step ${i + 1}"><button type="button" class="btn small ghost" data-rec="${i}">Record</button>`
        : s.type === "text" ? `<input data-f="text" maxlength="500" placeholder="Text to type" value="${esc(s.text || "")}" aria-label="Text for step ${i + 1}">`
        : s.type === "wait" ? `<input data-f="ms" type="number" min="50" max="10000" step="50" value="${esc(s.ms ?? 200)}" aria-label="Milliseconds for step ${i + 1}"><span class="small muted">ms</span>`
        : `<select data-f="target" aria-label="App for step ${i + 1}">${Object.entries(OPEN).map(([v, n]) => `<option value="${v}"${s.target === v ? " selected" : ""}>${n}</option>`).join("")}</select>`}
      <button type="button" class="btn small ghost" data-del="${i}" aria-label="Remove step ${i + 1}">✕</button></div>`;
    el.innerHTML = `<div class="card"><h3>${data.macros.some(x => x.id === m.id) ? "Edit macro" : "New macro"}</h3>
      <div class="field-row"><div><label for="mcName">Name</label><input id="mcName" maxlength="40" value="${esc(m.name)}"></div>
        <div><label for="mcCat">Type</label><select id="mcCat">${[["accessibility", "Accessibility"], ["productivity", "Productivity"], ["media", "Media"]].map(([v, n]) => `<option value="${v}"${m.category === v ? " selected" : ""}>${n}</option>`).join("")}</select></div></div>
      <label>Trigger</label><div class="seg"><label><input type="radio" name="mcTrig" value="keys"${m.trigger.type === "keys" ? " checked" : ""}><span>Keyboard shortcut</span></label><label><input type="radio" name="mcTrig" value="pad"${m.trigger.type === "pad" ? " checked" : ""}><span>Controller buttons</span></label></div>
      ${m.trigger.type === "keys" ? `<div class="mc-step"><input id="mcCombo" value="${esc(m.trigger.combo || "")}" placeholder="e.g. Ctrl+Alt+K" aria-label="Shortcut"><button type="button" class="btn small ghost" data-rec="trigger">Record</button></div>`
        : `<div class="mc-pads">${LT.pad.BUTTONS.map((n, i) => `<label class="oc-check"><input type="checkbox" data-padb="${i}"${(m.trigger.buttons || []).includes(i) ? " checked" : ""}> ${esc(n)}</label>`).join("")}</div>`}
      <label>Steps</label><div id="mcSteps">${m.steps.map(stepRow).join("")}</div>
      <div class="btn-row"><button type="button" class="btn small ghost" id="mcAddStep">+ Add step</button></div>
      <ul class="mc-errors" id="mcErrs"></ul>
      <div class="btn-row"><button type="button" class="btn" id="mcSave">Save macro</button><button type="button" class="btn ghost" id="mcCancel">Cancel</button></div>
      <p class="small muted">Rules: shortcuts use Ctrl, Alt or Win; controller triggers are 2–3 button combinations; letters and Space can only be typed with a Text step; 50 ms minimum waits; no repeats, mouse or game-key combos.</p></div>`;
    const sync = () => { const errs = M.validate(m, data.macros); $("#mcErrs").innerHTML = errs.map(x => `<li>${esc(x)}</li>`).join(""); return errs; };
    $("#mcName").addEventListener("input", (e) => { m.name = e.target.value; sync(); });
    $("#mcCat").addEventListener("change", (e) => { m.category = e.target.value; sync(); });
    el.querySelectorAll('[name="mcTrig"]').forEach(r => r.addEventListener("change", () => { m.trigger = r.value === "pad" ? { type: "pad", buttons: [] } : { type: "keys", combo: "" }; editor(); }));
    const combo = $("#mcCombo"); if (combo) combo.addEventListener("input", (e) => { m.trigger.combo = e.target.value; sync(); });
    el.querySelectorAll("[data-padb]").forEach(c => c.addEventListener("change", () => { const b = +c.dataset.padb; m.trigger.buttons = c.checked ? [...new Set([...(m.trigger.buttons || []), b])] : (m.trigger.buttons || []).filter(x => x !== b); sync(); }));
    $("#mcSteps").addEventListener("input", (e) => { const row = e.target.closest("[data-si]"); if (!row) return; const s = m.steps[+row.dataset.si], f = e.target.dataset.f; if (f && f !== "type") s[f] = f === "ms" ? Number(e.target.value) : e.target.value; sync(); });
    $("#mcSteps").addEventListener("change", (e) => { const row = e.target.closest("[data-si]"); if (!row || e.target.dataset.f !== "type") return; m.steps[+row.dataset.si] = { type: e.target.value, ...(e.target.value === "wait" ? { ms: 200 } : e.target.value === "open" ? { target: "calculator" } : {}) }; editor(); });
    $("#mcSteps").addEventListener("click", (e) => { const d = e.target.closest("[data-del]"); if (d) { m.steps.splice(+d.dataset.del, 1); editor(); } });
    el.querySelectorAll("[data-rec]").forEach(b => b.addEventListener("click", () => record(b, (c) => { if (b.dataset.rec === "trigger") m.trigger.combo = M.comboText(c).replace(/ \+ /g, "+"); else m.steps[+b.dataset.rec].combo = M.comboText(c).replace(/ \+ /g, "+"); editor(); })));
    $("#mcAddStep").addEventListener("click", () => { if (m.steps.length >= 20) return; m.steps.push({ type: "keys", combo: "" }); editor(); });
    $("#mcCancel").addEventListener("click", () => { M.editing = null; render(); });
    $("#mcSave").addEventListener("click", () => {
      const errs = sync(); if (errs.length) { LT.toast("Fix the items in red first.", "err"); return; }
      const i = data.macros.findIndex(x => x.id === m.id);
      if (i >= 0) data.macros[i] = m; else data.macros.push(m);
      persist(); M.editing = null; LT.toast(`Saved "${m.name}". Switch it on in the list when you're ready.`); render();
    });
    sync();
  }
  function record(btn, done) {
    LT.busy(btn, true, "Press keys…");
    const h = (e) => { const c = M.fromEvent(e); if (!c) return; e.preventDefault(); e.stopPropagation(); window.removeEventListener("keydown", h, true); LT.busy(btn, false); done(c); };
    window.addEventListener("keydown", h, true);
    setTimeout(() => { window.removeEventListener("keydown", h, true); LT.busy(btn, false); }, 6000);
  }

  /* ---------- safe test: simulates the macro in the page, sends nothing ---------- */
  function stopTest() { if (M.testing) { M.testing.stop(); M.testing = null; } }
  function startTest(m) {
    stopTest();
    const box = $("#mcTest"), errs = M.validate(m, data.macros);
    if (errs.length) { box.innerHTML = `<div class="result-block warn"><h4>Can't test yet</h4><p>${esc(errs[0])}</p></div>`; return; }
    box.innerHTML = `<div class="card mc-testbox"><h3>Testing “${esc(m.name)}”</h3><p class="muted">Use the trigger now: <b>${esc(trigText(m.trigger))}</b>. This is a safe preview — nothing is sent to other apps.</p><ol class="mc-log" id="mcLog"></ol><button type="button" class="btn small ghost" id="mcStop">Stop test</button></div>`;
    const log = (t) => { const li = document.createElement("li"); li.textContent = t; $("#mcLog")?.appendChild(li); };
    const run = async () => { log(`Trigger detected: ${trigText(m.trigger)}`); for (const s of m.steps) { if (s.type === "wait") await new Promise(r => setTimeout(r, Math.min(s.ms, 3000))); { const t = stepText(s); log(`Would ${t.charAt(0).toLowerCase()}${t.slice(1)}`); } } log("Done (preview only)."); };
    const want = m.trigger.type === "keys" ? M.comboText(M.parseCombo(m.trigger.combo)) : null;
    const onKey = (e) => { const c = M.fromEvent(e); if (c && M.comboText(c) === want) { e.preventDefault(); run(); } };
    let held = false;
    const stopPad = m.trigger.type === "pad" ? LT.pad.watch((p) => { if (!p) return; const all = m.trigger.buttons.every(b => p.buttons[b]?.pressed); if (all && !held) run(); held = all; }) : () => {};
    if (want) window.addEventListener("keydown", onKey, true);
    M.testing = { stop: () => { window.removeEventListener("keydown", onKey, true); stopPad(); }, run };
    $("#mcStop").addEventListener("click", () => { stopTest(); box.innerHTML = ""; });
  }

  function panelRemaps() {
    const el = $("#mcPanel");
    el.innerHTML = `<div class="oc-two"><div class="card"><h3>Add a remap</h3>
        <div class="seg"><label><input type="radio" name="rmKind" value="key" checked><span>Keyboard key</span></label><label><input type="radio" name="rmKind" value="pad"><span>Controller button</span></label></div>
        <div id="rmFields"></div><div class="btn-row"><button type="button" class="btn" id="rmAdd">Add remap</button></div><p class="msg" id="rmMsg"></p></div>
      <div class="card"><h3>Your remaps</h3><div class="profile-list" id="rmList">${data.remaps.length ? data.remaps.map(r => `<div class="profile-item" data-rid="${esc(r.id)}"><div><div class="p-name">${r.kind === "pad" ? esc(LT.pad.BUTTONS[r.from]) + " → " + esc(LT.pad.BUTTONS[r.to]) : esc(r.from) + " → " + esc(r.to)}</div><div class="p-meta">${r.kind === "pad" ? "Controller" : "Keyboard"}</div></div><button type="button" class="btn small ghost" data-rm="del">Delete</button></div>`).join("") : '<p class="muted small">No remaps yet.</p>'}</div></div></div>
      <div class="card" id="rmHow"></div>`;
    const fields = (kind) => { $("#rmFields").innerHTML = kind === "pad"
      ? `<label for="rmFrom">Button</label><select id="rmFrom">${LT.pad.BUTTONS.map((n, i) => `<option value="${i}">${esc(n)}</option>`).join("")}</select><label for="rmTo">Acts as</label><select id="rmTo">${LT.pad.BUTTONS.map((n, i) => `<option value="${i}"${i === 1 ? " selected" : ""}>${esc(n)}</option>`).join("")}</select>`
      : `<label for="rmFrom">Key</label><input id="rmFrom" placeholder="e.g. CapsLock"><label for="rmTo">Acts as</label><input id="rmTo" placeholder="e.g. Escape">`; };
    fields("key");
    el.querySelectorAll('[name="rmKind"]').forEach(r => r.addEventListener("change", () => fields(r.value)));
    $("#rmAdd").addEventListener("click", () => {
      const kind = el.querySelector('[name="rmKind"]:checked').value;
      const r = { id: uid(), kind, from: kind === "pad" ? +$("#rmFrom").value : $("#rmFrom").value.trim(), to: kind === "pad" ? +$("#rmTo").value : $("#rmTo").value.trim() };
      const errs = M.validateRemap(r); if (errs.length) { LT.msg("#rmMsg", errs[0], "err"); return; }
      data.remaps.push(r); persist(); panelRemaps();
    });
    $("#rmList").addEventListener("click", (e) => { const b = e.target.closest("[data-rm]"); if (!b) return; data.remaps = data.remaps.filter(x => x.id !== b.closest("[data-rid]").dataset.rid); persist(); panelRemaps(); });
    const keys = data.remaps.filter(r => r.kind === "key"), pads = data.remaps.filter(r => r.kind === "pad");
    $("#rmHow").innerHTML = `<h3>How to set these up</h3>
      <p><b>Windows keyboard:</b> install Microsoft PowerToys › Keyboard Manager › Remap a key${keys.length ? `, then add: ${keys.map(r => esc(`${r.from} → ${r.to}`)).join(", ")}` : ""}.</p>
      <p><b>PS5:</b> Settings › Accessibility › Controllers › Custom Button Assignments${pads.length ? `: ${pads.map(r => esc(`${LT.pad.BUTTONS[r.from]} → ${LT.pad.BUTTONS[r.to]}`)).join(", ")}` : ""}.</p>
      <p><b>Xbox:</b> Settings › Accessibility › Controller › Button mapping. <b>PC controllers:</b> Steam › Settings › Controller (Steam Input) for Steam games.</p>
      <p class="small muted">Lio Tweaks can't apply remaps for you; these are the official settings that do.</p>`;
  }

  function panelDevices() {
    const el = $("#mcPanel");
    const ua = navigator.userAgent, os = /Windows NT/.test(ua) ? "Windows" : /CrOS/.test(ua) ? "ChromeOS" : /Mac OS X/.test(ua) ? "macOS" : /Android|iPhone|iPad/.test(ua) ? "Phone or tablet" : /Linux/.test(ua) ? "Linux" : "Unknown";
    el.innerHTML = `<div class="oc-two"><div class="card"><h3>This device</h3><table class="oc-table" id="mcDev"></table><p class="small muted">Press a key and a controller button to detect them. Only what the browser reports.</p></div>
      <div class="card"><h3>Where things can run</h3><table class="oc-table">
        <tr><th>Windows</th><td>Keyboard remaps and shortcut → shortcut: PowerToys Keyboard Manager. Shortcuts that open apps: Lio Tweaks Control Center (Ultimate). Multi-step macros: need a macro app (not included yet).</td></tr>
        <tr><th>ChromeOS / macOS</th><td>Limited: system keyboard settings for simple remaps.</td></tr>
        <tr><th>PS5 / Xbox</th><td>No system-wide macros (consoles don't allow them). Button remapping: console accessibility settings.</td></tr>
        <tr><th>In games</th><td>Lio Tweaks never automates gameplay. Many games ban macros in online play — check the game's rules.</td></tr></table></div></div>`;
    let keySeen = null;
    const draw = (p) => {
      const t = $("#mcDev"); if (!t) return false;
      const i = LT.pad.info(p);
      t.innerHTML = `<tr><th>System</th><td>${esc(os)}</td></tr><tr><th>Keyboard</th><td${keySeen ? "" : ' class="na"'}>${keySeen ? `Detected (last key: ${esc(keySeen)})` : "Press any key"}</td></tr><tr><th>Controller</th><td${i ? "" : ' class="na"'}>${i ? `${esc(i.name)} · ${esc(i.kindName)}${i.standard ? "" : " · non-standard layout"}` : "Press a controller button"}</td></tr>`;
      return true;
    };
    const onKey = (e) => { keySeen = e.key === " " ? "Space" : e.key; };
    window.addEventListener("keydown", onKey);
    const stop = LT.pad.watch((p) => { if (!draw(p)) { stop(); window.removeEventListener("keydown", onKey); } });
  }

  function panelProfiles() {
    const el = $("#mcPanel"), isFull = full();
    el.innerHTML = `<div class="oc-two"><div class="card"><h3>This profile</h3><label for="mcProf">Name</label><input id="mcProf" maxlength="40" value="${esc(data.name)}">
        <p class="small muted">${data.macros.length} macro(s), ${data.remaps.length} remap(s). Saved automatically on this device.</p>
        <div class="btn-row"><button type="button" class="btn ghost" id="mcReset">Start a new empty profile</button></div></div>
      <div class="card"><h3>Import & export ${isFull ? "" : '<span class="badge">Full</span>'}</h3>
        <div class="btn-row"><button type="button" class="btn" id="mcExport"${isFull ? "" : " disabled"}>Export profile</button><label class="btn ghost${isFull ? "" : " disabled"}" for="mcImport">Import<input type="file" id="mcImport" accept=".json,application/json" hidden${isFull ? "" : " disabled"}></label></div>
        <textarea id="mcOut" class="hidden" rows="6" readonly aria-label="Exported profile"></textarea>
        <h3 style="margin-top:14px">Where each macro can run</h3><div id="mcWhere">${data.macros.length ? data.macros.map(m => `<p class="small"><b>${esc(m.name)}</b><br>${M.whereItRuns(m).map(([a, b]) => `${esc(a)}: ${esc(b)}`).join("<br>")}</p>`).join("") : '<p class="small muted">No macros yet.</p>'}</div></div></div>`;
    $("#mcProf").addEventListener("input", (e) => { data.name = e.target.value.slice(0, 40); persist(); });
    $("#mcReset").addEventListener("click", () => { if (!window.confirm("Start a new empty profile? Export this one first if you want to keep it.")) return; data = M.blank(); persist(); render(); });
    $("#mcExport").addEventListener("click", () => { if (!full()) return; const o = $("#mcOut"); o.value = M.fullApi.exportText(data); o.classList.remove("hidden"); o.select(); LT.copyText(o.value); });
    $("#mcImport").addEventListener("change", (e) => {
      const f = e.target.files[0]; if (!f || !full()) return;
      if (f.size > 300000) { LT.toast("That file is too big to be a macro export.", "err"); return; }
      const r = new FileReader();
      r.onload = () => { const res = M.fullApi.importText(String(r.result)); if (!res.ok) { LT.toast(res.error, "err"); return; } data = res.profile; persist(); LT.toast(`Imported ${data.macros.length} macro(s).${res.disabled ? ` ${res.disabled} need fixing and were switched off.` : ""}`); render(); };
      r.readAsText(f);
    });
  }

  const refresh = async () => { if (LT.currentRoute() !== "macros") return; render(); await LT.toolFull.load("macro"); if (LT.currentRoute() === "macros") render(); };
  LT.on("entitlements", refresh); LT.on("auth", refresh);
  window.addEventListener("hashchange", () => { if (LT.currentRoute() !== "macros") stopTest(); });
  LT.routes.macros = { onEnter() { LT.markRecent("#/macros", "Lio Macro Studio"); data = M.load(); refresh(); } };
})(window.LT);
