// Macro Studio: same rules and file format as the website, timeline, undo/redo, profiles, preview, shortcuts.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";
import path from "node:path";
import { fileURLToPath } from "node:url";
import * as M from "../../ui/js/modules/macro-studio/model.js";
import { createHistory } from "../../ui/js/modules/macro-studio/history.js";
import { sanitizeLibrary, limits, canAddMacro, canAddProfile, macroCount, loadLibrary, saveLibrary, getStorage, KEY, uniqueProfileName } from "../../ui/js/modules/macro-studio/library.js";
import { previewPlan, startPreview, previewError, PREVIEW_CAP } from "../../ui/js/modules/macro-studio/preview.js";
import { actionFor, timelineTargetFor, timelineTabIndexFor, timelineReorderTargetFor, timelineFocusIndexFor, shouldTriggerMacro, shouldRunEditorAction } from "../../ui/js/modules/macro-studio/shortcuts.js";

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../..");

// ---------- the website's own Macro Studio code, loaded as-is ----------
function websiteMacros() {
  const LT = { on() {}, routes: {}, $: () => null, esc: (x) => x, pad: { BUTTONS: M.PAD_BUTTONS }, toolFull: {} };
  const sandbox = { window: { LT, addEventListener() {} }, LT, localStorage: { getItem: () => null, setItem() {} }, Date, Math, JSON, Number, String, Array, Set, Object, console };
  vm.createContext(sandbox);
  vm.runInContext(readFileSync(path.join(REPO, "public/assets/js/tool-macros.js"), "utf8"), sandbox);
  vm.runInContext(readFileSync(path.join(REPO, "packs-src/tools-full/macro-full.js"), "utf8"), sandbox);
  return LT.macros;
}
const W = websiteMacros();
const mac = (o) => ({ id: "m1", name: "Test", category: "productivity", enabled: false, trigger: { type: "keys", combo: "Ctrl+Alt+K" }, steps: [{ type: "keys", combo: "Ctrl+C" }], ...o });
const CASES = [
  mac({}), mac({ name: "" }), mac({ category: "gaming" }),
  mac({ trigger: { type: "keys", combo: "Shift+K" } }), mac({ trigger: { type: "keys", combo: "K" } }), mac({ trigger: { type: "keys", combo: "Ctrl+Alt+" } }), mac({ trigger: { type: "keys", combo: "Ctrl++A" } }), mac({ trigger: { type: "keys", combo: "Ctrl+Ctrl+A" } }), mac({ trigger: { type: "keys", combo: "Ctrl+Control" } }), mac({ trigger: { type: "keys", combo: "Ctrl+Meta" } }), mac({ trigger: { type: "keys", combo: "Alt+OS" } }), mac({ trigger: { type: "keys", combo: "Win+AltGraph" } }), mac({ trigger: { type: "keys", combo: "Ctrl+control" } }), mac({ trigger: { type: "keys", combo: "Ctrl+ALT" } }), mac({ trigger: { type: "keys", combo: "Ctrl+SHIFT" } }), mac({ trigger: { type: "keys", combo: "Ctrl+win" } }), mac({ trigger: { type: "keys", combo: "Ctrl+META" } }), mac({ trigger: { type: "keys", combo: "Ctrl+os" } }), mac({ trigger: { type: "keys", combo: "Ctrl+altgraph" } }), mac({ trigger: { type: "keys", combo: "Hyper+K" } }), mac({ trigger: { type: "keys", combo: "Ctrl+Banana" } }), mac({ trigger: { type: "keys", combo: "Alt+NotARealKey" } }),
  mac({ trigger: { type: "pad", buttons: [16, 8] } }), mac({ trigger: { type: "pad", buttons: [0] } }), mac({ trigger: { type: "pad", buttons: [1, 1] } }), mac({ trigger: { type: "pad", buttons: [1, 2, 3, 4] } }), mac({ trigger: { type: "pad", buttons: [1, 99] } }),
  mac({ trigger: { type: "mouse" } }), mac({ steps: [] }), mac({ steps: Array(21).fill({ type: "wait", ms: 100 }) }),
  mac({ steps: [{ type: "keys", combo: "W" }] }), mac({ steps: [{ type: "keys", combo: "Space" }] }), mac({ steps: [{ type: "keys", combo: "Enter" }] }), mac({ steps: [{ type: "keys", combo: "Win+Shift+S" }] }), mac({ steps: [{ type: "keys", combo: "Shift+A" }] }),
  mac({ steps: [{ type: "text", text: "" }] }), mac({ steps: [{ type: "text", text: "x".repeat(501) }] }), mac({ steps: [{ type: "text", text: "hello" }] }),
  mac({ steps: [{ type: "wait", ms: 49 }] }), mac({ steps: [{ type: "wait", ms: 10001 }] }), mac({ steps: [{ type: "wait", ms: 10000 }, { type: "wait", ms: 10000 }, { type: "wait", ms: 10000 }, { type: "wait", ms: 1000 }] }),
  mac({ steps: [{ type: "open", target: "calculator" }] }), mac({ steps: [{ type: "open", target: "cmd" }] }), mac({ steps: [{ type: "click", x: 1 }] }),
  mac({ steps: Array(11).fill({ type: "keys", combo: "Ctrl+V" }) }),
];

test("safety rules: identical to the website's Macro Studio for every case", () => {
  const site = (x) => JSON.parse(JSON.stringify(x));   // answers from the website's sandbox, compared by content
  for (const [i, c] of CASES.entries()) assert.deepEqual(M.validate(c, [c]), site(W.validate(c, [c])), `case ${i}: ${JSON.stringify(c).slice(0, 120)}`);
  const a = mac({}), b = mac({ id: "m2" });
  assert.deepEqual(M.validate(b, [a, b]), site(W.validate(b, [a, b])), "duplicate shortcut");
  assert.ok(CASES.filter((c) => M.validate(c, [c]).length === 0).length >= 6 && CASES.filter((c) => M.validate(c, [c]).length).length >= 20, "covers both allowed and refused macros");
  assert.ok(M.validate(b, [a, b]).some((e) => /already uses/.test(e)));
  const lower = mac({ id: "m3", trigger: { type: "keys", combo: "Ctrl+Alt+k" } });
  const upper = mac({ id: "m4", trigger: { type: "keys", combo: "Ctrl+Alt+K" } });
  assert.ok(M.validate(lower, [upper, lower]).some((e) => /already uses/.test(e)), "shortcut duplicates ignore letter case");
});
test("validation handles malformed macro, step and remap objects without throwing", () => {
  assert.ok(M.validate(null).length);
  assert.ok(M.validate("not a macro").length);
  assert.ok(M.validate({ name: "Broken", category: "productivity", trigger: { type: "keys", combo: "Ctrl+Alt+K" }, steps: "not a list" }).some((e) => /list/.test(e)));
  const withNullStep = mac({ steps: [null] });
  assert.ok(M.validate(withNullStep).some((e) => /step is invalid/.test(e)));
  assert.deepEqual(M.validate(null), JSON.parse(JSON.stringify(W.validate(null))));
  assert.deepEqual(M.validate(withNullStep), JSON.parse(JSON.stringify(W.validate(withNullStep))));
  const withBadSteps = mac({ steps: "not a list" });
  assert.deepEqual(M.validate(withBadSteps), JSON.parse(JSON.stringify(W.validate(withBadSteps))));
  for (const buttons of ["not-an-array", {}, null, [1, "2"]]) {
    const malformedPad = mac({ trigger: { type: "pad", buttons } });
    assert.ok(M.validate(malformedPad).length, "malformed controller buttons are rejected");
    assert.deepEqual(M.validate(malformedPad), JSON.parse(JSON.stringify(W.validate(malformedPad))));
    assert.deepEqual(M.clean({ macros: [malformedPad] }), JSON.parse(JSON.stringify(W.clean({ macros: [malformedPad] }))));
  }
  const stringButton = mac({ trigger: { type: "pad", buttons: [1, "2"] } });
  const cleanedStringButton = M.clean({ macros: [stringButton] }).macros[0];
  assert.equal(cleanedStringButton.enabled, false, "string button IDs are not silently converted into valid buttons");
  assert.deepEqual(M.clean({ macros: [stringButton] }), JSON.parse(JSON.stringify(W.clean({ macros: [stringButton] }))));
  assert.ok(M.validateRemap(null).length);
  assert.ok(M.validateRemap([]).length);
  assert.deepEqual(M.validateRemap(null), JSON.parse(JSON.stringify(W.validateRemap(null))));
  for (const field of ["from", "to"]) {
    for (const value of [1.5, "2", null, -1, 17]) {
      const invalid = { kind: "pad", from: 1, to: 3, [field]: value };
      assert.ok(M.validateRemap(invalid).length, `controller remap rejects invalid ${field} index ${String(value)}`);
      assert.deepEqual(M.validateRemap(invalid), JSON.parse(JSON.stringify(W.validateRemap(invalid))));
      assert.equal(M.clean({ remaps: [invalid] }).remaps.length, 0, "invalid controller remaps are removed on import");
    }
  }
  assert.deepEqual(M.validateRemap({ kind: "pad", from: 1, to: 3 }), []);
  const duplicateShortcut = mac({ trigger: { type: "keys", combo: "Ctrl+Alt+K" } });
  assert.ok(M.validate(mac({ id: "m-null-check" }), [null, duplicateShortcut]).some((e) => /already uses/.test(e)));
  assert.deepEqual(M.validate(mac({}), [null, duplicateShortcut]), JSON.parse(JSON.stringify(W.validate(mac({}), [null, duplicateShortcut]))));
});

test("shortcut parser rejects malformed and repeated modifiers", () => {
  assert.equal(M.parseCombo("Ctrl++A"), null);
  assert.equal(M.parseCombo("Ctrl+Ctrl+A"), null);
  assert.equal(M.parseCombo("Alt+Win+Alt+K"), null);
  assert.equal(M.parseCombo("Ctrl+Control"), null);
  assert.equal(M.parseCombo("Ctrl+Meta"), null);
  assert.equal(M.parseCombo("Alt+OS"), null);
  assert.equal(M.parseCombo("Win+AltGraph"), null);
  assert.equal(M.parseCombo("Ctrl+Banana"), null, "unknown multi-letter key names are rejected");
  assert.equal(M.parseCombo("Alt+NotARealKey"), null, "arbitrary key names are rejected");
  assert.deepEqual(M.parseCombo("Ctrl+PageUp"), { mods: ["Ctrl"], key: "PageUp" });
  assert.deepEqual(M.parseCombo("Ctrl+Space"), { mods: ["Ctrl"], key: "Space" });
  for (const alias of ["ctrl", "CONTROL", "Alt", "SHIFT", "win", "META", "os", "AltGraph"]) {
    assert.equal(M.parseCombo(`Ctrl+${alias}`), null, `reject modifier alias ${alias}`);
  }
  assert.deepEqual(M.parseCombo("Ctrl+Alt+K"), { mods: ["Ctrl", "Alt"], key: "K" });
  assert.deepEqual(M.parseCombo("Win+Shift+S"), { mods: ["Shift", "Win"], key: "S" });
  assert.equal(M.comboText(M.parseCombo("Ctrl+Alt+k")), "Ctrl + Alt + K", "single-letter shortcuts have canonical casing");
});
test("cleaning imported data: identical to the website", () => {
  const raw = { name: "x".repeat(50), macros: [mac({ enabled: true }), mac({ id: "m2", enabled: true, trigger: { type: "keys", combo: "K" } }), mac({ id: "m3", name: "y".repeat(60), steps: [{ type: "text", text: "z".repeat(700), extra: 1 }] })],
    remaps: [{ id: "r1", kind: "key", from: "A", to: "B" }, { id: "r2", kind: "key", from: "A", to: "A" }, { id: "r3", kind: "pad", from: 1, to: 2 }] };
  const ours = M.clean(raw), theirs = JSON.parse(JSON.stringify(W.clean(raw)));
  assert.deepEqual(ours, theirs);
  assert.equal(ours.macros[1].enabled, false, "a macro that breaks a rule is switched off");
  const duplicated = { macros: [mac({ id: "same" }), mac({ id: "same", trigger: { type: "keys", combo: "Ctrl+Alt+L" } })],
    remaps: [{ id: "same-remap", kind: "key", from: "A", to: "B" }, { id: "same-remap", kind: "key", from: "C", to: "D" }] };
  const repaired = M.clean(duplicated);
  assert.equal(new Set(repaired.macros.map((x) => x.id)).size, 2, "duplicate macro IDs are repaired");
  assert.equal(new Set(repaired.remaps.map((x) => x.id)).size, 2, "duplicate remap IDs are repaired");
  assert.equal(repaired.macros[0].id, "same", "the first valid macro ID is preserved");
  assert.equal(repaired.remaps[0].id, "same-remap", "the first valid remap ID is preserved");
  // Generated IDs are intentionally random; compare the repaired profile shape and
  // data while normalizing every ID, including a missing ID in the first position.
  const comparable = (profile) => ({
    ...profile,
    macros: profile.macros.map((m, i) => ({ ...m, id: `macro-id-${i}` })),
    remaps: profile.remaps.map((r, i) => ({ ...r, id: `remap-id-${i}` })),
  });
  assert.deepEqual(comparable(repaired), comparable(JSON.parse(JSON.stringify(W.clean(duplicated)))),
    "website and desktop preserve the same data and both replace duplicate IDs");
  const missingIds = { macros: [mac({ id: undefined }), mac({ id: null }), mac({ id: 42 })],
    remaps: [{ kind: "key", from: "A", to: "B" }, { id: null, kind: "key", from: "C", to: "D" }] };
  const repairedMissing = M.clean(missingIds);
  for (const id of [...repairedMissing.macros.map((x) => x.id), ...repairedMissing.remaps.map((x) => x.id)]) {
    assert.equal(typeof id, "string", "missing and non-string IDs are replaced with strings");
    assert.notEqual(id, "undefined", "missing IDs never become the literal word undefined");
  }
  assert.equal(new Set(repairedMissing.macros.map((x) => x.id)).size, 3);
  assert.equal(new Set(repairedMissing.remaps.map((x) => x.id)).size, 2);
  const websiteMissing = JSON.parse(JSON.stringify(W.clean(missingIds)));
  assert.deepEqual(comparable(repairedMissing), comparable(websiteMissing), "website and desktop repair missing IDs consistently");
});
test("files: website exports open in Lio Hub, and Lio Hub exports open on the website", () => {
  const profile = { name: "Work", macros: [mac({}), mac({ id: "m2", name: "Sign-off", trigger: { type: "keys", combo: "Ctrl+Alt+G" }, steps: [{ type: "text", text: "Thanks," }, { type: "keys", combo: "Enter" }] })], remaps: [{ id: "r1", kind: "key", from: "Ctrl+A", to: "Ctrl+B" }] };
  const fromWebsite = M.importText(W.fullApi.exportText(profile));
  assert.ok(fromWebsite.ok); assert.deepEqual(fromWebsite.profile, M.clean(profile));
  assert.ok(M.importText("\uFEFF" + M.exportText(profile)).ok, "desktop imports BOM files");
  assert.ok(W.fullApi.importText("\uFEFF" + M.exportText(profile)).ok, "website imports BOM files");
  assert.match(W.fullApi.importText("x".repeat(1_000_001)).error, /too large/);
  assert.match(W.fullApi.importText(JSON.stringify({ format: "lio-macro-studio", version: 99, profile: {} })).error, /newer version/);
  for (const version of [0, -1, 1.5, "1", null]) {
    const invalid = JSON.stringify({ format: "lio-macro-studio", version, profile: {} });
    assert.match(M.importText(invalid).error, /version/i, `desktop rejects malformed version ${JSON.stringify(version)}`);
    assert.match(W.fullApi.importText(invalid).error, /version/i, `website rejects malformed version ${JSON.stringify(version)}`);
  }
  const legacy = JSON.stringify({ format: "lio-macro-studio", profile: {} });
  assert.equal(M.importText(legacy).ok, true, "desktop keeps accepting legacy exports with no version field");
  assert.equal(W.fullApi.importText(legacy).ok, true, "website keeps accepting legacy exports with no version field");
  const onWebsite = W.fullApi.importText(M.exportText(profile));
  assert.ok(onWebsite.ok); assert.deepEqual(JSON.parse(JSON.stringify(onWebsite.profile)), M.clean(profile));
  assert.equal(JSON.parse(M.exportText(profile)).format, "lio-macro-studio");
  assert.equal(M.clean(profile).remaps.length, 1, "remaps made on the website are kept");
});
test("files: bad, foreign, newer and oversized files are refused with clear messages", () => {
  assert.match(M.importText("not json").error, /isn't a Lio Macro Studio export/);
  assert.match(M.importText(JSON.stringify({ format: "other", profile: {} })).error, /isn't a Lio Macro Studio export/);
  assert.match(M.importText(JSON.stringify({ format: "lio-macro-studio", version: 99, profile: {} })).error, /newer version/);
  assert.match(M.importText("x".repeat(1_000_001)).error, /too large/);
  const r = M.importText(JSON.stringify({ format: "lio-macro-studio", version: 1, profile: { macros: [mac({ trigger: { type: "keys", combo: "W" } })] } }));
  assert.ok(r.ok); assert.equal(r.disabled, 1, "imported but flagged as needing a fix");
  assert.equal(M.safeFileName("../My macros:*"), "My macros.lio-macros.json");
});
test("macro duration: every step contributes to the 30-second limit on desktop and website", () => {
  const longText = "x".repeat(500);
  const withinLimit = mac({ steps: Array.from({ length: 10 }, () => ({ type: "text", text: longText })) });
  const overLimit = mac({ steps: [...withinLimit.steps, { type: "keys", combo: "Ctrl+C" }] });
  assert.deepEqual(M.validate(withinLimit), [], "ten maximum-length text steps total exactly 30 seconds");
  assert.match(M.validate(overLimit).join(" "), /finish within 30 seconds/, "the extra key step exceeds the full macro duration");
  assert.deepEqual(JSON.parse(JSON.stringify(W.validate(withinLimit))), [], "website accepts the same 30-second boundary");
  assert.match(W.validate(overLimit).join(" "), /finish within 30 seconds/, "website rejects the same over-limit macro");
});

test("timeline: waits use their exact time; blocks are in order; total adds up", () => {
  const m = mac({ steps: [{ type: "keys", combo: "Ctrl+C" }, { type: "wait", ms: 750 }, { type: "text", text: "hello" }, { type: "open", target: "notepad" }] });
  assert.deepEqual(M.timeline(m).map((t) => [t.start, t.duration]), [[0, 120], [120, 750], [870, 200], [1070, 600]]);
  assert.equal(M.totalDuration(m), 1670);
  assert.deepEqual(M.move(["a", "b", "c", "d"], 0, 2), ["b", "c", "a", "d"]);
  assert.deepEqual(M.move(["a", "b"], 0, 5), ["a", "b"], "out of range does nothing");
  assert.equal(M.describeStep({ type: "keys", combo: "Ctrl+Shift+S" }), "Press Ctrl + Shift + S");
  assert.equal(M.describeTrigger({ type: "pad", buttons: [16, 8] }), "Home / PS + View / Share");
});
test("undo / redo: every change can be undone and redone; no-ops aren't steps; limit 100", () => {
  const hst = createHistory({ n: 0 });
  assert.equal(hst.commit({ n: 0 }), false);
  hst.commit({ n: 1 }); hst.commit({ n: 2 });
  assert.deepEqual(hst.undo(), { n: 1 }); assert.deepEqual(hst.undo(), { n: 0 }); assert.equal(hst.undo(), null);
  assert.deepEqual(hst.redo(), { n: 1 }); hst.commit({ n: 9 });
  assert.equal(hst.canRedo(), false, "a new change clears redo");
  const x = hst.get(); x.n = 123; assert.deepEqual(hst.get(), { n: 9 }, "snapshots can't be changed from outside");
  const big = createHistory(0); for (let i = 1; i <= 150; i++) big.commit(i);
  let undos = 0; while (big.undo() !== null) undos++; assert.equal(undos, 100);
});
test("storage access: blocked localStorage getters do not crash Macro Studio", () => {
  const blocked = Object.defineProperty({}, "localStorage", { get() { throw new Error("storage disabled"); } });
  assert.equal(getStorage(blocked), null);
  assert.deepEqual(loadLibrary(getStorage(blocked)), { profiles: [M.blankProfile()], active: 0 });
  assert.equal(saveLibrary(getStorage(blocked), { profiles: [M.blankProfile()], active: 0 }), false);
  assert.equal(getStorage({ localStorage: { getItem() {}, setItem: "not a function" } }), null);
  assert.equal(getStorage({ get localStorage() { return { get getItem() { throw new Error("blocked method"); } }; } }), null);
  assert.deepEqual(loadLibrary({ getItem() { throw new Error("read blocked"); } }), { profiles: [M.blankProfile()], active: 0 });
  assert.equal(saveLibrary({ setItem() { throw new Error("write blocked"); } }, { profiles: [M.blankProfile()], active: 0 }), false);
});

test("new profile names are unique ignoring case and remain within the name limit", () => {
  const profiles = [M.blankProfile("Work"), M.blankProfile("Work (2)"), M.blankProfile("Archive")];
  assert.equal(uniqueProfileName(profiles, "work"), "work (3)");
  assert.equal(uniqueProfileName(profiles, "ARCHIVE"), "ARCHIVE (2)");
  assert.equal(uniqueProfileName(profiles, "Fresh"), "Fresh");
  assert.equal(uniqueProfileName(profiles, "  New\n\tProfile  "), "New Profile");
  assert.ok(uniqueProfileName(profiles, "x".repeat(40)).length <= 40);
});

test("renaming can exclude the current profile but not collide with another profile", () => {
  const profiles = [M.blankProfile("Work"), M.blankProfile("Archive"), M.blankProfile("Notes")];
  const activeIndex = 1;
  const others = profiles.filter((_, i) => i !== activeIndex);
  assert.equal(uniqueProfileName(others, "Archive"), "Archive");
  assert.equal(uniqueProfileName(others, "work"), "work (2)");
});

test("profiles: saved on this computer; damaged data is repaired; free vs full limits match the website", () => {
  const store = new Map(); const storage = { getItem: (k) => store.get(k) ?? null, setItem: (k, v) => store.set(k, v) };
  assert.deepEqual(loadLibrary(storage), { profiles: [M.blankProfile()], active: 0 });
  const lib = { profiles: [M.blankProfile("A"), { name: "B", macros: [mac({})], remaps: [] }], active: 1 };
  assert.ok(saveLibrary(storage, lib)); assert.deepEqual(loadLibrary(storage), sanitizeLibrary(lib));
  const damaged = { profiles: [{ name: "Broken", macros: [{ name: "bad", category: "gaming", enabled: true, trigger: { type: "keys", combo: "W" }, steps: [{ type: "keys", combo: "W" }] }], remaps: [{ kind: "key", from: "A", to: "A" }] }], active: 0 };
  assert.ok(saveLibrary(storage, damaged));
  const repaired = loadLibrary(storage);
  assert.equal(repaired.profiles[0].macros[0].enabled, false, "invalid macros are disabled before saving");
  assert.equal(repaired.profiles[0].remaps.length, 0, "invalid remaps are dropped before saving");
  const malformedPad = M.clean({ macros: [{ name: "Pad", category: "accessibility", enabled: true, trigger: { type: "pad", buttons: "not-an-array" }, steps: [{ type: "keys", combo: "Enter" }] }] });
  assert.deepEqual(malformedPad.macros[0].trigger.buttons, [], "malformed controller button lists are repaired");
  assert.equal(malformedPad.macros[0].enabled, false, "repaired invalid controller triggers are disabled");
  assert.equal(saveLibrary(null, lib), false, "missing storage is not reported as a successful save");
  store.set(KEY, "{broken"); assert.equal(loadLibrary(storage).profiles.length, 1);
  assert.equal(sanitizeLibrary({ profiles: [M.blankProfile()], active: 7 }).active, 0);
  const named = sanitizeLibrary({ profiles: [M.blankProfile("Work"), M.blankProfile("Work"), M.blankProfile(""), M.blankProfile("Work (2)")], active: 2 });
  assert.deepEqual(named.profiles.map((p) => p.name), ["Work", "Work (2)", "Imported macros", "Work (2) (2)"],
    "duplicate and blank saved profile names are repaired without losing profiles");
  assert.equal(named.active, 2, "repairing names does not change the active profile");
  const cleanedNames = sanitizeLibrary({ profiles: [M.blankProfile("  Work\n\tSpace  ")] });
  assert.equal(cleanedNames.profiles[0].name, "Work Space", "profile names collapse control characters and repeated whitespace");
  const caseNames = sanitizeLibrary({ profiles: [M.blankProfile("Work"), M.blankProfile("work"), M.blankProfile("WORK")] });
  assert.deepEqual(caseNames.profiles.map((p) => p.name), ["Work", "work (2)", "WORK (3)"],
    "profile names differing only by letter case are repaired too");
  const oversized = sanitizeLibrary({ profiles: Array.from({ length: 55 }, (_, i) => M.blankProfile(`Profile ${i + 1}`)), active: 54 });
  assert.equal(oversized.profiles.length, 50, "saved libraries are capped at the supported profile limit");
  assert.equal(oversized.active, 0, "an active index beyond the repaired profile list falls back safely");
  const free = limits(false), full = limits(true);
  assert.equal(canAddProfile({ profiles: Array.from({ length: 50 }, () => M.blankProfile()), active: 0 }, full), false,
    "full accounts cannot exceed the 50-profile storage limit");
  assert.deepEqual([free.maxMacros, free.maxProfiles, free.importExport], [3, 1, false]);
  assert.equal(full.importExport, true);
  const three = { profiles: [{ name: "x", macros: [mac({}), mac({ id: "b" }), mac({ id: "c" })], remaps: [] }], active: 0 };
  assert.equal(canAddMacro(three, free), false); assert.equal(canAddMacro(three, full), true);
  assert.equal(canAddProfile(three, free), false); assert.equal(canAddProfile(three, full), true);
  assert.equal(macroCount(null), 0);
  assert.equal(canAddMacro(null, full), false);
  assert.equal(canAddMacro({ profiles: [], active: 0 }, full), false);
  assert.equal(canAddProfile(null, full), false);
});
test("macro validation safely ignores malformed profile collections", () => {
  const valid = mac();
  for (const malformed of [null, undefined, {}, "not a profile list", 42]) {
    assert.deepEqual(M.validate(valid, malformed), M.validate(valid, []), "desktop validation treats a non-array profile list as empty");
    assert.deepEqual(JSON.parse(JSON.stringify(W.validate(valid, malformed))), JSON.parse(JSON.stringify(W.validate(valid, []))), "website validation treats a non-array profile list as empty");
  }
});

test("preview eligibility: invalid and empty macros are refused with a clear first error", () => {
  assert.equal(previewError(mac()), null, "a valid macro can be previewed");
  assert.match(previewError(mac({ steps: [] })), /Add at least one step/);
  assert.match(previewError(mac({ trigger: { type: "keys", combo: "W" } })), /must use Ctrl, Alt or Win/);
  const duplicate = mac({ id: "other" });
  assert.match(previewError(mac(), [mac(), duplicate]), /already uses this shortcut/);
  assert.match(previewError(null), /macro is invalid/);
  let scheduled = 0;
  assert.throws(() => startPreview(mac({ steps: [] }), { setTimer: () => { scheduled++; return scheduled; } }), /Add at least one step/);
  assert.equal(scheduled, 0, "invalid macros are rejected before any preview timers are scheduled");
  assert.throws(() => startPreview(mac(), { all: [mac({ id: "duplicate" })] }), /already uses this shortcut/);
});

test("preview: follows the timeline, caps long waits, and Stop ends it at once", () => {
  const m = mac({ steps: [{ type: "keys", combo: "Ctrl+C" }, { type: "wait", ms: 8000 }, { type: "text", text: "hi" }] });
  const plan = previewPlan(m);
  assert.deepEqual(plan.map((p) => p.at), [0, 120, 120 + PREVIEW_CAP]);
  assert.equal(plan[0].text, "Press Ctrl + C");
  const timers = []; const fired = []; let done = null;
  const run = startPreview(m, { onStep: (i) => fired.push(i), onDone: (s) => { done = s; }, setTimer: (fn, ms) => { timers.push({ fn, ms }); return timers.length; }, clearTimer: (id) => { timers[id - 1].cleared = true; } });
  timers.filter((t) => t.ms <= 120).forEach((t) => t.fn());
  assert.deepEqual(fired, [0, 1]);
  run.stop(); assert.equal(done, true);
  assert.ok(timers.every((t) => t.cleared), "nothing else runs after Stop");
  const pending = []; const neverFired = [];
  const early = startPreview(m, { onStep: (i) => neverFired.push(i), onDone: () => {},
    setTimer: (fn, ms) => { pending.push({ fn, ms }); return pending.length; },
    clearTimer: (id) => { pending[id - 1].cleared = true; } });
  early.stop();
  // Simulate a timer callback already queued by the event loop before clearTimeout ran.
  pending.find((t) => t.ms === 0).fn();
  pending.filter((t) => !t.cleared).forEach((t) => t.fn());
  assert.deepEqual(neverFired, [], "stopping immediately prevents every scheduled step, even a callback already queued");
  assert.ok(pending.every((t) => t.cleared), "immediate Stop clears every scheduled timer");
});
test("preview: a failing step callback stops and reports the error", () => {
  const timers = []; const cleared = []; const errors = []; let done = null;
  startPreview(mac(), {
    onStep: () => { throw new Error("preview UI failed"); },
    onDone: (stopped) => { done = stopped; },
    onError: (error) => errors.push(error.message),
    setTimer: (fn, ms) => { timers.push({ fn, ms }); return timers.length; },
    clearTimer: (id) => cleared.push(id),
  });
  assert.doesNotThrow(() => timers.find((timer) => timer.ms === 0).fn());
  assert.equal(done, true, "callback failure reports a stopped preview");
  assert.deepEqual(errors, ["preview UI failed"], "the error is surfaced through onError");
  assert.deepEqual(cleared, [1, 2], "all scheduled timers are cancelled");
  timers.filter((timer) => timer.ms !== 0).forEach((timer) => timer.fn());
  assert.equal(errors.length, 1, "later callbacks cannot report duplicate errors");
});

test("preview: partial timer setup is cleaned up when the scheduler throws", () => {
  const scheduled = []; const cleared = []; const steps = []; let calls = 0;
  assert.throws(() => startPreview(mac(), {
    onStep: (i) => steps.push(i), onDone: () => {},
    setTimer: (fn) => { calls++; if (calls === 2) throw new Error("timer unavailable"); scheduled.push(fn); return calls; },
    clearTimer: (id) => cleared.push(id),
  }), /timer unavailable/);
  assert.deepEqual(cleared, [1], "the timer already created is cancelled");
  scheduled[0]();
  assert.deepEqual(steps, [], "a queued callback cannot run after setup failed");
});
test("keyboard shortcuts: editor keys work, but typing in a text box keeps its own keys", () => {
  const k = (key, o = {}) => ({ key, ctrlKey: false, shiftKey: false, altKey: false, metaKey: false, ...o });
  assert.equal(actionFor(k("z", { ctrlKey: true })), "undo");
  assert.equal(actionFor(k("y", { ctrlKey: true })), "redo");
  assert.equal(actionFor(k("Z", { ctrlKey: true, shiftKey: true })), "redo");
  assert.equal(actionFor(k("Enter", { ctrlKey: true })), "preview");
  assert.equal(actionFor(k("Delete")), "deleteStep");
  assert.equal(actionFor(k("ArrowLeft", { ctrlKey: true })), "moveLeft");
  assert.equal(actionFor(k("?", { shiftKey: true })), "help");
  assert.equal(actionFor(k("Delete"), { typing: true }), null, "Delete edits the text");
  assert.equal(actionFor(k("?", { shiftKey: true }), { typing: true }), null);
  assert.equal(actionFor(k("ArrowLeft", { ctrlKey: true }), { typing: true }), null, "Ctrl+arrows move the text cursor");
  assert.equal(actionFor(k("z", { ctrlKey: true }), { typing: true }), "undo");
  assert.equal(actionFor(k("Escape"), { typing: true }), "stop");
  assert.equal(actionFor(k("a")), null);
  assert.equal(actionFor(null), null, "missing events are ignored");
  assert.equal(actionFor(undefined), null, "undefined events are ignored");
  assert.equal(actionFor({ key: null }), null, "events without a string key are ignored");
  assert.equal(actionFor({ key: "" }), null, "events with an empty key are ignored");
  assert.equal(actionFor(k("Enter", { ctrlKey: true, isComposing: true })), null, "IME composition keeps Ctrl+Enter");
  assert.equal(actionFor(k("Escape", { isComposing: true })), null, "IME composition keeps Escape");
  assert.equal(actionFor(k("z", { ctrlKey: true, keyCode: 229 })), null, "legacy IME composition key code is ignored");
});
test("held keys do not repeat destructive or preview editor actions", () => {
  for (const action of ["preview", "new", "duplicate", "deleteStep"]) {
    assert.equal(shouldRunEditorAction(action, { repeat: true }), false, `${action} is one-shot`);
    assert.equal(shouldRunEditorAction(action, { repeat: false }), true, `${action} works on a fresh press`);
  }
  assert.equal(shouldRunEditorAction("undo", { repeat: true }), true, "undo may repeat normally");
  assert.equal(shouldRunEditorAction("stop", { repeat: true }), true, "stop remains safe to repeat");
  assert.equal(shouldRunEditorAction(null, { repeat: false }), false);
});

test("macro trigger shortcuts ignore key repeat and IME composition", () => {
  assert.equal(shouldTriggerMacro({ key: "K" }), true);
  assert.equal(shouldTriggerMacro({ key: "K", repeat: false }), true);
  assert.equal(shouldTriggerMacro({ key: "K", repeat: true }), false, "holding a shortcut cannot repeatedly toggle the preview");
  assert.equal(shouldTriggerMacro({ key: "K", isComposing: true }), false, "IME composition never fires a macro trigger");
  assert.equal(shouldTriggerMacro({ key: "K", keyCode: 229 }), false, "legacy IME composition key code is ignored");
  assert.equal(shouldTriggerMacro(null), false);
});

test("timeline keyboard navigation supports arrows, Home and End without trapping modified keys", () => {
  const key = (name, extra = {}) => ({ key: name, ctrlKey: false, metaKey: false, altKey: false, ...extra });
  assert.equal(timelineTargetFor(key("ArrowRight"), 0, 4), 1);
  assert.equal(timelineTargetFor(key("ArrowLeft"), 2, 4), 1);
  assert.equal(timelineTargetFor(key("Home"), 3, 4), 0);
  assert.equal(timelineTargetFor(key("End"), 0, 4), 3);
  assert.equal(timelineTargetFor(key("ArrowLeft"), 0, 4), 0, "left navigation stays at the first step");
  assert.equal(timelineTargetFor(key("ArrowRight"), 3, 4), 3, "right navigation stays at the last step");
  assert.equal(timelineTargetFor(key("End"), 0, 0), null, "an empty timeline has no target");
  assert.equal(timelineTargetFor(key("Home", { ctrlKey: true }), 2, 4), null, "modified shortcuts keep their editor meaning");
  assert.equal(timelineTargetFor(key("ArrowRight", { altKey: true }), 0, 4), null);
  assert.equal(timelineTargetFor(key("Escape"), 0, 4), null);
  assert.equal(timelineTargetFor(key("Home"), -1, 4), null, "negative selected indexes are ignored");
  assert.equal(timelineTargetFor(key("End"), 4, 4), null, "out-of-range selected indexes are ignored");
  assert.equal(timelineTargetFor(key("Home"), 0, 1.5), null, "invalid timeline lengths are ignored");
  assert.equal(timelineTargetFor(null, 0, 4), null, "missing keyboard events are ignored");
});
test("timeline reorder target validates selection and prevents moving beyond either edge", () => {
  assert.equal(timelineReorderTargetFor(1, -1, 4), 0);
  assert.equal(timelineReorderTargetFor(1, 1, 4), 2);
  assert.equal(timelineReorderTargetFor(0, -1, 4), null, "first step cannot move earlier");
  assert.equal(timelineReorderTargetFor(3, 1, 4), null, "last step cannot move later");
  assert.equal(timelineReorderTargetFor(null, 1, 4), null);
  assert.equal(timelineReorderTargetFor(4, -1, 4), null);
  assert.equal(timelineReorderTargetFor(0, 1, 0), null);
  assert.equal(timelineReorderTargetFor(0, 2, 4), null, "only one-step moves are supported");
  assert.equal(timelineReorderTargetFor(0, 0, 4), null, "zero is not a direction");
});

test("timeline focus restoration falls back safely after a step is removed", () => {
  assert.equal(timelineFocusIndexFor(2, 2, 4), 2, "keeps the previously focused step when it remains");
  assert.equal(timelineFocusIndexFor(3, 2, 3), 2, "uses the clamped selection when the focused final step was removed");
  assert.equal(timelineFocusIndexFor(null, 1, 3), 1, "uses the current selection when focus was elsewhere");
  assert.equal(timelineFocusIndexFor(null, null, 3), 0, "falls back to the first step");
  assert.equal(timelineFocusIndexFor(0, 0, 0), null, "empty timelines have no focus target");
});

test("timeline roving Tab stop keeps only the selected option tabbable", () => {
  assert.deepEqual([0, 1, 2, 3].map((i) => timelineTabIndexFor(i, 2, 4)), [-1, -1, 0, -1]);
  assert.deepEqual([0, 1, 2].map((i) => timelineTabIndexFor(i, null, 3)), [0, -1, -1], "empty selection falls back to the first step");
  assert.deepEqual([0, 1, 2].map((i) => timelineTabIndexFor(i, 8, 3)), [0, -1, -1], "removed selection falls back to the first step");
  assert.equal(timelineTabIndexFor(0, 0, 0), -1, "an empty timeline has no tabbable option");
  assert.equal(timelineTabIndexFor(-1, 0, 3), -1, "invalid option indexes are excluded");
});

test("shortcut recorder ignores AltGraph so typed characters are not captured as shortcuts", () => {
  const event = { key: "@", ctrlKey: true, altKey: true, shiftKey: false, metaKey: false, getModifierState: (name) => name === "AltGraph" };
  assert.equal(M.fromEvent(event), null);
  for (const malformed of [null, undefined, {}, { key: null }, { key: "" }]) {
    assert.equal(M.fromEvent(malformed), null, "desktop shortcut parsing ignores malformed events");
    assert.equal(W.fromEvent(malformed), null, "website shortcut parsing ignores malformed events");
  }
  for (const malformed of [
    { key: "K", getModifierState: true },
    { key: "K", getModifierState: () => { throw new Error("unavailable"); } },
  ]) {
    assert.equal(M.fromEvent(malformed), null, "desktop parsing fails closed on invalid modifier state");
    assert.equal(W.fromEvent(malformed), null, "website parsing fails closed on invalid modifier state");
  }
  const ordinary = { key: "K", ctrlKey: true, altKey: true, shiftKey: false, metaKey: false, getModifierState: () => false };
  assert.deepEqual(M.fromEvent(ordinary), { mods: ["Ctrl", "Alt"], key: "K" });
  assert.equal(W.fromEvent(event), null, "website recorder also ignores AltGraph");
  assert.deepEqual(M.fromEvent(ordinary), JSON.parse(JSON.stringify(W.fromEvent(ordinary))));
});

test("preview: completion callback failures are reported after cleanup", () => {
  const timers = []; const cleared = []; const errors = [];
  startPreview(mac(), {
    onDone: () => { throw new Error("completion UI failed"); },
    onError: (error) => errors.push(error.message),
    setTimer: (fn, ms) => { timers.push({ fn, ms }); return timers.length; },
    clearTimer: (id) => cleared.push(id),
  });
  const completion = timers.find((timer) => timer.ms === 120);
  assert.doesNotThrow(() => completion.fn());
  assert.deepEqual(cleared, [1, 2], "all timers are cleared before completion errors are reported");
  assert.deepEqual(errors, ["completion UI failed"]);
  timers.filter((timer) => timer !== completion).forEach((timer) => timer.fn());
  assert.deepEqual(errors, ["completion UI failed"], "completion failure is reported only once");
});

test("preview: a failing error reporter cannot break timer cleanup", () => {
  const timers = []; const cleared = []; let done = null;
  startPreview(mac(), {
    onStep: () => { throw new Error("step failed"); },
    onDone: (stopped) => { done = stopped; },
    onError: () => { throw new Error("error reporter failed"); },
    setTimer: (fn, ms) => { timers.push({ fn, ms }); return timers.length; },
    clearTimer: (id) => cleared.push(id),
  });
  assert.doesNotThrow(() => timers.find((timer) => timer.ms === 0).fn());
  assert.equal(done, true, "the preview remains stopped after an error reporter failure");
  assert.deepEqual(cleared, [1, 2], "all scheduled timers are still cleared");
  timers.filter((timer) => timer.ms !== 0).forEach((timer) => assert.doesNotThrow(() => timer.fn()));
});

test("preview: one failed timer cancellation does not block the remaining cleanup", () => {
  const timers = []; const attempted = []; let done = null;
  const run = startPreview(mac(), {
    onDone: (stopped) => { done = stopped; },
    setTimer: (fn, ms) => { timers.push({ fn, ms }); return timers.length; },
    clearTimer: (id) => { attempted.push(id); if (id === 1) throw new Error("timer already gone"); },
  });
  assert.doesNotThrow(() => run.stop());
  assert.equal(done, true, "Stop still completes when a host timer cannot be cancelled");
  assert.deepEqual(attempted, [1, 2], "cleanup attempts every scheduled timer");
  assert.doesNotThrow(() => timers.forEach((timer) => timer.fn()));
});

test("preview: natural completion clears queued timers and cannot finish twice", () => {
  const timers = []; const cleared = []; const fired = []; const done = [];
  startPreview(mac({ steps: [
    { type: "keys", combo: "Ctrl+C" },
    { type: "wait", ms: 500 },
    { type: "text", text: "done" },
  ] }), {
    onStep: (i) => fired.push(i),
    onDone: (stopped) => done.push(stopped),
    setTimer: (fn, ms) => { timers.push({ fn, ms }); return timers.length; },
    clearTimer: (id) => cleared.push(id),
  });
  const completion = timers[timers.length - 1];
  const plan = previewPlan(mac({ steps: [
    { type: "keys", combo: "Ctrl+C" },
    { type: "wait", ms: 500 },
    { type: "text", text: "done" },
  ] }));
  const expectedEnd = plan[plan.length - 1].at + plan[plan.length - 1].duration;
  assert.equal(completion.ms, expectedEnd, "the final timer uses the planned preview duration");
  timers.slice(0, -1).forEach((timer) => timer.fn());
  assert.deepEqual(fired, [0, 1, 2], "each timeline step runs before natural completion");
  completion.fn();
  assert.deepEqual(done, [false], "natural completion reports success once");
  assert.deepEqual(cleared, [1, 2, 3, 4], "completion cancels every scheduled callback");
  timers.forEach((timer) => timer.fn());
  completion.fn();
  assert.deepEqual(fired, [0, 1, 2], "callbacks already queued cannot run again after completion");
  assert.deepEqual(done, [false], "repeated completion callbacks are ignored");
});

test("timeline options expose position and keyboard shortcuts to assistive technology", () => {
  const source = readFileSync(path.join(REPO, "hub/ui/js/modules/macro-studio/index.js"), "utf8");
  assert.match(source, /"aria-posinset": String\(it\.index \+ 1\)/, "each option announces its one-based position");
  assert.match(source, /"aria-setsize": String\(items\.length\)/, "each option announces the timeline size");
  assert.match(source, /"aria-keyshortcuts": "ArrowLeft ArrowRight Home End Control\+ArrowLeft Control\+ArrowRight"/, "each option announces supported navigation and reorder keys");
  assert.match(source, /role: "listbox", "aria-label": "Macro timeline", "aria-orientation": "horizontal"/, "the timeline has a named horizontal listbox role");
});

test("step inspector controls have step-specific accessible names", () => {
  const source = readFileSync(path.join(REPO, "hub/ui/js/modules/macro-studio/index.js"), "utf8");
  assert.match(source, /"aria-label": `Move step \$\{i \+ 1\} earlier`/, "earlier control identifies its step");
  assert.match(source, /"aria-label": `Move step \$\{i \+ 1\} later`/, "later control identifies its step");
  assert.match(source, /"aria-label": `Delete step \$\{i \+ 1\}`/, "delete control identifies its step");
});


test("profile selector and selected-step inspector have explicit accessible labels", () => {
  const source = readFileSync(path.join(REPO, "hub/ui/js/modules/macro-studio/index.js"), "utf8");
  assert.match(source, /id: "ms-profile-select", "data-test": "profile-select"/);
  assert.match(source, /for: "ms-profile-select", text: "Profile"/);
  assert.match(source, /role: "region", "aria-labelledby": "ms-step-heading"/);
  assert.match(source, /id: "ms-step-heading", text: `Step/);
});
