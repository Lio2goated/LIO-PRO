// node --test tests/unit/
import { test } from "node:test";
import assert from "node:assert/strict";
import { createRegistry, validateModule } from "../../ui/js/core/registry.js";
import { parseRoute, resolveRoute, routeHref } from "../../ui/js/core/router.js";
import { createStore, sanitize, DEFAULTS } from "../../ui/js/core/store.js";
import { FEATURES, PLATFORMS, LEVELS, support, canUse, note } from "../../ui/js/core/capabilities.js";
import { isLioLink, createBridge } from "../../ui/js/core/bridge.js";
import modules from "../../ui/js/modules/index.js";
import { MACRO_RULES } from "../../ui/js/modules/macro-studio/index.js";

const mod = (o = {}) => ({ id: "test-mod", name: "Test", group: "main", order: 1, icon: "<svg></svg>", status: "ready", summary: "x", mount() {}, ...o });

// ---------- registry ----------
test("all shipped modules are valid and unique", () => {
  const r = createRegistry(modules);
  assert.deepEqual(r.all().map((m) => m.id), ["home", "lio-tweaks", "macro-studio", "lio-controller", "lio-keyboard", "lio-mouse", "settings"]);
  assert.deepEqual(r.group("devices").map((m) => m.id), ["lio-controller", "lio-keyboard", "lio-mouse"]);
});
test("modules are honest about their status", () => {
  const r = createRegistry(modules);
  assert.deepEqual(r.all().filter((m) => m.status === "ready").map((m) => m.id), ["home", "lio-tweaks", "macro-studio", "settings"]);
  assert.match(r.get("macro-studio").summary, /later update/, "says running macros in other apps isn't included yet");
  for (const id of ["lio-controller", "lio-keyboard", "lio-mouse"]) assert.equal(r.get(id).status, "planned", id);
});
test("invalid modules are rejected with a clear reason", () => {
  assert.match(validateModule(mod({ id: "Bad ID" }))[0], /lowercase/);
  assert.ok(validateModule(mod({ group: "x" })).some((p) => /group/.test(p)));
  assert.ok(validateModule(mod({ status: "done" })).some((p) => /status/.test(p)));
  assert.ok(validateModule(mod({ mount: null })).some((p) => /mount/.test(p)));
  assert.ok(validateModule(mod({ icon: "<img>" })).some((p) => /svg/.test(p)));
  assert.ok(validateModule(mod({ status: "in-development" })).some((p) => /phase/.test(p)));
  assert.ok(validateModule(mod({ features: ["teleport"] })).some((p) => /unknown feature/.test(p)));
  assert.throws(() => createRegistry([mod(), mod()]), /Duplicate/);
  assert.throws(() => createRegistry([mod({ name: "" })]), /invalid/);
});
test("registry entries can't be changed after loading", () => {
  const r = createRegistry([mod()]);
  assert.throws(() => { "use strict"; r.get("test-mod").status = "planned"; });
});

// ---------- router ----------
test("routes: only #/<module-id>; anything else falls back to the start page", () => {
  const r = createRegistry(modules);
  assert.equal(parseRoute("#/macro-studio"), "macro-studio");
  assert.equal(parseRoute("#/settings/"), "settings");
  for (const bad of ["", "#", "#/", "#/Settings", "#/../x", "#/settings?x=1", "javascript:alert(1)", "#/<img>"]) assert.equal(parseRoute(bad), null, bad);
  assert.deepEqual(resolveRoute("#/lio-mouse", r, "home"), { id: "lio-mouse", unknown: false });
  assert.deepEqual(resolveRoute("#/nope", r, "home"), { id: "home", unknown: true });
  assert.deepEqual(resolveRoute("", r, "settings"), { id: "settings", unknown: false });
  assert.deepEqual(resolveRoute("#/", r, "gone"), { id: "home", unknown: false });
  assert.equal(routeHref("home"), "#/home");
});

// ---------- settings store ----------
const memory = () => { const m = new Map(); return { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k), _m: m }; };
test("settings: defaults, save, reload, reset", () => {
  const s = memory();
  const a = createStore(s, ["home", "settings"]);
  assert.deepEqual(a.get(), DEFAULTS);
  a.set({ startPage: "settings", reduceMotion: true });
  const b = createStore(s, ["home", "settings"]);
  assert.deepEqual(b.get(), { ...DEFAULTS, startPage: "settings", reduceMotion: true });
  b.reset();
  assert.deepEqual(createStore(s, ["home", "settings"]).get(), DEFAULTS);
});
test("settings: damaged or tampered values fall back to defaults", () => {
  assert.deepEqual(sanitize("nonsense"), DEFAULTS);
  assert.deepEqual(sanitize({ startPage: "deleted-module", reduceMotion: "yes", compactSidebar: 1, extra: "x" }, ["home"]), DEFAULTS);
  const s = memory(); s.setItem("lio-hub:settings:v1", "{not json");
  assert.deepEqual(createStore(s).get(), DEFAULTS);
  const broken = { getItem() { throw new Error("blocked"); }, setItem() { throw new Error("blocked"); }, removeItem() { throw new Error("blocked"); } };
  const st = createStore(broken, ["home", "settings"]);
  assert.equal(st.set({ reduceMotion: true }).reduceMotion, true, "keeps working in memory");
});
test("settings: listeners are told about changes", () => {
  const st = createStore(memory(), ["home"]); let seen = null;
  const off = st.subscribe((v) => { seen = v; });
  st.set({ compactSidebar: true }); assert.equal(seen.compactSidebar, true);
  off(); st.set({ compactSidebar: false }); assert.equal(seen.compactSidebar, true);
});

// ---------- capabilities ----------
test("capability matrix is complete and uses known levels", () => {
  for (const [k, f] of Object.entries(FEATURES)) {
    assert.ok(f.label, k);
    for (const p of PLATFORMS) assert.ok(LEVELS.includes(f[p]), `${k}.${p}`);
  }
});
test("capabilities match what each platform really allows", () => {
  assert.equal(support("macros", "windows"), "yes");
  assert.equal(support("macros", "macos"), "partial"); assert.match(note("macros", "macos"), /Accessibility/);
  assert.equal(support("macros", "ios"), "no");
  assert.equal(support("optimizer", "macos"), "no");
  assert.equal(support("optimizer", "windows"), "yes");
  for (const p of PLATFORMS) {
    assert.equal(support("lioDevices", p), "planned", "no device features until devices exist");
    assert.equal(support("account", p), "yes");
  }
  assert.equal(support("macros", "linux"), "no", "developer builds get nothing they can't do");
  assert.equal(canUse("macros", "macos"), true); assert.equal(canUse("lioDevices", "windows"), false);
  assert.throws(() => support("teleport", "windows"), /Unknown feature/);
});

// ---------- links / bridge ----------
test("only liostweaks.netlify.app pages can be opened", () => {
  for (const ok of ["https://liostweaks.netlify.app", "https://liostweaks.netlify.app/", "https://liostweaks.netlify.app/#/guides", "https://liostweaks.netlify.app/?x=1"]) assert.ok(isLioLink(ok), ok);
  for (const bad of ["http://liostweaks.netlify.app/", "https://liostweaks.netlify.app.evil.com", "https://liostweaks.netlify.app@evil.com", "https://evil.com/#https://liostweaks.netlify.app", "javascript:alert(1)", "file:///C:/x", "https://liostweaks.netlify.app/ x", "https://liostweaks.netlify.app/\n", null, 5]) assert.equal(isLioLink(bad), false, String(bad));
});
test("bridge: preview mode in a browser, native calls inside the app", async () => {
  const opened = [];
  const prev = createBridge({ navigator: { userAgent: "Mozilla/5.0 (Windows NT 10.0)" }, open: (u) => opened.push(u) });
  const i = await prev.appInfo();
  assert.equal(prev.native, false); assert.equal(i.preview, true); assert.equal(i.os, "windows"); assert.equal(i.supported, false);
  await prev.openLioLink("https://liostweaks.netlify.app/#/pro"); assert.deepEqual(opened, ["https://liostweaks.netlify.app/#/pro"]);
  await assert.rejects(prev.openLioLink("https://evil.com"), /only opens/);

  const calls = [];
  const nat = createBridge({ __TAURI__: { core: { invoke: async (cmd, args) => { calls.push([cmd, args]); return cmd === "app_info" ? { name: "Lio Hub", version: "0.1.0", os: "windows", arch: "x86_64", supported: true, debug: false } : null; } } } });
  assert.equal(nat.native, true);
  assert.equal((await nat.appInfo()).preview, false);
  await nat.openLioLink("https://liostweaks.netlify.app/");
  await assert.rejects(nat.openLioLink("https://evil.com"));
  assert.deepEqual(calls.map((c) => c[0]), ["app_info", "open_lio_link"], "a bad link never reaches the native side");
});

// ---------- product rules ----------
test("macro safety rules are shown and cover the agreed limits", () => {
  const all = MACRO_RULES.join(" ");
  for (const must of [/blocked while a game is running/i, /turbo/i, /rapid-fire/i, /recoil/i, /never uploaded/i, /Stop/]) assert.match(all, must);
});
