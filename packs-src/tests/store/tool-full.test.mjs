// node --import ./packs-src/tests/ps5/register.mjs --test packs-src/tests/store/tool-full.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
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
