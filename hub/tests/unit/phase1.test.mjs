// Phase 1: account, entitlements, recommendations, engine install, environment safety.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync, statSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createSupabase } from "../../ui/js/core/supabase.js";
import { createAccount, enginePacks, downloadProduct, PRODUCT_NAMES } from "../../ui/js/core/account.js";
import { basicRecommendations, fullRecommendations, sortRecommendations } from "../../ui/js/modules/lio-tweaks/rules.js";
import { installEngine } from "../../ui/js/modules/lio-tweaks/tabs/engine-gate.js";
import { ENVIRONMENTS, ACTIVE_ENVIRONMENT, env } from "../../ui/js/config.js";
import { isLioLink } from "../../ui/js/core/bridge.js";
import { GRANTS } from "../../ui/shared/entitlements.mjs";
import { run as syncCheck } from "../../tools/sync-shared.mjs";

const HUB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const REPO = path.resolve(HUB, "..");

// ---------- a fake Supabase (Auth + REST with row-level security) ----------
function fakeSupabase({ users = {}, profiles = {}, purchases = [], proRows = [], noGiftColumn = false } = {}) {
  const tokens = new Map(); let n = 0; const calls = [];
  const issue = (uid) => { const a = `at-${++n}`, r = `rt-${n}`; tokens.set(a, uid); tokens.set(r, uid); return { access_token: a, refresh_token: r, expires_in: 3600, user: { id: uid, email: users[uid].email } }; };
  const res = (status, body) => ({ ok: status < 400, status, text: async () => JSON.stringify(body) });
  const fetchImpl = async (url, opt) => {
    const u = new URL(url); calls.push(`${opt.method} ${u.pathname}${u.search}`);
    assert.equal(opt.headers.apikey, "sb_publishable_test", "publishable key always sent");
    const body = opt.body ? JSON.parse(opt.body) : null;
    const uidOf = () => tokens.get((opt.headers.Authorization || "").replace("Bearer ", ""));
    if (u.pathname === "/auth/v1/token" && u.searchParams.get("grant_type") === "password") {
      const uid = Object.keys(users).find((k) => users[k].email === body.email && users[k].password === body.password);
      return uid ? res(200, issue(uid)) : res(400, { error: "invalid_grant", error_description: "Invalid login credentials" });
    }
    if (u.pathname === "/auth/v1/token") { const uid = tokens.get(body.refresh_token); return uid ? res(200, issue(uid)) : res(400, { error_description: "Invalid Refresh Token" }); }
    if (u.pathname === "/auth/v1/logout") return res(204, null);
    const uid = uidOf(); if (!uid) return res(401, { message: "JWT expired" });
    if (u.pathname === "/rest/v1/profiles") {
      if (noGiftColumn && u.searchParams.get("select").includes("gift_pro_until")) return res(400, { message: "column profiles.gift_pro_until does not exist" });
      assert.equal(u.searchParams.get("id"), `eq.${uid}`);
      return res(200, profiles[uid] ? [profiles[uid]] : []);
    }
    if (u.pathname === "/rest/v1/purchases") return res(200, purchases.filter((p) => p.user_id === uid).map((p) => ({ product_id: p.product_id })));   // RLS: own rows only
    if (u.pathname === "/rest/v1/pro_content") { const p = profiles[uid]; return res(200, p?.membership === "pro" ? proRows : []); }   // RLS: Pro only
    return res(404, { message: "no route" });
  };
  return { fetchImpl, calls, tokens };
}
const memory = () => { const m = new Map(); return { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k), _m: m }; };
const users = { u1: { email: "free@test.dev", password: "pw1" }, u2: { email: "pro@test.dev", password: "pw2" }, u3: { email: "fps@test.dev", password: "pw3" }, u4: { email: "gift@test.dev", password: "pw4" } };
const db = { users, profiles: { u1: { membership: "free" }, u2: { membership: "pro" }, u3: { membership: "free" }, u4: { membership: "free", gift_pro_until: "9999-12-31T00:00:00Z" } },
  purchases: [{ user_id: "u3", product_id: "fps" }, { user_id: "u1", product_id: "aim" }], proRows: [{ id: "pro-network", kind: "guide", title: "Reduce lag", body: { steps: [["a", "b"]] } }] };
const make = (opts = db, storage = memory()) => {
  const f = fakeSupabase(opts);
  const sb = createSupabase({ url: "https://test.supabase.co", key: "sb_publishable_test", fetchImpl: f.fetchImpl });
  return { f, storage, acc: createAccount({ supabase: sb, envId: "test", storage }) };
};

test("sign in: wrong password gives a clear message and stays signed out", async () => {
  const { acc } = make();
  await assert.rejects(acc.signIn("free@test.dev", "nope", false), (e) => e.code === "invalid_credentials");
  assert.equal(acc.snapshot().status, "signed-out");
  await assert.rejects(acc.signIn("not-an-email", "x"), /email address/);
  await assert.rejects(acc.signIn("free@test.dev", ""), /password/);
});
test("free account: signed in, not Pro, owns Aim Optimizer only, no Optimizer packs", async () => {
  const { acc } = make();
  const s = await acc.signIn("free@test.dev", "pw1", false);
  assert.equal(s.status, "signed-in"); assert.equal(s.pro, false);
  assert.deepEqual(s.products, ["aim"]); assert.deepEqual(s.packs, []);
  assert.ok(s.keys.has("aim") && !s.keys.has("pack:fps"));
});
test("Lio FPS Boost owner unlocks only the FPS pack", async () => {
  const { acc } = make();
  const s = await acc.signIn("fps@test.dev", "pw3", false);
  assert.deepEqual(s.packs, ["fps"]); assert.equal(downloadProduct(s.keys), "fps");
});
test("Pro (paid) and gifted Pro unlock everything, exactly like the server", async () => {
  for (const [email, pw] of [["pro@test.dev", "pw2"], ["gift@test.dev", "pw4"]]) {
    const { acc } = make();
    const s = await acc.signIn(email, pw, false);
    assert.equal(s.pro, true, email);
    assert.deepEqual(s.packs, ["fps", "input", "network"]);
    assert.equal(downloadProduct(s.keys), "ultimate");
  }
});
test("older databases without the gift column still work (same fallback as the website)", async () => {
  const { acc } = make({ ...db, noGiftColumn: true });
  assert.equal((await acc.signIn("pro@test.dev", "pw2", false)).pro, true);
});
test("Pro guides come from the database, which only sends them to Pro members", async () => {
  const a = make(); await a.acc.signIn("pro@test.dev", "pw2", false);
  assert.equal((await a.acc.proGuides()).length, 1);
  const b = make(); await b.acc.signIn("free@test.dev", "pw1", false);
  assert.deepEqual(await b.acc.proGuides(), []);
});
test("keep me signed in: only the refresh token is saved; restore works; sign out clears it", async () => {
  const storage = memory();
  const a = make(db, storage);
  await a.acc.signIn("fps@test.dev", "pw3", true);
  const saved = JSON.parse(storage.getItem("lio-hub:session:v1:test"));
  assert.deepEqual(Object.keys(saved), ["refresh_token"], "no password, no access token stored");
  assert.ok(![...storage._m.values()].some((v) => v.includes("pw3")));
  const b = make(db, storage); b.f.tokens.set(saved.refresh_token, "u3");
  const s = await b.acc.restore();
  assert.equal(s.status, "signed-in"); assert.deepEqual(s.packs, ["fps"]);
  await b.acc.signOut();
  assert.equal(storage.getItem("lio-hub:session:v1:test"), null);
  assert.equal(b.acc.snapshot().status, "signed-out");
});
test("without keep me signed in nothing is stored; a bad saved token is dropped", async () => {
  const storage = memory();
  const a = make(db, storage); await a.acc.signIn("free@test.dev", "pw1", false);
  assert.equal(storage.getItem("lio-hub:session:v1:test"), null);
  storage.setItem("lio-hub:session:v1:test", JSON.stringify({ refresh_token: "forged" }));
  const b = make(db, storage);
  assert.equal((await b.acc.restore()).status, "signed-out");
  assert.equal(storage.getItem("lio-hub:session:v1:test"), null);
  storage.setItem("lio-hub:session:v1:test", "{broken");
  assert.equal((await make(db, storage).acc.restore()).status, "signed-out");
});
test("Optimizer packs and download choice follow the website's GRANTS", () => {
  assert.deepEqual(enginePacks(new Set(GRANTS.bundle)), ["fps", "input", "network"]);
  assert.deepEqual(enginePacks(new Set(GRANTS.network)), ["network"]);
  assert.deepEqual(enginePacks(new Set(GRANTS.aim)), []);
  assert.equal(downloadProduct(new Set(GRANTS.input)), "input");
  assert.equal(downloadProduct(new Set(GRANTS.aim)), null);
  for (const id of Object.keys(GRANTS)) assert.ok(PRODUCT_NAMES[id], `name for ${id}`);
});

// ---------- installing the engine through the download server ----------
test("install: asks the download server with the user's token, then hands the zip to the app", async () => {
  const { acc } = make(); await acc.signIn("fps@test.dev", "pw3", false);
  const asked = []; const installed = [];
  const fetchImpl = async (url, opt) => { asked.push([url, opt.headers.Authorization]); return { ok: true, status: 200, arrayBuffer: async () => new Uint8Array([80, 75, 3, 4, 1, 2]).buffer }; };
  const ctx = { account: acc, env: { siteUrl: "https://store-test--liostweaks.netlify.app" }, bridge: { engineInstall: async (b64) => { installed.push(b64); return { installed: true }; } } };
  await installEngine(ctx, fetchImpl);
  assert.equal(asked[0][0], "https://store-test--liostweaks.netlify.app/api/download?product=fps");
  assert.match(asked[0][1], /^Bearer at-/);
  assert.deepEqual(installed, [Buffer.from([80, 75, 3, 4, 1, 2]).toString("base64")]);
});
test("install: server refusals become clear messages and nothing is installed", async () => {
  const { acc } = make(); await acc.signIn("fps@test.dev", "pw3", false);
  let installs = 0;
  const ctx = (status, body) => [{ account: acc, env: { siteUrl: "https://s" }, bridge: { engineInstall: async () => { installs++; } } },
    async () => ({ ok: false, status, json: async () => body })];
  await assert.rejects(installEngine(...ctx(403, { error: "x" })), /doesn't own/);
  await assert.rejects(installEngine(...ctx(401, {})), /expired/);
  await assert.rejects(installEngine(...ctx(500, { error: "Downloads aren't fully set up yet." })), /aren't fully set up/);
  await assert.rejects(installEngine(ctx(200)[0], async () => { throw new TypeError("offline"); }), /internet connection/);
  assert.equal(installs, 0);
  const free = make(); await free.acc.signIn("free@test.dev", "pw1", false);
  await assert.rejects(installEngine({ account: free.acc, env: { siteUrl: "https://s" }, bridge: {} }, async () => { throw new Error("should not be called"); }), /doesn't own a Lio Tweaks pack/);
});

// ---------- recommendations ----------
const pc = (o = {}) => ({ os_name: "Windows", os_version: "11", cpu_brand: "Ryzen 5", cores_physical: 6, cores_logical: 12, cpu_usage: 8, memory_total_gb: 16, memory_used_gb: 6, disks: [{ mount: "C:\\", total_gb: 500, free_gb: 200, system: true }], uptime_hours: 5, top_processes: [], ...o });
test("recommendations: a healthy PC gets no warnings, plus the Windows-only Optimizer tip", () => {
  const r = basicRecommendations(pc(), "windows");
  assert.ok(!r.some((x) => x.level === "bad" || x.level === "warn"));
  const opt = r.find((x) => x.id === "optimizer");
  assert.ok(opt.windowsOnly); assert.equal(opt.action.target, "optimizer");
  assert.ok(!basicRecommendations(pc(), "macos").some((x) => x.id === "optimizer"), "no Windows tip on macOS");
});
test("recommendations: low memory, busy CPU, full disk, few cores and long uptime are flagged", () => {
  const r = basicRecommendations(pc({ memory_total_gb: 4, memory_used_gb: 3.8, cpu_usage: 72, cores_logical: 2, uptime_hours: 24 * 9,
    disks: [{ mount: "C:\\", total_gb: 120, free_gb: 6, system: true }], top_processes: [{ name: "chrome.exe", cpu: 40, memory_mb: 900 }] }), "windows");
  const by = Object.fromEntries(r.map((x) => [x.id, x]));
  assert.equal(by["ram-size"].level, "bad"); assert.equal(by["ram-use"].level, "warn");
  assert.equal(by["cpu-busy"].level, "warn"); assert.match(by["cpu-busy"].text, /chrome\.exe \(40%\)/);
  assert.equal(by["disk"].level, "warn"); assert.equal(by["cpu-cores"].level, "warn"); assert.equal(by["uptime"].level, "info");
  assert.equal(sortRecommendations(r)[0].level, "bad");
  assert.ok(!r.some((x) => /\d+\s*%?\s*(more )?fps/i.test(x.text)), "never promises an FPS number");
});
test("full Windows check items are marked Windows-only", () => {
  const r = fullRecommendations({ health: [{ key: "gpu", label: "Graphics driver", value: "8 months old", status: "warn", note: "Update it." }, { key: "ram", label: "Memory", value: "16 GB", status: "ok" }],
    fps: [{ level: "warn", area: "Refresh rate", text: "Monitor at 60Hz but supports 144Hz." }] });
  assert.equal(r.length, 2); assert.ok(r.every((x) => x.windowsOnly));
});

// ---------- environment safety ----------
const PROD = ["hbyqplzdzkuiibhaofcg", "sb_publishable_pAnqASHfkApz3NQJnmgq", "buy.stripe.com/bJe3cv2tW2nG8dfeHH0Jq01", "buy.stripe.com/3cI9", "sk_live", "sk_test", "whsec_", "sb_secret_"];
const JWT = /eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/;   // e.g. a legacy service_role key
const walk = (d) => readdirSync(d).flatMap((f) => { const p = path.join(d, f); return statSync(p).isDirectory() ? (["node_modules", "target", "gen", "icons"].includes(f) ? [] : walk(p)) : [p]; });
test("only the test environment is configured; no production values or secrets anywhere in Lio Hub", () => {
  assert.deepEqual(Object.keys(ENVIRONMENTS), ["test"]); assert.equal(ACTIVE_ENVIRONMENT, "test");
  assert.equal(env().supabaseUrl, "https://qpjrlynldtnwbwazbtag.supabase.co");
  assert.equal(env().siteUrl, "https://store-test--liostweaks.netlify.app");
  assert.match(env().supabaseKey, /^sb_publishable_/);
  const files = walk(path.join(HUB, "ui")).concat(walk(path.join(HUB, "src-tauri"))).filter((f) => /\.(js|mjs|json|html|rs|ps1|toml|css)$/.test(f));
  for (const f of files) {
    const t = readFileSync(f, "utf8");
    for (const bad of PROD) assert.ok(!t.includes(bad), `${path.relative(HUB, f)} contains ${bad}`);
    assert.ok(!JWT.test(t), `${path.relative(HUB, f)} contains a key-like token`);
  }
});
test("the app may only connect to the test Supabase project and the test site", () => {
  const csp = JSON.parse(readFileSync(path.join(HUB, "src-tauri/tauri.conf.json"), "utf8")).app.security.csp;
  const connect = csp.split(";").map((x) => x.trim()).find((x) => x.startsWith("connect-src")).split(/\s+/).slice(1);
  assert.deepEqual(connect, ["ipc:", "http://ipc.localhost", env().supabaseUrl, env().siteUrl]);
  assert.ok(isLioLink(env().siteUrl + "/#/pro"));
  assert.ok(!isLioLink("https://evil--liostweaks.netlify.app/"));
});
test("shared files are identical to the website's and the engine fingerprint is current", () => {
  assert.deepEqual(syncCheck({ check: true }), []);
  assert.equal(readFileSync(path.join(HUB, "ui/shared/entitlements.mjs"), "utf8"), readFileSync(path.join(REPO, "netlify/lib/entitlements.mjs"), "utf8"));
});
