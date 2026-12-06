// node --import ./packs-src/tests/ps5/register.mjs --test packs-src/tests/store/tool-full.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import { createHash } from "node:crypto";
process.env.SUPABASE_URL = "https://fake.supabase.co";
process.env.SUPABASE_SERVICE_ROLE_KEY = "fake";
const { default: handler } = await import("../../../netlify/functions/tool-full.mjs");
const { TOOLS_FULL } = await import("../../../netlify/lib/tools-full-data.mjs");
const call = (tool, token, method = "GET") => handler(new Request(`http://x/api/tool-full?tool=${tool}`, { method, headers: token ? { Authorization: "Bearer " + token } : {} }));
const SRC = (t) => fs.readFileSync(new URL(`../../tools-full/${t}-full.js`, import.meta.url), "utf8");

test("generated data matches the source files", () => { for (const t of ["aim", "controller", "macro"]) assert.equal(TOOLS_FULL[t].source, SRC(t)); });
test("unknown tool -> 404 (no prototype tricks)", async () => { for (const t of ["", "x", "__proto__", "constructor", "toString"]) assert.equal((await call(t, "tok-pro")).status, 404, t); });
test("logged out / bad token -> 401", async () => { assert.equal((await call("aim", null)).status, 401); assert.equal((await call("aim", "nope")).status, 401); });
test("free account and other products -> 403, no code", async () => {
  for (const [t, tok] of [["aim", "tok-free"], ["aim", "tok-fps"], ["aim", "tok-tweaks"], ["macro", "tok-aim"], ["controller", "tok-ult"], ["aim", "tok-giftold"]]) {
    const r = await call(t, tok); assert.equal(r.status, 403, `${t} ${tok}`); assert.ok(!(await r.text()).includes("registerFull"));
  }
});
test("owner, Ultimate Bundle, Pro and gifted Pro get the code", async () => {
  for (const [t, tok] of [["aim", "tok-aim"], ["aim", "tok-bundle"], ["controller", "tok-bundle"], ["macro", "tok-bundle"], ["macro", "tok-pro"], ["controller", "tok-gift"]]) {
    const r = await call(t, tok); assert.equal(r.status, 200, `${t} ${tok}`);
    assert.equal(r.headers.get("cache-control"), "private, no-store"); assert.equal(await r.text(), SRC(t));
  }
});
test("database error -> 500, no code", async () => { const r = await call("aim", "tok-dberror"); assert.equal(r.status, 500); assert.ok(!(await r.text()).includes("registerFull")); });
test("only GET", async () => { for (const m of ["POST", "PUT", "DELETE", "HEAD"]) assert.equal((await call("aim", "tok-pro", m)).status, 405); });
test("token in the URL is ignored", async () => { assert.equal((await handler(new Request("http://x/api/tool-full?tool=aim&access_token=tok-pro"))).status, 401); });
test("full-version code is not in public/", () => {
  const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).flatMap(e => e.isDirectory() ? walk(d + "/" + e.name) : [d + "/" + e.name]);
  const pub = new URL("../../../public", import.meta.url).pathname;
  for (const f of walk(pub)) { const c = fs.readFileSync(f, "utf8"); for (const marker of ["exportText(list)", "recommend(d) {", "lio-macro-studio\", version: 1, profile: d"]) assert.ok(!c.includes(marker), `${f} contains ${marker}`); }
});

// ---------- /api/download: zips for owners; installer only once released ----------
const { default: dl } = await import("../../../netlify/functions/download.mjs");
const DD = await import("../../../netlify/lib/downloads-data.mjs");
const get = (q, token) => dl(new Request(`http://x/api/download?${q}`, { headers: token ? { Authorization: "Bearer " + token } : {} }));
// While downloads are paused (DD.PAUSED, see downloads-data.mjs) an owner gets 503 "being rebuilt" and a
// non-owner still gets 403, so these tests still prove who has access. Once packages are rebuilt, owners get 200.
const OWNED = DD.PAUSED ? 503 : 200;
async function owned(r, k) {
  assert.equal(r.status, OWNED, k);
  if (DD.PAUSED) assert.match((await r.json()).error, /being rebuilt.*purchase is safe/s);
  else assert.match(r.headers.get("content-disposition"), /Lio-(Ultimate-Tweaks|FPS-Boost|Ping-Reducer|Tweaks-Input-Delay-Pack)\.zip/);
}
test("download: previous Ultimate buyer still has access to every pack (fps, input, network, ultimate)", async () => {
  for (const k of ["ultimate", "fps", "network", "input"]) await owned(await get(`product=${k}`, "tok-ult"), k);
});
test("download: FPS buyer has access to the FPS pack only", async () => {
  await owned(await get("product=fps", "tok-fps"), "fps");
  for (const k of ["ultimate", "network", "input"]) assert.equal((await get(`product=${k}`, "tok-fps")).status, 403, k);
});
test("download: Lio Ultimate Tweaks buyer has access to the all-in-one pack", async () => owned(await get("product=ultimate", "tok-tweaks"), "ultimate"));
test("download: logged-out and free accounts are still refused while paused", async () => {
  assert.equal((await get("product=fps")).status, 401);
  assert.equal((await get("product=fps", "tok-free")).status, 403);
});
test("download: while paused, nothing is served and every owned pack id is covered", () => {
  if (!DD.PAUSED) return;
  assert.deepEqual(DD.DOWNLOADS, {}); assert.deepEqual(DD.INSTALLERS, {});
  assert.deepEqual([...DD.PAUSED].sort(), ["fps", "input", "network", "ultimate"]);
});
test("download: the installer is refused until released (tested + signed)", async () => {
  assert.equal(DD.INSTALLER_RELEASED, false);
  const r = await get("product=ultimate&format=installer", "tok-pro");
  assert.equal(r.status, 404); assert.match((await r.json()).error, /isn't released yet/);
});
test("download: unknown product names (including object properties) -> 404", async () => {
  for (const k of ["x", "__proto__", "constructor", "hasOwnProperty"]) assert.equal((await get(`product=${k}`, "tok-pro")).status, 404, k);
});
test("download: installers exist for every zip and match the public facts", () => {
  const rel = JSON.parse(fs.readFileSync(new URL("../../../public/download/release.json", import.meta.url)));
  for (const k of Object.keys(DD.DOWNLOADS)) {
    const i = DD.INSTALLERS[k]; assert.ok(i, k);
    const bytes = Buffer.from(i.base64, "base64");
    assert.equal(bytes.length, rel.installers[k].bytes); assert.equal(bytes.subarray(0, 2).toString(), "MZ");
    assert.equal(createHash("sha256").update(bytes).digest("hex"), rel.installers[k].sha256);
    assert.deepEqual(fs.readFileSync(new URL(`../../dist/${i.filename}`, import.meta.url)), bytes, `committed ${i.filename} is what the server sends`);
    assert.deepEqual(fs.readFileSync(new URL(`../../dist/${DD.DOWNLOADS[k].filename}`, import.meta.url)), Buffer.from(DD.DOWNLOADS[k].base64, "base64"));
  }
  assert.equal(rel.released, false, "not released until tested on a real PC and signed");
});
