// Lio Macro Studio (Lio Hub): visual timeline editor for productivity and accessibility macros.
// Designs, previews, saves and imports/exports macros (website-compatible files).
// Running macros in other apps (the playback engine) is NOT part of this version, and the page says so.
import { h, trustedSvg } from "../../core/dom.js";
import { ICONS } from "../../core/icons.js";
import { confirmDialog, msg } from "../../core/ui.js";
import { pageHeader, platformSupport } from "../common.js";
import * as M from "./model.js";
import { createHistory } from "./history.js";
import { loadLibrary, saveLibrary, getStorage, limits, canAddMacro, canAddProfile, macroCount, uniqueProfileName } from "./library.js";
import { startPreview, previewError } from "./preview.js";
import { actionFor, timelineTargetFor, timelineTabIndexFor, timelineReorderTargetFor, timelineFocusIndexFor, shouldTriggerMacro, shouldRunEditorAction, SHORTCUTS } from "./shortcuts.js";

export const MACRO_RULES = [
  "This version only previews steps inside Lio Hub. It does not send input to other apps.",
  "Any future playback is blocked while a game is running.",
  "A preview starts only when you choose Preview or use its in-app shortcut; there is no background playback.",
  "Macros are saved on this computer only. They are never uploaded.",
  "No game automation, turbo, rapid-fire, recoil control or actions that play a game for you.",
  "Shortcuts must use Ctrl, Alt or Win; letters and Space are typed only with a Text step.",
  "Every preview step is visible on the timeline, and Stop ends a preview immediately.",
];

export default {
  id: "macro-studio",
  name: "Macro Studio",
  group: "main",
  order: 20,
  icon: ICONS.macro,
  status: "ready",
  summary: "Build productivity and accessibility macros on a visual timeline, preview them, and save or share profiles. Running macros in other apps comes in a later update.",
  features: ["macros", "macroKeys", "macroController"],
  mount(el, ctx) {
    const features = this.features;
    const storage = getStorage();
    const history = createHistory(loadLibrary(storage));
    const ui = { macroId: null, step: null, preview: null, playing: null, recording: null, showHelp: false, log: [] };
    const full = () => ctx.account.snapshot().keys.has("macro");   // Lio Macro Studio owners and Pro (same rule as the website)
    const lib = () => history.get();
    const profile = () => { const l = lib(); return l.profiles[l.active]; };
    const macro = () => profile().macros.find((m) => m.id === ui.macroId) || null;
    const root = h("div", { class: "ms" });
    const status = h("p", { class: "msg", role: "status", "data-test": "ms-msg" });
    if (!storage) msg(status, "Browser storage is blocked. You can edit this session, but changes will not be saved.", "err");

    el.append(pageHeader(this), h("div", { class: "notice", "data-test": "ms-scope" },
      h("strong", { text: "What this version does: " }),
      "design macros on a timeline, preview them inside Lio Hub, and save, import and export profiles (the same files as the website's Macro Studio). Running macros in other apps (the playback engine) isn't included yet, so nothing is ever pressed outside Lio Hub."), root);

    // ---------- changes ----------
    // Leaving a text box (e.g. by clicking a button) saves it. Redrawing the screen right then would
    // replace the button between mouse-down and mouse-up and lose the click, so while a mouse button
    // is held the redraw waits until it's released (after the click has happened).
    let pointerDown = false, pending = false;
    const onPointerDown = () => { pointerDown = true; };
    const releasePointer = (redraw = true) => {
      pointerDown = false;
      if (!pending) return false;
      pending = false;
      if (redraw) setTimeout(() => { if (root.isConnected) render(); }, 0);
      return true;
    };
    // A drag ends with "dragend", a cancelled press with "pointercancel", and focus loss
    // can prevent the matching pointerup from reaching this document at all.
    const RELEASE = ["pointerup", "pointercancel", "dragend"];
    document.addEventListener("pointerdown", onPointerDown, true);
    RELEASE.forEach((ev) => document.addEventListener(ev, releasePointer, true));
    const onWindowBlur = () => {
      const hadRecording = !!ui.recording;
      const hadPendingRender = releasePointer(false);
      // Do not leave a global shortcut-capture listener active while Lio Hub is unfocused.
      // Shortcut cancellation already redraws, so avoid scheduling a second redraw as well.
      if (hadRecording) ui.recording.cancel();
      else if (hadPendingRender) setTimeout(() => { if (root.isConnected) render(); }, 0);
    };
    window.addEventListener("blur", onWindowBlur);
    const requestRender = () => { if (pointerDown) pending = true; else render(); };

    function update(fn, note) {
      // A preview is a snapshot of the selected macro. Stop it before changing that snapshot
      // so queued preview callbacks cannot keep presenting stale steps after an edit.
      stopPreview(false);
      const next = lib(); fn(next);
      if (history.commit(next)) {
        if (!saveLibrary(storage, history.get())) msg(status, "Couldn't save on this computer (storage blocked).", "err");
        else if (note) msg(status, note, "ok");
      }
      requestRender();
    }
    const undo = () => { stopPreview(false); const v = history.undo(); if (v) { const saved = saveLibrary(storage, v); fixSelection(); msg(status, saved ? "Undone." : "Undone for this session, but storage is blocked.", saved ? "ok" : "err"); render(); } };
    const redo = () => { stopPreview(false); const v = history.redo(); if (v) { const saved = saveLibrary(storage, v); fixSelection(); msg(status, saved ? "Redone." : "Redone for this session, but storage is blocked.", saved ? "ok" : "err"); render(); } };
    function fixSelection() {
      const p = profile();
      if (!p.macros.some((m) => m.id === ui.macroId)) ui.macroId = p.macros[0]?.id || null;
      const m = macro(); if (!m || ui.step == null || ui.step >= m.steps.length) ui.step = m && m.steps.length ? Math.min(ui.step ?? 0, m.steps.length - 1) : null;
    }
    const editMacro = (fn, note) => update((l) => { const m = l.profiles[l.active].macros.find((x) => x.id === ui.macroId); if (m) fn(m, l); }, note);
    const lockMsg = (what) => `${what} is part of the full Lio Macro Studio (or Lio Tweaks Pro). The free version keeps 1 profile with up to ${M.FREE_LIMIT} macros.`;
    const openStore = () => ctx.openLioLink(ctx.env.siteUrl + "/#/store").catch((e) => ctx.toast(e.message, "err"));

    // ---------- macro actions ----------
    function addMacro(template) {
      const lim = limits(full());
      if (!canAddMacro(lib(), lim)) { msg(status, lockMsg("More macros"), "err"); return; }
      const m = template ? { ...JSON.parse(JSON.stringify(template)), id: M.uid(), enabled: false } : M.newMacro(profile().macros);
      if (template && profile().macros.some((o) => o.trigger?.type === "keys" && M.comboText(M.parseCombo(o.trigger.combo)) === M.comboText(M.parseCombo(m.trigger.combo)))) m.trigger.combo = "";
      ui.macroId = m.id; ui.step = 0;
      update((l) => l.profiles[l.active].macros.push(m), `Added “${m.name}”.`);
    }
    function duplicateMacro() {
      const m = macro(); if (!m) return;
      if (!canAddMacro(lib(), limits(full()))) { msg(status, lockMsg("More macros"), "err"); return; }
      const c = { ...JSON.parse(JSON.stringify(m)), id: M.uid(), name: `${m.name} copy`.slice(0, 40), enabled: false };
      if (c.trigger.type === "keys") c.trigger.combo = "";
      ui.macroId = c.id;
      update((l) => { const ms = l.profiles[l.active].macros; ms.splice(ms.findIndex((x) => x.id === m.id) + 1, 0, c); }, `Duplicated “${m.name}”. Give the copy its own shortcut.`);
    }
    async function deleteMacro() {
      const m = macro(); if (!m) return;
      if (!await confirmDialog({ title: `Delete “${m.name}”?`, confirm: "Delete", danger: true, body: [h("p", { text: "You can bring it back with Undo (Ctrl+Z)." })] })) return;
      update((l) => { l.profiles[l.active].macros = l.profiles[l.active].macros.filter((x) => x.id !== m.id); }, `Deleted “${m.name}”.`);
      fixSelection(); render();
    }

    // ---------- step actions ----------
    const addStep = (type) => {
      const m = macro(); if (!m) return;
      if (m.steps.length >= 20) { msg(status, "A macro can have up to 20 steps.", "err"); return; }
      ui.step = m.steps.length;
      editMacro((x) => x.steps.push(M.newStep(type)));
    };
    const moveStep = (from, to) => { const m = macro(); if (!m || to < 0 || to >= m.steps.length || from === to) return; ui.step = to; editMacro((x) => { x.steps = M.move(x.steps, from, to); }); };
    const deleteStep = (i) => { const m = macro(); if (!m || i == null) return; editMacro((x) => x.steps.splice(i, 1), "Step deleted (Ctrl+Z to undo)."); fixSelection(); render(); };

    // ---------- profiles ----------
    async function askName(title, value) {
      const input = h("input", { type: "text", maxlength: "40", value, "data-test": "name-input", "aria-label": "Name" });
      const ok = await confirmDialog({ title, confirm: "Save", body: [input] });
      const v = input.value.trim();
      return ok && v ? v.slice(0, 40) : null;
    }
    const uniqueName = (base) => uniqueProfileName(lib().profiles, base);
    async function newProfile() {
      if (!canAddProfile(lib(), limits(full()))) { msg(status, lockMsg("More profiles"), "err"); return; }
      const name = await askName("New profile", uniqueName("New profile")); if (!name) return;
      ui.macroId = null; ui.step = null;
      update((l) => { l.profiles.push(M.blankProfile(uniqueName(name))); l.active = l.profiles.length - 1; }, `Created profile “${name}”.`);
    }
    async function renameProfile() {
      const name = await askName("Rename profile", profile().name); if (!name) return;
      const current = lib();
      const others = current.profiles.filter((_, i) => i !== current.active);
      const safeName = uniqueProfileName(others, name);
      update((l) => { l.profiles[l.active].name = safeName; }, safeName === name ? "Profile renamed." : `Profile renamed to “${safeName}” to keep names unique.`);
    }
    function duplicateProfile() {
      const lim = limits(full());
      if (!canAddProfile(lib(), lim)) { msg(status, lockMsg("More profiles"), "err"); return; }
      update((l) => { const c = JSON.parse(JSON.stringify(l.profiles[l.active])); c.name = uniqueName(`${c.name} copy`); c.macros.forEach((m) => { m.id = M.uid(); }); l.profiles.push(c); l.active = l.profiles.length - 1; }, "Profile duplicated.");
      fixSelection(); render();
    }
    async function deleteProfile() {
      const p = profile();
      if (lib().profiles.length < 2) { msg(status, "This is your only profile. Create another before deleting this one.", "err"); return; }
      if (!await confirmDialog({ title: `Delete profile “${p.name}”?`, confirm: "Delete", danger: true, body: [h("p", { text: `Its ${p.macros.length} macro${p.macros.length === 1 ? "" : "s"} will be deleted. You can bring it back with Undo (Ctrl+Z).` })] })) return;
      update((l) => { l.profiles.splice(l.active, 1); l.active = Math.max(0, l.active - 1); }, `Deleted profile “${p.name}”.`);
      fixSelection(); render();
    }
    function switchProfile(i) { ui.macroId = null; ui.step = null; stopPreview(false); update((l) => { l.active = i; }); fixSelection(); render(); }

    // ---------- import / export ----------
    async function exportProfile() {
      if (!limits(full()).importExport) { msg(status, lockMsg("Export"), "err"); return; }
      try {
        const saved = await ctx.bridge.macroSaveFile(M.exportText(profile()), M.safeFileName(profile().name));
        if (saved) msg(status, `Exported “${profile().name}” as ${saved}.`, "ok"); else msg(status, "Export cancelled.");
      } catch (e) { msg(status, String(e?.message || e), "err"); }
    }
    async function importProfile() {
      const lim = limits(full());
      if (!lim.importExport) { msg(status, lockMsg("Import"), "err"); return; }
      if (!canAddProfile(lib(), lim)) { msg(status, `You have the maximum of ${lim.maxProfiles} profiles. Delete one first.`, "err"); return; }
      let text;
      try { text = await ctx.bridge.macroOpenFile(); } catch (e) { msg(status, String(e?.message || e), "err"); return; }
      if (text == null) { msg(status, "Import cancelled."); return; }
      const r = M.importText(text);
      if (!r.ok) { msg(status, r.error, "err"); return; }
      ui.macroId = r.profile.macros[0]?.id || null; ui.step = null;
      update((l) => { r.profile.name = uniqueName(r.profile.name); l.profiles.push(r.profile); l.active = l.profiles.length - 1; },
        `Imported “${r.profile.name}” with ${r.profile.macros.length} macro${r.profile.macros.length === 1 ? "" : "s"}.${r.disabled ? ` ${r.disabled} need fixing before they're ready (shown in red).` : ""}`);
    }

    // ---------- preview ----------
    function stopPreview(redraw = true) {
      const preview = ui.preview;
      if (!preview) return;
      ui.preview = null;
      ui.playing = null;
      preview.stop();
      if (redraw) render();
    }
    function togglePreview() {
      if (ui.preview) { stopPreview(); return; }
      const m = macro();
      if (!m) { msg(status, "Select a macro first.", "err"); return; }
      const error = previewError(m, profile().macros);
      if (error) { msg(status, `Fix this macro before previewing: ${error}`, "err"); return; }
      ui.log = [`Preview of “${m.name}” (inside Lio Hub only - nothing is pressed in other apps)`];
      try {
        ui.preview = startPreview(m, {
          all: profile().macros,
          onStep: (i, text) => { ui.playing = i; ui.log.push(`Would ${text.charAt(0).toLowerCase()}${text.slice(1)}`); drawPreview(); },
          onDone: (stopped) => { const wasActive = !!ui.preview; ui.playing = null; ui.preview = null; ui.log.push(stopped ? "Stopped." : "Done."); if (wasActive && root.isConnected) render(); },
          onError: (error) => { const detail = String(error?.message || error); ui.log.push("Preview error: " + detail); if (root.isConnected) { msg(status, "Preview stopped because a step could not be shown. " + detail, "err"); render(); } },
        });
      } catch (error) {
        ui.preview = null;
        ui.playing = null;
        ui.log.push("Preview error: " + String(error?.message || error));
        msg(status, "Preview couldn't start. No steps were run. " + String(error?.message || error), "err");
      }
      render();
    }
    function drawPreview() {
      const box = root.querySelector("[data-test=preview-log]");
      if (box) box.replaceChildren(...ui.log.map((t) => h("li", { text: t })));
      root.querySelectorAll("[data-block]").forEach((b) => b.classList.toggle("playing", Number(b.dataset.block) === ui.playing));
    }

    // ---------- keys: record, shortcuts, test triggers ----------
    function record(btn, apply) {
      if (ui.recording) return;
      btn.textContent = "Press keys…"; btn.setAttribute("aria-pressed", "true");
      const done = () => { window.removeEventListener("keydown", onKey, true); clearTimeout(timer); ui.recording = null; };
      const onKey = (e) => { const c = M.fromEvent(e); if (!c) return; e.preventDefault(); e.stopPropagation(); done(); apply(M.comboValue(c)); };
      const timer = setTimeout(() => { done(); if (root.isConnected) render(); }, 6000);
      // Unmounting the module must release the listener and timer without rendering a detached view.
      ui.recording = { cancel: (redraw = true) => { done(); if (redraw && root.isConnected) render(); } };
      window.addEventListener("keydown", onKey, true);
    }
    const onKeyDown = (e) => {
      if (ui.recording || document.querySelector("dialog[open]")) return;
      const t = e.target; const typing = !!t?.closest?.("input, textarea, select, [contenteditable]");
      const action = actionFor(e, { typing });
      const m = macro();
      const moveSelected = (delta) => {
        if (!m) return;
        const target = timelineReorderTargetFor(ui.step, delta, m.steps.length);
        if (target == null) return;
        moveStep(ui.step, target);
        root.querySelector('[data-block="' + ui.step + '"]')?.focus();
      };
      const run = { undo, redo, new: () => addMacro(), duplicate: duplicateMacro, save: () => { const saved = saveLibrary(storage, history.get()); msg(status, saved ? "Saved on this computer." : "Couldn’t save on this computer (storage blocked).", saved ? "ok" : "err"); },
        preview: togglePreview, stop: stopPreview, deleteStep: () => deleteStep(ui.step), moveLeft: () => moveSelected(-1), moveRight: () => moveSelected(1),
        help: () => { ui.showHelp = !ui.showHelp; render(); } };
      if (action) {
        if (!shouldRunEditorAction(action, e)) { e.preventDefault(); return; }
        if ((action === "deleteStep" || action.startsWith("move")) && (ui.step == null || !m)) return;
        e.preventDefault(); run[action]?.(); return;
      }
      // Test a macro's shortcut: pressing it inside Lio Hub plays its preview
      if (!typing && shouldTriggerMacro(e)) {
        const c = M.fromEvent(e); if (!c) return;
        const hit = profile().macros.find((x) => x.trigger?.type === "keys" && M.comboText(M.parseCombo(x.trigger.combo)) === M.comboText(c) && !M.validate(x, profile().macros).length);
        if (hit) { e.preventDefault(); ui.macroId = hit.id; stopPreview(false); render(); togglePreview(); }
      }
    };
    document.addEventListener("keydown", onKeyDown);

    // ---------- drawing ----------
    function toolbar() {
      const l = lib(); const lim = limits(full());
      const sel = h("select", { id: "ms-profile-select", "data-test": "profile-select" }, l.profiles.map((p, i) => h("option", { value: String(i), selected: i === l.active }, `${p.name} (${p.macros.length})`)));
      sel.addEventListener("change", () => switchProfile(Number(sel.value)));
      const b = (label, test, fn, attrs = {}) => h("button", { class: "btn small ghost", type: "button", "data-test": test, onclick: fn, ...attrs }, label);
      return h("div", { class: "card ms-toolbar" },
        h("div", { class: "ms-row" },
          h("label", { class: "small muted", for: "ms-profile-select", text: "Profile" }), sel,
          b("New", "profile-new", newProfile), b("Rename", "profile-rename", renameProfile), b("Duplicate", "profile-dup", duplicateProfile), b("Delete", "profile-delete", deleteProfile),
          h("span", { class: "ms-sep" }),
          b("Import…", "import", importProfile), b("Export…", "export", exportProfile),
          h("span", { class: "ms-sep" }),
          b("Undo", "undo", undo, { disabled: !history.canUndo(), title: "Ctrl+Z" }), b("Redo", "redo", redo, { disabled: !history.canRedo(), title: "Ctrl+Y" }),
          b("Shortcuts (?)", "help", () => { ui.showHelp = !ui.showHelp; render(); }, { "aria-expanded": String(ui.showHelp) })),
        !lim.full && h("div", { class: "ms-plan", "data-test": "free-plan" },
          h("span", { text: `Free version: ${macroCount(l)} of ${M.FREE_LIMIT} macros, 1 profile, no import/export. ` }),
          h("button", { class: "btn small", type: "button", "data-test": "get-macro", onclick: openStore }, "Get Lio Macro Studio")),
        ui.showHelp && h("div", { class: "ms-help", "data-test": "shortcut-help" }, h("h3", { text: "Keyboard shortcuts" }),
          h("dl", {}, SHORTCUTS.filter((s, i, a) => a.findIndex((x) => x.label === s.label) === i).map((s) => [h("dt", {}, h("kbd", { text: SHORTCUTS.filter((x) => x.label === s.label).map((x) => x.keys).join(" or ") })), h("dd", { text: s.label })])),
          h("p", { class: "small muted", text: "Pressing a finished macro's own shortcut inside Lio Hub plays its preview." })),
        status);
    }

    function macroList() {
      const p = profile();
      const tpl = h("select", { "data-test": "template", "aria-label": "Start from a template" },
        h("option", { value: "" }, "Start from a template…"), M.TEMPLATES.map((t, i) => h("option", { value: String(i) }, t.name)));
      tpl.addEventListener("change", () => { if (tpl.value !== "") addMacro(M.TEMPLATES[Number(tpl.value)]); });
      return h("div", { class: "card ms-list" },
        h("h2", { class: "card-title", text: "Macros" }),
        h("div", { class: "btn-row" }, h("button", { class: "btn small", type: "button", "data-test": "macro-new", onclick: () => addMacro() }, "+ New macro"), tpl),
        p.macros.length ? h("ul", { class: "ms-macros", "data-test": "macros" }, p.macros.map((m) => {
          const errs = M.validate(m, p.macros);
          return h("li", {}, h("button", { type: "button", class: `ms-macro${m.id === ui.macroId ? " selected" : ""}${errs.length ? " invalid" : ""}`, "data-macro": m.id, "aria-pressed": String(m.id === ui.macroId),
            onclick: () => { ui.macroId = m.id; ui.step = m.steps.length ? 0 : null; stopPreview(false); render(); } },
            h("strong", { text: m.name || "(no name)" }),
            h("span", { class: "small muted", text: `${M.describeTrigger(m.trigger)} · ${m.steps.length} step${m.steps.length === 1 ? "" : "s"}` }),
            h("span", { class: `badge ${errs.length ? "level-no" : "level-yes"}`, text: errs.length ? `${errs.length} to fix` : "Ready" })));
        })) : h("p", { class: "muted", "data-test": "no-macros", text: "No macros in this profile yet. Create one or start from a template." }));
    }

    function triggerEditor(m) {
      if (m.trigger.type === "pad") {
        const boxes = M.PAD_BUTTONS.map((name, i) => {
          const cb = h("input", { type: "checkbox", id: `pad-${i}`, "data-pad": String(i), checked: m.trigger.buttons.includes(i) });
          cb.addEventListener("change", () => editMacro((x) => { const set = new Set(x.trigger.buttons); cb.checked ? set.add(i) : set.delete(i); x.trigger.buttons = [...set].sort((a, b) => a - b); }));
          return h("label", { class: "check small", for: `pad-${i}` }, cb, name);
        });
        return h("div", { class: "ms-pad" }, boxes);
      }
      const input = h("input", { type: "text", id: "ms-trigger", value: m.trigger.combo, placeholder: "e.g. Ctrl+Alt+K", "data-test": "trigger", maxlength: "40" });
      input.addEventListener("change", () => editMacro((x) => { x.trigger.combo = input.value.trim(); }));
      const rec = h("button", { class: "btn small ghost", type: "button", "data-test": "record-trigger" }, "Record");
      rec.addEventListener("click", () => record(rec, (v) => editMacro((x) => { x.trigger.combo = v; }, `Shortcut set to ${v.replace(/\+/g, " + ")}.`)));
      return h("div", { class: "ms-row" }, input, rec);
    }

    function timelineView(m) {
      const items = M.timeline(m), total = M.totalDuration(m);
      const track = h("div", { class: "ms-track", role: "listbox", "aria-label": "Macro timeline", "aria-orientation": "horizontal", "aria-describedby": "ms-timeline-help", "data-test": "timeline" });
      let dragFrom = null;
      items.forEach((it) => {
        const s = it.step; const bad = M.validate({ ...m, steps: [s] }, []).some((x) => x.startsWith("Step 1"));
        const block = h("button", { type: "button", class: `ms-block t-${s.type}${ui.step === it.index ? " selected" : ""}${bad ? " invalid" : ""}`, role: "option", "aria-selected": String(ui.step === it.index),
          draggable: "true", tabindex: String(timelineTabIndexFor(it.index, ui.step, items.length)),
          "data-block": String(it.index), "aria-posinset": String(it.index + 1), "aria-setsize": String(items.length), "aria-keyshortcuts": "ArrowLeft ArrowRight Home End Control+ArrowLeft Control+ArrowRight", "aria-label": `Step ${it.index + 1} of ${items.length}: ${M.describeStep(s)} (${it.duration} ms)`, title: `${M.describeStep(s)} · ${it.duration} ms` },
          h("span", { class: "ms-block-type", text: M.STEP_TYPES[s.type] || "?" }), h("span", { class: "ms-block-text", text: M.describeStep(s) }), h("span", { class: "ms-block-time", text: `${it.duration} ms` }));
        block.style.flexGrow = String(Math.max(1, it.duration));   // width follows how long the step takes
        block.addEventListener("click", () => { ui.step = it.index; render(); root.querySelector(`[data-block="${it.index}"]`)?.focus(); });
        block.addEventListener("keydown", (e) => {
          const target = timelineTargetFor(e, it.index, items.length);
          if (target == null) return;
          e.preventDefault();
          if (target === it.index) return;
          ui.step = target; render(); root.querySelector(`[data-block="${ui.step}"]`)?.focus();
        });
        block.addEventListener("dragstart", (e) => { dragFrom = it.index; e.dataTransfer.effectAllowed = "move"; e.dataTransfer.setData("text/plain", String(it.index)); });
        block.addEventListener("dragover", (e) => { e.preventDefault(); block.classList.add("drop"); });
        block.addEventListener("dragleave", () => block.classList.remove("drop"));
        block.addEventListener("drop", (e) => { e.preventDefault(); const from = dragFrom ?? Number(e.dataTransfer.getData("text/plain")); dragFrom = null; moveStep(from, it.index); });
        track.append(block);
      });
      const adders = h("div", { class: "btn-row", "data-test": "add-steps" }, Object.entries(M.STEP_TYPES).map(([type, label]) =>
        h("button", { class: "btn small ghost", type: "button", "data-add": type, onclick: () => addStep(type), disabled: m.steps.length >= 20 }, `+ ${label}`)));
      return h("div", { class: "ms-timeline" },
        h("div", { class: "ms-ruler" }, h("span", { text: "0 s" }), h("span", { "data-test": "total", text: `${(total / 1000).toFixed(2)} s total · ${m.steps.length} step${m.steps.length === 1 ? "" : "s"}` })),
        items.length ? track : h("p", { class: "muted", text: "No steps yet. Add one below." }),
        h("p", { id: "ms-timeline-help", class: "small muted", text: "Drag blocks to reorder. Use ← / → to move between steps, Home / End to jump to the first or last step, and Ctrl + ← / → to reorder the selected step. Block width shows how long each step takes." }),
        adders);
    }

    function inspector(m) {
      const i = ui.step; const s = i != null ? m.steps[i] : null;
      if (!s) return h("div", { class: "ms-inspector muted", text: "Select a step on the timeline to edit it." });
      const set = (patch, note) => editMacro((x) => { x.steps[i] = { ...x.steps[i], ...patch }; }, note);
      const typeSel = h("select", { id: "st-type", "data-test": "step-type" }, Object.entries(M.STEP_TYPES).map(([v, n]) => h("option", { value: v, selected: v === s.type }, n)));
      typeSel.addEventListener("change", () => editMacro((x) => { x.steps[i] = M.newStep(typeSel.value); }));
      let field;
      if (s.type === "keys") {
        const input = h("input", { type: "text", id: "st-keys", value: s.combo || "", placeholder: "e.g. Ctrl+C or Enter", "data-test": "step-keys", maxlength: "40" });
        input.addEventListener("change", () => set({ combo: input.value.trim() }));
        const rec = h("button", { class: "btn small ghost", type: "button", "data-test": "record-step" }, "Record");
        rec.addEventListener("click", () => record(rec, (v) => set({ combo: v }, `Step ${i + 1} set to ${v.replace(/\+/g, " + ")}.`)));
        field = h("div", { class: "field" }, h("label", { for: "st-keys", text: "Keys" }), h("div", { class: "ms-row" }, input, rec));
      } else if (s.type === "text") {
        const ta = h("textarea", { id: "st-text", maxlength: "500", rows: "3", "data-test": "step-text" }); ta.value = s.text || "";
        ta.addEventListener("change", () => set({ text: ta.value }));
        field = h("div", { class: "field" }, h("label", { for: "st-text", text: "Text to type (up to 500 characters)" }), ta);
      } else if (s.type === "wait") {
        const out = h("output", { for: "st-ms", text: `${s.ms} ms` });
        const range = h("input", { type: "range", id: "st-ms", min: "50", max: "10000", step: "50", value: String(s.ms), "data-test": "step-ms" });
        const num = h("input", { type: "number", min: "50", max: "10000", step: "50", value: String(s.ms), "aria-label": "Milliseconds", "data-test": "step-ms-num" });
        range.addEventListener("input", () => { out.textContent = `${range.value} ms`; num.value = range.value; });
        range.addEventListener("change", () => set({ ms: Number(range.value) }));
        num.addEventListener("change", () => set({ ms: Number(num.value) }));
        field = h("div", { class: "field" }, h("label", { for: "st-ms", text: "Delay (50 ms – 10 s)" }), h("div", { class: "ms-row" }, range, num, out));
      } else {
        const sel = h("select", { id: "st-open", "data-test": "step-open" }, Object.entries(M.OPEN).map(([v, n]) => h("option", { value: v, selected: v === s.target }, n)));
        sel.addEventListener("change", () => set({ target: sel.value }));
        field = h("div", { class: "field" }, h("label", { for: "st-open", text: "App" }), sel);
      }
      return h("div", { class: "ms-inspector", "data-test": "inspector", role: "region", "aria-labelledby": "ms-step-heading" },
        h("h3", { id: "ms-step-heading", text: `Step ${i + 1}` }),
        h("div", { class: "field" }, h("label", { for: "st-type", text: "Type" }), typeSel), field,
        h("div", { class: "btn-row" },
          h("button", { class: "btn small ghost", type: "button", "data-test": "step-earlier", "aria-label": `Move step ${i + 1} earlier`, disabled: i === 0, onclick: () => moveStep(i, i - 1) }, "← Earlier"),
          h("button", { class: "btn small ghost", type: "button", "data-test": "step-later", "aria-label": `Move step ${i + 1} later`, disabled: i === m.steps.length - 1, onclick: () => moveStep(i, i + 1) }, "Later →"),
          h("button", { class: "btn small ghost", type: "button", "data-test": "step-delete", "aria-label": `Delete step ${i + 1}`, onclick: () => deleteStep(i) }, "Delete step")));
    }

    function editor() {
      const m = macro();
      if (!m) return h("div", { class: "card ms-editor" }, h("p", { class: "muted", text: "Select a macro, or create one." }));
      const p = profile(); const errs = M.validate(m, p.macros);
      const name = h("input", { type: "text", id: "ms-name", value: m.name, maxlength: "40", "data-test": "macro-name" });
      name.addEventListener("change", () => editMacro((x) => { x.name = name.value.slice(0, 40); }));
      const cat = h("select", { id: "ms-cat", "data-test": "macro-category" }, Object.entries(M.CATEGORIES).map(([v, n]) => h("option", { value: v, selected: v === m.category }, n)));
      cat.addEventListener("change", () => editMacro((x) => { x.category = cat.value; }));
      const trigType = h("select", { id: "ms-trigtype", "data-test": "trigger-type" }, h("option", { value: "keys", selected: m.trigger.type === "keys" }, "Keyboard shortcut"), h("option", { value: "pad", selected: m.trigger.type === "pad" }, "Controller buttons (2–3)"));
      trigType.addEventListener("change", () => editMacro((x) => { x.trigger = trigType.value === "pad" ? { type: "pad", buttons: [] } : { type: "keys", combo: "" }; }));
      const previewBtn = h("button", { class: "btn", type: "button", "data-test": "preview" }, ui.preview ? "Stop preview" : "Preview");
      previewBtn.addEventListener("click", togglePreview);
      return h("div", { class: "card ms-editor", "data-test": "editor" },
        h("div", { class: "ms-head" },
          h("div", { class: "field grow" }, h("label", { for: "ms-name", text: "Name" }), name),
          h("div", { class: "field" }, h("label", { for: "ms-cat", text: "Category" }), cat),
          h("div", { class: "btn-row" },
            h("button", { class: "btn small ghost", type: "button", "data-test": "macro-dup", onclick: duplicateMacro }, "Duplicate"),
            h("button", { class: "btn small ghost", type: "button", "data-test": "macro-delete", onclick: deleteMacro }, "Delete"))),
        h("div", { class: "ms-head" },
          h("div", { class: "field" }, h("label", { for: "ms-trigtype", text: "Trigger" }), trigType),
          h("div", { class: "field grow" }, h("label", { for: "ms-trigger", text: m.trigger.type === "pad" ? "Buttons" : "Shortcut (must include Ctrl, Alt or Win)" }), triggerEditor(m))),
        timelineView(m),
        h("div", { class: "ms-split" }, inspector(m),
          h("div", { class: "ms-preview" },
            h("div", { class: "btn-row" }, previewBtn, h("span", { class: "small muted", text: "Ctrl+Enter · Esc stops" })),
            h("ul", { class: "ms-log", "data-test": "preview-log", "aria-live": "polite" }, ui.log.map((t) => h("li", { text: t }))))),
        errs.length ? h("div", { class: "notice err", "data-test": "errors" }, h("strong", { text: "To fix before this macro is ready:" }), h("ul", {}, errs.map((x) => h("li", { text: x }))))
          : h("p", { class: "msg ok", "data-test": "valid", text: "This macro follows every safety rule." }));
    }

    function render() {
      const focusedBlock = document.activeElement?.dataset?.block;
      const active = document.activeElement?.dataset?.test || null;
      fixSelection();
      root.replaceChildren(
        toolbar(),
        h("div", { class: "ms-layout" }, macroList(), editor()),
        h("div", { class: "two-col" },
          h("div", { class: "card" }, h("h2", { class: "card-title" }, trustedSvg(ICONS.shield), " Safety rules"), h("ul", { class: "check-list", "data-test": "macro-rules" }, MACRO_RULES.map((t) => h("li", { text: t })))),
          platformSupport(features, ctx.info.os)));
      drawPreview();
      if (focusedBlock != null || (active && !document.activeElement?.isConnected)) {
        if (focusedBlock != null) {
          const count = macro()?.steps.length || 0;
          const preferred = Number(focusedBlock);
          const target = timelineFocusIndexFor(preferred, ui.step, count);
          if (target != null) root.querySelector(`[data-block="${target}"]`)?.focus();
        }
        if (!document.activeElement?.isConnected && active) root.querySelector(`[data-test="${active}"]`)?.focus?.();
      }
    }
    const offAcct = ctx.account.subscribe(() => render());
    fixSelection();
    render();
    return () => { stopPreview(false); ui.recording?.cancel(false); document.removeEventListener("keydown", onKeyDown); document.removeEventListener("pointerdown", onPointerDown, true); RELEASE.forEach((ev) => document.removeEventListener(ev, releasePointer, true)); window.removeEventListener("blur", onWindowBlur); offAcct(); };
  },
};
