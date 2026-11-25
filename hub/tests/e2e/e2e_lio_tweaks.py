#!/usr/bin/env python3
"""Lio Hub - Lio Tweaks section, end to end (Playwright + Chrome).

Simulates: the Lio Hub native side (Windows / macOS), the TEST Supabase project (Auth + row-level
security) and the store-test download server (serves the real Lio FPS Boost pack zip only to owners).
The app's real Content-Security-Policy is applied, so a blocked connection would fail the test.
Run:  python3 tests/e2e/e2e_lio_tweaks.py [screenshot-folder]
"""
import base64, functools, http.server, json, pathlib, sys, threading, urllib.parse
from playwright.sync_api import sync_playwright

HUB = pathlib.Path(__file__).resolve().parents[2]
UI = HUB / "ui"
SHOTS = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else None
CSP = json.loads((HUB / "src-tauri" / "tauri.conf.json").read_text())["app"]["security"]["csp"].replace("connect-src ipc:", "connect-src 'self' ipc:")
SUPA = "https://qpjrlynldtnwbwazbtag.supabase.co"
SITE = "https://store-test--liostweaks.netlify.app"
PACK = (HUB.parent / "packs-src" / "dist" / "Lio-FPS-Boost.zip").read_bytes()

class Handler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Content-Security-Policy", CSP); self.send_header("Cache-Control", "no-store"); super().end_headers()
    def log_message(self, *a): pass
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Handler, directory=str(UI)))
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}/index.html"

# ---------------- fake test Supabase + download server ----------------
USERS = {"free@test.dev": ("pw-free", "u-free"), "fps@test.dev": ("pw-fps", "u-fps"), "pro@test.dev": ("pw-pro", "u-pro")}
PROFILES = {"u-free": {"membership": "free"}, "u-fps": {"membership": "free"}, "u-pro": {"membership": "pro"}}
PURCHASES = {"u-free": ["aim"], "u-fps": ["fps"], "u-pro": []}
PRO_ROWS = [{"id": "pro-network", "kind": "guide", "title": "Exclusive Tutorial: Reduce Online Lag", "summary": "x", "sort": 6,
             "body": {"intro": "Many problems that feel like low FPS are network issues.", "steps": [["Use Ethernet", "A wired connection removes most Wi-Fi spikes."]], "tip": "Check packet loss."}}]
TOKENS = {}
LOG = {"downloads": [], "auth": [], "signup": [], "recover": []}
CONF = {"autoconfirm": True, "down": False}
CORS = {"Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*", "Access-Control-Allow-Methods": "GET,POST,OPTIONS"}

def issue(uid, email):
    n = len(TOKENS) + 1; at, rt = f"at{n}", f"rt{n}"; TOKENS[at] = uid; TOKENS[rt] = uid
    return {"access_token": at, "refresh_token": rt, "expires_in": 3600, "user": {"id": uid, "email": email}}

def fulfill(route, status, body, ctype="application/json"):
    route.fulfill(status=status, headers={**CORS, "Content-Type": ctype}, body=body if isinstance(body, bytes) else json.dumps(body))

def supabase(route):
    req = route.request; u = urllib.parse.urlparse(req.url); q = urllib.parse.parse_qs(u.query)
    body = json.loads(req.post_data) if req.post_data else {}
    if CONF["down"]: return route.abort("internetdisconnected")
    if req.method == "OPTIONS": return route.fulfill(status=204, headers=CORS)
    assert req.headers.get("apikey") == "sb_publishable_Km_ymtpBnBEHpnfk7CUpTw_RZUaE7ZG", "test publishable key"
    if u.path == "/auth/v1/settings": return fulfill(route, 200, {"external": {"email": True}, "disable_signup": False, "mailer_autoconfirm": CONF["autoconfirm"]})
    if u.path == "/auth/v1/signup":
        LOG["signup"].append(body.get("email")); email = body.get("email")
        if email in USERS:
            return fulfill(route, 422, {"code": 422, "error_code": "user_already_exists", "msg": "User already registered"}) if CONF["autoconfirm"] else fulfill(route, 200, {"id": "x", "email": email, "identities": []})
        uid = f"u-new{len(USERS)}"; USERS[email] = (body["password"], uid); PROFILES[uid] = {"membership": "free"}; PURCHASES[uid] = []
        return fulfill(route, 200, issue(uid, email)) if CONF["autoconfirm"] else fulfill(route, 200, {"id": uid, "email": email, "identities": [{"id": "i"}]})
    if u.path == "/auth/v1/recover": LOG["recover"].append(body.get("email")); return fulfill(route, 200, {})
    body = json.loads(req.post_data) if req.post_data else {}
    uid = TOKENS.get((req.headers.get("authorization") or "").replace("Bearer ", ""))
    if u.path == "/auth/v1/token" and q.get("grant_type") == ["password"]:
        LOG["auth"].append(body.get("email"))
        e = USERS.get(body.get("email"))
        return fulfill(route, 200, issue(e[1], body["email"])) if e and e[0] == body.get("password") else fulfill(route, 400, {"code": 400, "error_code": "invalid_credentials", "msg": "Invalid login credentials"})
    if u.path == "/auth/v1/token":
        r = TOKENS.get(body.get("refresh_token"))
        email = next(k for k, v in USERS.items() if v[1] == r) if r else None
        return fulfill(route, 200, issue(r, email)) if r else fulfill(route, 400, {"error_description": "Invalid Refresh Token"})
    if u.path == "/auth/v1/logout": return fulfill(route, 204, b"")
    if not uid: return fulfill(route, 401, {"message": "JWT expired"})
    if u.path == "/rest/v1/profiles": return fulfill(route, 200, [PROFILES[uid]] if q.get("id") == [f"eq.{uid}"] else [])
    if u.path == "/rest/v1/purchases": return fulfill(route, 200, [{"product_id": p} for p in PURCHASES[uid]])
    if u.path == "/rest/v1/pro_content": return fulfill(route, 200, PRO_ROWS if PROFILES[uid]["membership"] == "pro" else [])
    fulfill(route, 404, {"message": "no route"})

def site(route):
    req = route.request; u = urllib.parse.urlparse(req.url); q = urllib.parse.parse_qs(u.query)
    if req.method == "OPTIONS": return route.fulfill(status=204, headers=CORS)
    if u.path != "/api/download": return fulfill(route, 404, {"error": "no"})
    uid = TOKENS.get((req.headers.get("authorization") or "").replace("Bearer ", ""))
    LOG["downloads"].append((q.get("product", [""])[0], bool(uid)))
    if not uid: return fulfill(route, 401, {"error": "Please log in to download your packs."})
    owns = PROFILES[uid]["membership"] == "pro" or q.get("product", [""])[0] in PURCHASES[uid]
    if not owns: return fulfill(route, 403, {"error": "You haven't bought this pack yet."})
    fulfill(route, 200, PACK, "application/zip")

# ---------------- simulated Lio Hub native side ----------------
def native(os_name):
    return """
window.__calls = []; window.__engine = { installed: false, size: 0 }; window.__denyUac = false;
const TWEAKS = [
  { id: 'refresh-rate', name: 'Monitor at its highest refresh rate', recommended: true, state: 'Optimal', detail: '144 Hz', explain: 'What it changes: display refresh rate' },
  { id: 'power-plan', name: 'High-performance power mode', recommended: true, state: 'NotApplied', detail: 'Balanced', explain: 'What it changes: power plan' },
  { id: 'game-mode', name: 'Game Mode on', recommended: true, state: 'NotApplied', detail: '', explain: 'What it changes: Game Mode' },
  { id: 'fortnite-settings', name: 'Fortnite performance settings', recommended: true, state: 'NotApplied', detail: 'Frame cap 60', explain: 'What it changes: Fortnite settings file' },
  { id: 'gpu-scheduling', name: 'Hardware-accelerated GPU scheduling', recommended: false, state: 'Unsupported', detail: 'Needs a newer graphics card', explain: '' },
  { id: 'visual-effects', name: 'Fewer Windows animations', recommended: false, state: 'NotApplied', detail: '', explain: 'What it changes: animations' } ];
const PRESETS = [ { id: 'balanced', name: 'Balanced Gaming', text: 'Safe', fortnite: 'keep', ids: ['game-mode', 'refresh-rate', 'fortnite-settings'] },
  { id: 'performance', name: 'Performance Mode', text: 'More', fortnite: 'smooth', ids: ['game-mode', 'refresh-rate', 'fortnite-settings', 'power-plan', 'gpu-scheduling', 'visual-effects'] },
  { id: 'competitive', name: 'Competitive Gaming', text: 'Most', fortnite: 'maxfps', ids: ['game-mode', 'refresh-rate', 'fortnite-settings', 'power-plan', 'gpu-scheduling', 'visual-effects'] } ];
window.__TAURI__ = { core: { invoke: async (cmd, args) => {
  window.__calls.push([cmd, args || null]);
  switch (cmd) {
    case 'app_info': return { name: 'Lio Hub', version: '0.1.0', os: '%s', arch: 'x86_64', supported: true, debug: false };
    case 'open_lio_link': return null;
    case 'pc_analysis': return { os_name: 'Windows', os_version: '11 (26100)', cpu_brand: 'AMD Ryzen 5 5600', cores_physical: 6, cores_logical: 12, cpu_usage: 64,
      memory_total_gb: 8, memory_used_gb: 7.1, disks: [{ mount: 'C:\\\\', total_gb: 476.3, free_gb: 18.2, system: true }], uptime_hours: 200,
      top_processes: [{ name: 'chrome.exe', cpu: 31, memory_mb: 1800 }, { name: 'Discord.exe', cpu: 7, memory_mb: 400 }] };
    case 'engine_status': return { windows_only: true, supported: true, installed: window.__engine.installed, version: '2.1.0' };
    case 'engine_install': { const b = atob(args.zipBase64); if (b.slice(0, 2) !== 'PK') throw "That download isn't a valid Lio Tweaks pack."; window.__engine = { installed: true, size: b.length }; return { windows_only: true, supported: true, installed: true, version: '2.1.0' }; }
    case 'engine_remove': window.__engine.installed = false; return { installed: false };
    case 'engine_run': {
      if (!window.__engine.installed) throw "The Lio Tweaks engine isn't installed.";
      if (args.action === 'health') return { ok: true, action: 'health', health: [{ key: 'windows', label: 'Windows', value: 'Windows 11 Home (build 26100)', status: 'ok', note: '' }, { key: 'gpu', label: 'Graphics driver', value: '9 months old', status: 'warn', note: 'Update it with the NVIDIA App.' }],
        fps: [{ level: 'warn', area: 'Fortnite frame cap', text: 'Fortnite frame cap: 60 FPS on a 144 Hz monitor - raise it to 144.' }, { level: 'ok', area: 'Game Mode', text: 'Game Mode: on.' }], bottlenecks: ['Graphics driver: 9 months old.'], restartPending: [] };
      if (args.action === 'scan') return { ok: true, action: 'scan', packs: args.packs, admin: false, tweaks: TWEAKS, presets: PRESETS, fortniteRunning: false, restartPending: [] };
      if (window.__denyUac) throw 'Windows permission was not given, so nothing was changed.';
      if (args.action === 'apply') return { ok: true, action: 'apply', restorePoint: 'Restore point created.', summary: { applied: args.ids.length, optimal: 0, failed: 0, skipped: 0, restart: args.ids.includes('power-plan') },
        results: TWEAKS.filter(t => args.ids.includes(t.id)).map(t => ({ ...t, result: 'Applied', hasBackup: true })), restartPending: [] };
      if (args.action === 'undo') return { ok: true, action: 'undo', summary: { restored: 2, failed: 0, restart: false }, results: [{ id: 'game-mode', name: 'Game Mode on', result: '', hasBackup: false }, { id: 'power-plan', name: 'High-performance power mode', result: '', hasBackup: false }] };
      throw 'Unknown engine action.';
    }
  }
  throw 'unknown command ' + cmd;
} } };""" % os_name

passed, failed = 0, []
def check(name, cond, detail=""):
    global passed
    if cond: passed += 1; print("  ok  ", name)
    else: failed.append(name); print("  FAIL", name, detail)

EXPECTED_HTTP = ("grant_type=password", "/auth/v1/signup")   # deliberate wrong-password / existing-email attempts
with sync_playwright() as p:
    browser = p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
    def open_page(os_name="windows", hash_="#/lio-tweaks", ctx=None):
        ctx = ctx or browser.new_context(viewport={"width": 1280, "height": 860})
        if os_name: ctx.add_init_script(native(os_name))
        ctx.route(SUPA + "/**", supabase); ctx.route(SITE + "/**", site)
        page = ctx.new_page(); errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.on("console", lambda m: errors.append(m.text) if m.type == "error" and "Failed to load resource" not in m.text else None)
        page.on("response", lambda r: errors.append(f"{r.status} {r.url}") if r.status >= 400 and not any(x in r.url for x in EXPECTED_HTTP) else None)
        page.on("requestfailed", lambda r: None if CONF["down"] else errors.append(f"blocked {r.url}"))
        page.goto(BASE + hash_); page.wait_for_selector(".tab-panel")
        return ctx, page, errors
    def tab(page, t): page.click(f"[data-tab={t}]"); page.wait_for_timeout(120)
    def shot(page, name):
        if SHOTS: page.wait_for_timeout(350); page.mouse.move(1270, 850); page.screenshot(path=str(SHOTS / f"p1-{name}.png"), full_page=True)
    def calls(page, cmd): return page.evaluate(f"window.__calls.filter(c => c[0] === '{cmd}').map(c => c[1])")
    def opened(page): return [c["url"] for c in calls(page, "open_lio_link")]

    print("Windows - signed out")
    ctx, page, errors = open_page()
    check("section opens on Overview", page.get_attribute("[data-tab=overview]", "aria-selected") == "true")
    check("test environment is clearly labelled", "Test environment" in page.inner_text("[data-test=env-note]") and page.inner_text("[data-test=env-chip]") == "TEST")
    check("sidebar shows 'Not signed in'", page.inner_text("[data-test=account-chip]") == "Not signed in")
    check("Lio Tweaks section is now Ready", page.inner_text(".page-header .badge") == "Ready")
    shot(page, "1-overview")

    tab(page, "analysis")
    page.click("[data-test=run-analysis]"); page.wait_for_selector("[data-test=analysis-facts]")
    check("basic analysis: memory and CPU shown", page.inner_text("[data-test=memory]") == "7.1 of 8 GB in use" and page.inner_text("[data-test=cpu-use]") == "64%")
    check("basic analysis lists the busiest apps", "chrome.exe 31%" in page.inner_text("[data-test=top-apps]"))
    check("button then offers to analyze again", page.inner_text("[data-test=run-analysis]") == "Analyze again")
    page.wait_for_selector("[data-test=gate-signed-out]")
    check("full Windows check asks to sign in (labelled Windows only)", page.locator("[data-test=windows-only]").count() >= 1)
    shot(page, "2-analysis")

    tab(page, "recommendations")
    levels = {r: page.get_attribute(f"[data-rec={r}]", "data-level") for r in ["ram-size", "ram-use", "cpu-busy", "disk", "uptime"]}
    check("recommendations use the analysis (8 GB, busy CPU, low disk, long uptime)", levels == {"ram-size": "warn", "ram-use": "warn", "cpu-busy": "warn", "disk": "warn", "uptime": "info"}, levels)
    check("busy app named in the recommendation", "chrome.exe (31%)" in page.inner_text("[data-rec=cpu-busy]"))
    check("no FPS promises", "not promises" in page.inner_text(".disclaimer"))
    shot(page, "3-recommendations")
    page.click("[data-rec-action=optimizer]")
    check("'Open the Optimizer' really switches tab", page.get_attribute("[data-tab=optimizer]", "aria-selected") == "true")
    page.wait_for_selector("[data-test=gate-signed-out]")
    page.click("[data-test=gate-signin]")
    check("Optimizer 'Sign in' button opens the Account tab", page.get_attribute("[data-tab=account]", "aria-selected") == "true")

    print("Account: environment, connection, errors")
    page.wait_for_selector("[data-test=connection][data-state=ok]")
    check("account page says which environment it's connected to", "Connected to: Test environment" in page.inner_text("[data-test=env-box]"))
    check("connection check: server reachable, new accounts sign in straight away", "can sign in straight away" in page.inner_text("[data-test=connection]"))
    page.fill("[data-test=email]", "free@test.dev"); page.fill("[data-test=password]", "wrong"); page.click("[data-test=signin]")
    page.wait_for_selector("[data-test=auth-msg]:not(:empty)")
    m = page.inner_text("[data-test=auth-msg]")
    check("wrong password: says no account in the TEST environment matches (not just 'wrong password')", "No account in the test environment matches" in m and "normal Lio Tweaks account" in m, m)
    shot(page, "a1-wrong-password")

    print("Account: create account")
    page.click("[data-mode=signup]"); page.wait_for_selector("[data-test=su-email]")
    page.fill("[data-test=su-email]", "brand-new@test.dev"); page.fill("[data-test=su-pw]", "password123"); page.fill("[data-test=su-pw2]", "password124"); page.click("[data-test=signup]")
    page.wait_for_selector("[data-test=auth-msg]:not(:empty)")
    check("passwords that don't match are caught before anything is sent", "don't match" in page.inner_text("[data-test=auth-msg]") and LOG["signup"] == [])
    page.fill("[data-test=su-pw]", "short"); page.fill("[data-test=su-pw2]", "short"); page.click("[data-test=signup]")
    page.wait_for_selector("[data-test=auth-msg]:has-text('at least 8')")
    check("short password caught", LOG["signup"] == [])
    page.fill("[data-test=su-pw]", "password123"); page.fill("[data-test=su-pw2]", "password123"); page.click("[data-test=signup]")
    page.wait_for_selector("[data-test=account-email]")
    check("Create account works and signs straight in (test project without email confirmation)", page.inner_text("[data-test=account-email]") == "brand-new@test.dev" and LOG["signup"] == ["brand-new@test.dev"])
    check("new account is Free with no products", page.inner_text("[data-test=account-membership]") == "Free" and page.locator("[data-test=no-products]").count() == 1)
    check("account shows the environment", page.inner_text("[data-test=account-env]") == "Test environment")
    shot(page, "a2-created")
    page.click("[data-test=signout]"); page.wait_for_selector("[data-test=email]")
    check("sign out after creating an account", page.inner_text("[data-test=account-chip]") == "Not signed in")
    CONF["autoconfirm"] = False
    page.click("[data-test=recheck]"); page.wait_for_selector("[data-test=connection][data-confirm=true]")
    check("connection check notices that new accounts must confirm their email", "must confirm their email" in page.inner_text("[data-test=connection]"))
    page.click("[data-mode=signup]"); page.fill("[data-test=su-email]", "needs-confirm@test.dev"); page.fill("[data-test=su-pw]", "password123"); page.fill("[data-test=su-pw2]", "password123"); page.click("[data-test=signup]")
    page.wait_for_selector("[data-test=auth-msg].ok")
    m = page.inner_text("[data-test=auth-msg]")
    check("email confirmation required: clear next steps (including the test-project tip)", "confirmation email" in m and "Authentication > Users" in m, m)
    page.fill("[data-test=su-email]", "fps@test.dev"); page.fill("[data-test=su-pw]", "password123"); page.fill("[data-test=su-pw2]", "password123"); page.click("[data-test=signup]")
    page.wait_for_selector("[data-test=auth-msg].ok")
    check("an existing email isn't revealed and isn't changed", "no new account is created" in page.inner_text("[data-test=auth-msg]") and USERS["fps@test.dev"][0] == "pw-fps")
    shot(page, "a3-confirm-email")
    CONF["autoconfirm"] = True

    print("Account: forgot password, server down")
    page.click("[data-mode=reset]"); page.fill("[data-test=rp-email]", "free@test.dev"); page.click("[data-test=reset]")
    page.wait_for_selector("[data-test=auth-msg].ok")
    check("Forgot password sends the reset request", LOG["recover"] == ["free@test.dev"] and "reset email is on its way" in page.inner_text("[data-test=auth-msg]"))
    CONF["down"] = True
    page.click("[data-mode=signin]"); page.fill("[data-test=email]", "free@test.dev"); page.fill("[data-test=password]", "pw-free"); page.click("[data-test=signin]")
    page.wait_for_selector("[data-test=auth-msg]:not(:empty)")
    check("server unreachable: says so plainly", "Can't reach the accounts server for the test environment" in page.inner_text("[data-test=auth-msg]"))
    page.click("[data-test=recheck]"); page.wait_for_selector("[data-test=connection][data-state=unreachable]")
    check("connection check shows the server can't be reached", True)
    shot(page, "a4-server-down")
    CONF["down"] = False
    page.click("[data-test=recheck]"); page.wait_for_selector("[data-test=connection][data-state=ok]")

    print("Account: sign in")
    page.fill("[data-test=email]", "free@test.dev")
    page.fill("[data-test=password]", "pw-free"); page.click("[data-test=signin]")
    page.wait_for_selector("[data-test=account-email]")
    check("free account signed in", page.inner_text("[data-test=account-membership]") == "Free" and page.inner_text("[data-test=account-email]") == "free@test.dev")
    check("owned product listed (Aim Optimizer)", page.inner_text("[data-test=products]") == "Lio Aim Optimizer")
    check("sidebar shows the signed-in email", page.inner_text("[data-test=account-chip]") == "free@test.dev")
    page.click("[data-test=get-pro]")
    check("'Get Lio Tweaks Pro' opens the test site's Pro page", opened(page)[-1] == SITE + "/#/pro")
    page.click("[data-test=refresh]"); page.wait_for_selector(".toast:has-text('up to date')")
    check("Refresh membership works", "up to date" in page.inner_text(".toasts"))
    shot(page, "4-account-free")
    tab(page, "optimizer"); page.wait_for_selector("[data-test=gate-no-pack]")
    page.click("[data-test=gate-store]")
    check("no pack: 'See the packs' opens the test store", opened(page)[-1] == SITE + "/#/store")
    page.click("[data-test=install-engine]") if page.locator("[data-test=install-engine]").count() else None
    check("free account can't install the engine (no button)", page.locator("[data-test=install-engine]").count() == 0)
    tab(page, "account"); page.click("[data-test=signout]"); page.wait_for_selector("[data-test=email]")
    check("sign out works", page.inner_text("[data-test=account-chip]") == "Not signed in")

    print("Lio FPS Boost owner - Optimizer")
    page.fill("[data-test=email]", "fps@test.dev"); page.fill("[data-test=password]", "pw-fps"); page.check("[data-test=keep]"); page.click("[data-test=signin]")
    page.wait_for_selector("[data-test=account-packs]")
    check("FPS owner: Optimizer pack is Lio FPS Boost", page.inner_text("[data-test=account-packs]") == "Lio FPS Boost")
    tab(page, "optimizer"); page.wait_for_selector("[data-test=gate-not-installed]")
    shot(page, "5-install")
    page.click("[data-test=install-engine]"); page.wait_for_selector("[data-test=scan]")
    check("install downloaded the owned pack with the user's sign-in", LOG["downloads"][-1] == ("fps", True), LOG["downloads"])
    check("the real pack zip was handed to the app unchanged", page.evaluate("window.__engine.size") == len(PACK))
    page.click("[data-test=scan]"); page.wait_for_selector("[data-test=tweaks]")
    check("scan button then says 'Scan again'", page.inner_text("[data-test=scan]") == "Scan again")
    ticked = page.evaluate("[...document.querySelectorAll('[data-tweak]')].filter(b => b.checked).map(b => b.dataset.tweak)")
    check("recommended changes this PC still needs are ticked", ticked == ["power-plan", "game-mode", "fortnite-settings"], ticked)
    check("unsupported change can't be ticked", page.is_disabled("[data-tweak=gpu-scheduling]"))
    check("states shown honestly", page.inner_text("[data-row=refresh-rate] [data-state]") == "Already optimal" and page.inner_text("[data-row=gpu-scheduling] [data-state]") == "Not available")
    page.click("[data-preset=competitive]")
    check("preset selects its changes (skipping unsupported)", page.inner_text("[data-test=apply]") == "Apply selected (5)" and page.input_value("[data-test=fortnite-preset]") == "maxfps")
    page.click("[data-preset=balanced]"); page.uncheck("[data-tweak=refresh-rate]")
    check("manual selection updates the count", page.inner_text("[data-test=apply]") == "Apply selected (2)")
    shot(page, "6-scan")
    page.click("[data-test=apply]"); page.wait_for_selector("[data-test=confirm-dialog]")
    check("confirmation lists exactly the chosen changes", page.inner_text("[data-test=confirm-list]").split("\n") == ["Game Mode on", "Fortnite performance settings"])
    shot(page, "7-confirm")
    page.click("[data-test=dialog-cancel]")
    check("Cancel changes nothing", "Nothing was changed" in page.inner_text("[data-test=opt-msg]") and not [c for c in calls(page, "engine_run") if c["action"] == "apply"])
    page.evaluate("window.__denyUac = true")
    page.click("[data-test=apply]"); page.click("[data-test=dialog-confirm]")
    page.wait_for_selector("[data-test=opt-msg]:has-text('permission')")
    check("saying No to Windows' permission prompt: clear message, no results", page.locator("[data-test=results]").count() == 0)
    page.evaluate("window.__denyUac = false")
    page.click("[data-test=apply]"); page.click("[data-test=dialog-confirm]"); page.wait_for_selector("[data-test=results]")
    applied = [c for c in calls(page, "engine_run") if c["action"] == "apply"][-1]
    check("apply sends only the owned pack, the chosen ids and the Fortnite choice", applied == {"action": "apply", "packs": ["fps"], "ids": ["game-mode", "fortnite-settings"], "fortnite": "keep"}, applied)
    check("results shown", "2 applied" in page.inner_text("[data-test=results-summary]") and " ".join(page.inner_text("[data-result=game-mode]").split()).startswith("Game Mode on: Applied"), [page.inner_text("[data-test=results-summary]"), page.inner_text("[data-result=game-mode]")])
    shot(page, "8-results")
    page.click("[data-test=scan]"); page.wait_for_selector("[data-test=tweaks]"); page.click("[data-preset=performance]")
    page.click("[data-test=apply]"); page.click("[data-test=dialog-confirm]"); page.wait_for_selector("[data-test=restart-note]")
    check("restart note when a change needs a restart", page.locator("[data-test=restart-note]").count() == 1)
    page.click("[data-test=undo-all]"); page.click("[data-test=dialog-confirm]"); page.wait_for_selector("[data-test=results-summary]:has-text('restored')")
    check("Undo all works", "2 restored" in page.inner_text("[data-test=results-summary]"))

    print("Full Windows check, Fortnite and guides")
    tab(page, "analysis"); page.wait_for_selector("[data-test=run-full]")
    page.click("[data-test=run-full]"); page.wait_for_selector("[data-test=full-check]")
    check("full Windows check readings and bottleneck", "Graphics driver" in page.inner_text("[data-test=full-check]") and "Most likely holding" in page.inner_text("[data-test=full-check]"))
    tab(page, "recommendations")
    check("recommendations add the full Windows check", "From the full Windows check" in page.inner_text(".tab-panel") and page.locator("[data-rec^=fps-] [data-test=windows-only]").count() >= 1)
    tab(page, "fortnite"); page.wait_for_selector("[data-test=fn-check]")
    page.click("[data-test=fn-check]"); page.wait_for_selector("[data-test=fn-items]")
    check("Fortnite check shows Fortnite's own settings only", page.locator("[data-test=fn-items] li").count() == 1 and "Game Mode" not in page.inner_text("[data-test=fn-items]"), page.inner_text("[data-test=fn-items]"))
    page.click("[data-test=fn-website]")
    check("Fortnite Optimizer on the website opens", opened(page)[-1] == SITE + "/#/fortnite")
    page.click("[data-cat=pc]")
    check("guide categories filter the free guides", page.get_attribute("[data-cat=pc]", "aria-pressed") == "true" and page.locator("[data-free-guide]").count() > 0)
    page.click("[data-cat=fortnite]"); page.click("[data-free-guide=fortnite-performance]"); page.wait_for_selector("[data-guide=fortnite-performance]")
    check("free guide opens with its steps (same content as the website)", page.locator("[data-guide] .steps li").count() == 7)
    shot(page, "9-guide")
    page.click("[data-test=guide-back]")
    check("Pro guides are locked for a non-Pro account", page.locator("[data-pro-guide] .badge-planned").count() == 6)
    page.click("[data-pro-guide=pro-network]")
    check("locked Pro guide opens the Pro page", opened(page)[-1] == SITE + "/#/pro")
    page.click("[data-test=fn-apply]"); page.wait_for_selector("[data-test=tweaks]")
    sel = page.evaluate("[...document.querySelectorAll('[data-tweak]')].filter(b => b.checked).map(b => b.dataset.tweak)")
    check("'Apply Lio Tweaks Fortnite settings' opens the Optimizer with only Fortnite selected", page.get_attribute("[data-tab=optimizer]", "aria-selected") == "true" and sel == ["fortnite-settings"], sel)
    page.click("[data-test=remove-engine]"); page.click("[data-test=dialog-confirm]"); page.wait_for_selector("[data-test=gate-not-installed]")
    check("Remove the Optimizer works", page.evaluate("window.__engine.installed") is False)

    print("Keep me signed in")
    page.reload(); page.wait_for_selector(".tab-panel")
    page.wait_for_selector("[data-test=account-chip]:text-is('fps@test.dev')")
    check("session restored after restarting the hub", True)
    check("password never stored", "pw-fps" not in json.dumps(page.evaluate("Object.assign({}, localStorage)")))
    tab(page, "website"); page.click("[data-link='#/store']")
    check("website links open the test site", opened(page)[-1] == SITE + "/#/store")
    page.goto(BASE + "#/home"); page.wait_for_selector("[data-test=home-account]")
    check("Home shows the account", page.inner_text("[data-test=home-account]") == "fps@test.dev (Free)")
    check("no console errors, blocked requests or CSP violations", not errors, errors)
    ctx.close()

    print("Pro member")
    ctx, page, errors = open_page()
    tab(page, "account"); page.fill("[data-test=email]", "pro@test.dev"); page.fill("[data-test=password]", "pw-pro"); page.click("[data-test=signin]")
    page.wait_for_selector("[data-test=pro-all]")
    check("Pro: membership and everything included", page.inner_text("[data-test=account-membership]") == "Lio Tweaks Pro" and page.inner_text("[data-test=account-packs]") == "Lio FPS Boost, Input Delay Pack, Lio Ping Reducer")
    tab(page, "fortnite"); page.wait_for_selector("[data-pro-guide=pro-network] .badge-ready")
    page.click("[data-pro-guide=pro-network]"); page.wait_for_selector("[data-guide=pro-network]")
    check("Pro guide loaded from the database and shown", "Use Ethernet" in page.inner_text("[data-guide=pro-network]"))
    tab(page, "optimizer"); page.click("[data-test=install-engine]"); page.wait_for_selector("[data-test=scan]")
    check("Pro downloads the Ultimate engine", LOG["downloads"][-1] == ("ultimate", True))
    page.click("[data-test=scan]"); page.wait_for_selector("[data-test=tweaks]")
    check("Pro scans all three packs", [c for c in calls(page, "engine_run") if c["action"] == "scan"][-1]["packs"] == ["fps", "input", "network"])
    check("Pro: no errors", not errors, errors)
    ctx.close()

    print("macOS")
    ctx, page, errors = open_page("macos")
    check("Optimizer tab labelled Windows only", page.locator("[data-tab=optimizer] [data-test=windows-only]").count() == 1)
    check("overview explains what's Windows-only", page.locator("[data-test=windows-only-note]").count() == 1)
    tab(page, "optimizer"); page.wait_for_selector("[data-test=gate-not-windows]")
    check("Optimizer says Windows only and offers nothing to click", page.locator("[data-test=gate-not-windows] button").count() == 0)
    tab(page, "analysis"); page.click("[data-test=run-analysis]"); page.wait_for_selector("[data-test=analysis-facts]")
    check("basic analysis works on macOS", page.locator("[data-test=gate-not-windows]").count() == 1)
    tab(page, "recommendations")
    check("no Windows-only tip on macOS", page.locator("[data-rec=optimizer]").count() == 0)
    shot(page, "10-macos-optimizer")
    check("macOS: no errors", not errors, errors)
    ctx.close()

    print("Browser preview")
    ctx, page, errors = open_page(None)
    tab(page, "analysis"); page.click("[data-test=run-analysis]")
    page.wait_for_selector("[data-test=analysis-msg]:not(:empty)")
    check("preview explains analysis needs the app", "needs the Lio Hub app" in page.inner_text("[data-test=analysis-msg]"))
    ctx.close()
    browser.close()

srv.shutdown()
print(f"\n{passed} passed, {len(failed)} failed")
if failed: print("FAILED:", *failed, sep="\n  "); sys.exit(1)
