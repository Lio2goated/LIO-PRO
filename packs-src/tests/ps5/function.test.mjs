// node --import ./register.mjs --test function.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
process.env.SUPABASE_URL = "https://fake.supabase.co";
process.env.SUPABASE_SERVICE_ROLE_KEY = "fake";
const { default: handler } = await import("../../../netlify/functions/ps5-full.mjs");
const { PS5_FULL } = await import("../../../netlify/lib/ps5-full-data.mjs");
const src = fs.readFileSync(new URL("../../ps5/ps5-full.js", import.meta.url), "utf8");
const call = (token, method = "GET") => handler(new Request("http://x/api/ps5-full", { method, headers: token ? { Authorization: "Bearer " + token } : {} }));

test("generated data matches the source file", () => assert.equal(PS5_FULL.source, src));
test("POST is rejected", async () => assert.equal((await call("tok-ult", "POST")).status, 405));
test("logged out -> 401", async () => assert.equal((await call(null)).status, 401));
test("bad token -> 401", async () => assert.equal((await call("nope")).status, 401));
test("free account -> 403", async () => assert.equal((await call("tok-free")).status, 403));
test("bought only the FPS pack -> 403", async () => assert.equal((await call("tok-fps")).status, 403));
test("expired admin gift -> 403", async () => assert.equal((await call("tok-giftold")).status, 403));
for (const t of ["tok-ult", "tok-pro", "tok-gift", "tok-nogiftcol"]) {
  test(`${t} -> 200 with the full code`, async () => {
    const r = await call(t);
    assert.equal(r.status, 200);
    assert.match(r.headers.get("content-type"), /javascript/);
    assert.equal(r.headers.get("cache-control"), "private, no-store");
    assert.equal(await r.text(), src);
  });
}
test("403 body never contains the full code", async () => {
  const body = await (await call("tok-free")).text();
  assert.ok(!body.includes("perfEngine"));
});
test("database error -> 500, no code", async () => {
  const r = await call("tok-dberror");
  assert.equal(r.status, 500);
  assert.ok(!(await r.text()).includes("perfEngine"));
});
test("missing env -> 500", async () => {
  const keep = process.env.SUPABASE_SERVICE_ROLE_KEY; delete process.env.SUPABASE_SERVICE_ROLE_KEY;
  const r = await call("tok-ult"); process.env.SUPABASE_SERVICE_ROLE_KEY = keep;
  assert.equal(r.status, 500);
});
test("full code is not in public/", () => {
  const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).flatMap(e => e.isDirectory() ? walk(d + "/" + e.name) : [d + "/" + e.name]);
  const pub = new URL("../../../public", import.meta.url).pathname;
  for (const f of walk(pub)) assert.ok(!fs.readFileSync(f, "utf8").includes("function perfEngine"), f);
});

test("lowercase 'bearer' or no space -> 401", async () => {
  for (const h of ["bearer tok-ult", "Bearertok-ult", "Basic tok-ult", "Bearer ", "tok-ult"]) {
    const r = await handler(new Request("http://x/api/ps5-full", { headers: { Authorization: h } }));
    assert.equal(r.status, 401, h);
  }
});
test("token in the URL instead of the header is ignored", async () => {
  const r = await handler(new Request("http://x/api/ps5-full?access_token=tok-ult&token=tok-ult"));
  assert.equal(r.status, 401);
});
test("HEAD / OPTIONS / PUT / DELETE are refused", async () => {
  for (const m of ["HEAD", "OPTIONS", "PUT", "DELETE"]) assert.equal((await call("tok-ult", m)).status, 405, m);
});
test("no CORS header: other websites can't read the response", async () => {
  const r = await handler(new Request("http://x/api/ps5-full", { headers: { Authorization: "Bearer tok-ult", Origin: "https://evil.example" } }));
  assert.equal(r.headers.get("access-control-allow-origin"), null);
});
test("user id in a header can't impersonate someone", async () => {
  const r = await handler(new Request("http://x/api/ps5-full", { headers: { Authorization: "Bearer tok-free", "X-User-Id": "u-ult" } }));
  assert.equal(r.status, 403);
});
test("access check asks the database about the token's user only", async () => {
  const { calls } = await import("./fake-server-lib.mjs");
  calls.length = 0; await call("tok-free");
  assert.ok(calls.length > 0 && calls.every(c => (c.eq.id || c.eq.user_id) === "u-free"));
});
