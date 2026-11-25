// Authentication: sign in, create account, password reset, errors, connection check, session refresh.
import { test, mock } from "node:test";
import assert from "node:assert/strict";
import { createSupabase, errorCode } from "../../ui/js/core/supabase.js";
import { createAccount } from "../../ui/js/core/account.js";
import { authMessage } from "../../ui/js/core/auth-messages.js";

const TEST_ENV = { id: "test", label: "Test environment" };
const memory = () => { const m = new Map(); return { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k), _m: m }; };

// A fake Supabase Auth server using TODAY's error format ({ code, error_code, msg })
function gotrue({ autoconfirm = true, signupDisabled = false, reachable = true, expiresIn = 3600 } = {}) {
  const users = new Map([["existing@test.dev", { id: "u-1", password: "correct-horse", confirmed: true }]]);
  const tokens = new Map(); let n = 0; const log = [];
  const issue = (email) => { const u = users.get(email); const at = `at${++n}`, rt = `rt${n}`; tokens.set(at, email); tokens.set(rt, email); return { access_token: at, refresh_token: rt, token_type: "bearer", expires_in: expiresIn, user: { id: u.id, email } }; };
  const res = (status, body) => ({ ok: status < 400, status, text: async () => (body == null ? "" : JSON.stringify(body)) });
  const err = (status, error_code, msg) => res(status, { code: status, error_code, msg });
  const fetchImpl = async (url, opt) => {
    if (!reachable) throw new TypeError("Failed to fetch");
    const u = new URL(url); const body = opt.body ? JSON.parse(opt.body) : {};
    log.push(`${opt.method} ${u.pathname}${u.search}`);
    assert.ok(!(opt.headers.Authorization || "").includes("sb_publishable"), "the publishable key is never sent as a user token");
    if (u.pathname === "/auth/v1/settings") return res(200, { external: { email: true }, disable_signup: signupDisabled, mailer_autoconfirm: autoconfirm });
    if (u.pathname === "/auth/v1/token" && u.searchParams.get("grant_type") === "password") {
      const usr = users.get(body.email);
      if (!usr || usr.password !== body.password) return err(400, "invalid_credentials", "Invalid login credentials");
      if (!usr.confirmed) return err(400, "email_not_confirmed", "Email not confirmed");
      return res(200, issue(body.email));
    }
    if (u.pathname === "/auth/v1/token") {
      const email = tokens.get(body.refresh_token);
      if (!email) return err(400, "refresh_token_not_found", "Invalid Refresh Token: Refresh Token Not Found");
      tokens.delete(body.refresh_token);   // rotation: each refresh token works once
      return res(200, issue(email));
    }
    if (u.pathname === "/auth/v1/signup") {
      if (signupDisabled) return err(422, "signup_disabled", "Signups not allowed for this instance");
      if (body.password.length < 8) return err(422, "weak_password", "Password should be at least 8 characters.");
      if (users.has(body.email)) return autoconfirm ? err(422, "user_already_exists", "User already registered") : res(200, { id: "fake", email: body.email, identities: [] });
      users.set(body.email, { id: `u-${users.size + 1}`, password: body.password, confirmed: autoconfirm });
      return autoconfirm ? res(200, issue(body.email)) : res(200, { id: users.get(body.email).id, email: body.email, identities: [{ id: "i" }] });
    }
    if (u.pathname === "/auth/v1/recover") return res(200, {});
    if (u.pathname === "/auth/v1/logout") return res(204, null);
    if (u.pathname === "/rest/v1/profiles") return res(200, [{ membership: "free" }]);
    if (u.pathname === "/rest/v1/purchases") return res(200, []);
    return err(404, "not_found", "no route");
  };
  return { fetchImpl, users, tokens, log, set reachable(v) { reachable = v; } };
}
const account = (server, storage = memory(), now) => createAccount({ supabase: createSupabase({ url: "https://test.supabase.co", key: "sb_publishable_test", fetchImpl: server.fetchImpl }), envId: "test", storage, ...(now ? { now } : {}) });

test("sign in with an existing account works; wrong password says which environment", async () => {
  const s = gotrue(); const acc = account(s);
  const e = await acc.signIn("existing@test.dev", "wrong", false).catch((x) => x);
  assert.equal(e.code, "invalid_credentials");
  assert.match(authMessage(e, TEST_ENV), /No account in the test environment matches/);
  assert.match(authMessage(e, TEST_ENV), /normal Lio Tweaks account won't work here yet/);
  assert.equal((await acc.signIn("existing@test.dev", "correct-horse", false)).status, "signed-in");
});
test("create account: signs in straight away when the project doesn't require confirmation", async () => {
  const s = gotrue({ autoconfirm: true }); const acc = account(s);
  const r = await acc.signUp("new@test.dev", "password123", "password123", false);
  assert.deepEqual(r, { result: "signed-in", email: "new@test.dev" });
  assert.equal(acc.snapshot().status, "signed-in"); assert.equal(acc.snapshot().email, "new@test.dev");
  assert.ok(s.log.includes("POST /auth/v1/signup"));
});
test("create account: asks to confirm the email when the project requires it, and never reveals existing emails", async () => {
  const s = gotrue({ autoconfirm: false }); const acc = account(s);
  assert.deepEqual(await acc.signUp("new@test.dev", "password123", "password123", false), { result: "confirm-email", email: "new@test.dev" });
  assert.equal(acc.snapshot().status, "signed-out");
  assert.deepEqual(await acc.signUp("existing@test.dev", "password123", "password123", false), { result: "confirm-email", email: "existing@test.dev" });
  const e = await acc.signIn("new@test.dev", "password123", false).catch((x) => x);
  assert.equal(e.code, "email_not_confirmed"); assert.match(authMessage(e, TEST_ENV), /confirm the user in the test Supabase project/);
});
test("create account: clear errors (exists, weak, disabled) and checks before contacting the server", async () => {
  const s = gotrue({ autoconfirm: true }); const acc = account(s);
  const ex = await acc.signUp("existing@test.dev", "password123", "password123").catch((x) => x);
  assert.equal(ex.code, "user_already_exists"); assert.match(authMessage(ex, TEST_ENV), /already exists in the test environment/);
  const before = s.log.length;
  assert.match((await acc.signUp("bad-email", "password123", "password123").catch((x) => x)).message, /valid email/);
  assert.match((await acc.signUp("a@b.co", "short", "short").catch((x) => x)).message, /at least 8/);
  assert.match((await acc.signUp("a@b.co", "password123", "password124").catch((x) => x)).message, /don't match/);
  assert.equal(s.log.length, before, "nothing sent for invalid input");
  const off = gotrue({ signupDisabled: true });
  const d = await account(off).signUp("x@test.dev", "password123", "password123").catch((x) => x);
  assert.equal(d.code, "signup_disabled"); assert.match(authMessage(d, TEST_ENV), /sign-ups are turned off/);
});
test("forgot password sends the same reset request as the website", async () => {
  const s = gotrue(); const acc = account(s);
  assert.deepEqual(await acc.resetPassword("existing@test.dev"), { result: "sent" });
  assert.ok(s.log.includes("POST /auth/v1/recover"));
  await assert.rejects(acc.resetPassword("nope"), /valid email/);
});
test("connection check: reachable / confirmation required / unreachable", async () => {
  assert.deepEqual(await account(gotrue({ autoconfirm: true })).connection(), { reachable: true, signupOpen: true, confirmEmail: false });
  assert.deepEqual(await account(gotrue({ autoconfirm: false })).connection(), { reachable: true, signupOpen: true, confirmEmail: true });
  assert.deepEqual(await account(gotrue({ reachable: false })).connection(), { reachable: false, error: "network" });
  const s = gotrue({ reachable: false });
  const e = await account(s).signIn("existing@test.dev", "correct-horse").catch((x) => x);
  assert.equal(e.code, "network"); assert.match(authMessage(e, TEST_ENV), /Can't reach the accounts server for the test environment/);
});
test("sign out clears the session and the saved token", async () => {
  const s = gotrue(); const storage = memory(); const acc = account(s, storage);
  await acc.signIn("existing@test.dev", "correct-horse", true);
  assert.ok(storage.getItem("lio-hub:session:v1:test"));
  await acc.signOut();
  assert.equal(acc.snapshot().status, "signed-out"); assert.equal(storage.getItem("lio-hub:session:v1:test"), null);
  assert.ok(s.log.includes("POST /auth/v1/logout"));
  await assert.rejects(acc.token(), /sign in/);
});
test("session refresh: a token about to expire is refreshed before use, and the new refresh token is saved", async () => {
  let t = 1_000_000; const s = gotrue({ expiresIn: 3600 }); const storage = memory();
  const acc = account(s, storage, () => t);
  await acc.signIn("existing@test.dev", "correct-horse", true);
  const first = await acc.token();
  t += 3_550_000;   // 59+ minutes later: less than a minute left
  const second = await acc.token();
  assert.notEqual(second, first, "a fresh access token");
  assert.ok(s.log.includes("POST /auth/v1/token?grant_type=refresh_token"));
  const saved = JSON.parse(storage.getItem("lio-hub:session:v1:test")).refresh_token;
  assert.ok(s.tokens.has(saved), "the rotated refresh token is the one kept");
  assert.equal(await acc.token(), second, "no extra refresh while the token is fresh");
});
test("session refresh: runs automatically before expiry (timer)", async () => {
  mock.timers.enable({ apis: ["setTimeout"] });
  try {
    const s = gotrue({ expiresIn: 3600 }); const acc = account(s);
    await acc.signIn("existing@test.dev", "correct-horse", false);
    const refreshes = () => s.log.filter((l) => l.includes("refresh_token")).length;
    mock.timers.tick(3_540_000 - 1000); await Promise.resolve();
    assert.equal(refreshes(), 0);
    mock.timers.tick(2000); for (let i = 0; i < 5; i++) await new Promise((r) => setImmediate(r));
    assert.equal(refreshes(), 1, "refreshed about a minute before expiry");
    assert.equal(acc.snapshot().status, "signed-in");
  } finally { mock.timers.reset(); }
});
test("session refresh: a revoked session signs out cleanly", async () => {
  let t = 0; const s = gotrue(); const storage = memory(); const acc = account(s, storage, () => t);
  await acc.signIn("existing@test.dev", "correct-horse", true);
  s.tokens.clear();   // e.g. signed out everywhere / password changed
  t += 3_590_000;
  const e = await acc.token().catch((x) => x);
  assert.equal(e.code, "refresh_token_not_found"); assert.match(authMessage(e, TEST_ENV), /expired/);
  assert.equal(acc.snapshot().status, "signed-out"); assert.equal(storage.getItem("lio-hub:session:v1:test"), null);
});
test("passwords are never stored or kept in memory snapshots", async () => {
  const s = gotrue(); const storage = memory(); const acc = account(s, storage);
  await acc.signUp("p@test.dev", "SuperSecret99", "SuperSecret99", true);
  assert.ok(![...storage._m.values()].some((v) => v.includes("SuperSecret99")));
  assert.ok(!JSON.stringify({ ...acc.snapshot(), keys: [...acc.snapshot().keys] }).includes("SuperSecret99"));
});
test("error codes from current and older Supabase servers are understood", () => {
  assert.equal(errorCode(400, { error_code: "invalid_credentials", msg: "Invalid login credentials" }), "invalid_credentials");
  assert.equal(errorCode(400, { error: "invalid_grant", error_description: "Invalid login credentials" }), "invalid_credentials");
  assert.equal(errorCode(400, { error: "invalid_grant", error_description: "Email not confirmed" }), "email_not_confirmed");
  assert.equal(errorCode(422, { msg: "User already registered" }), "user_already_exists");
  assert.equal(errorCode(422, { error_code: "email_exists" }), "user_already_exists");
  assert.equal(errorCode(400, { error: "invalid_grant", error_description: "Invalid Refresh Token: Already Used" }), "refresh_token_not_found");
  assert.equal(errorCode(429, {}), "over_request_rate_limit");
  assert.equal(errorCode(503, {}), "server_error");
  for (const c of ["invalid_credentials", "email_not_confirmed", "user_already_exists", "weak_password", "signup_disabled", "over_email_send_rate_limit", "network", "server_error", "refresh_token_not_found"])
    assert.ok(authMessage({ code: c }, TEST_ENV).length > 20, c);
});
