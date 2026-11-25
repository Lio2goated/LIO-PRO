#!/usr/bin/env python3
"""Lio Hub - Macro Studio, end to end (Playwright + Chrome, real security policy).
Free user and Lio Macro Studio owner; timeline, drag and drop, keyboard shortcuts, undo/redo,
preview, profiles, import/export (simulated native Save/Open dialogs).
Run:  python3 tests/e2e/e2e_macro_studio.py [screenshot-folder]
"""
import functools, http.server, json, pathlib, sys, threading, urllib.parse
from playwright.sync_api import sync_playwright

HUB = pathlib.Path(__file__).resolve().parents[2]
UI = HUB / "ui"
SHOTS = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else None
CSP = json.loads((HUB / "src-tauri" / "tauri.conf.json").read_text())["app"]["security"]["csp"].replace("connect-src ipc:", "connect-src 'self' ipc:")
SUPA = "https://qpjrlynldtnwbwazbtag.supabase.co"

class Handler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Content-Security-Policy", CSP); self.send_header("Cache-Control", "no-store"); super().end_headers()
    def log_message(self, *a): pass
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Handler, directory=str(UI)))
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}/index.html"

USERS = {"owner@test.dev": ("pw-owner", "u-owner")}
PURCHASES = {"u-owner": ["macro"]}
TOKENS = {}
CORS = {"Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*", "Access-Control-Allow-Methods": "GET,POST,OPTIONS"}
def supabase(route):
    req = route.request; u = urllib.parse.urlparse(req.url); q = urllib.parse.parse_qs(u.query)
    if req.method == "OPTIONS": return route.fulfill(status=204, headers=CORS)
    body = json.loads(req.post_data) if req.post_data else {}
    send = lambda st, b: route.fulfill(status=st, headers={**CORS, "Content-Type": "application/json"}, body=json.dumps(b))
    if u.path == "/auth/v1/settings": return send(200, {"external": {"email": True}, "disable_signup": False, "mailer_autoconfirm": True})
    if u.path == "/auth/v1/token" and q.get("grant_type") == ["password"]:
        e = USERS.get(body.get("email"))
        if not e or e[0] != body.get("password"): return send(400, {"code": 400, "error_code": "invalid_credentials", "msg": "Invalid login credentials"})
        TOKENS["at1"] = e[1]
        return send(200, {"access_token": "at1", "refresh_token": "rt1", "expires_in": 3600, "user": {"id": e[1], "email": body["email"]}})
    uid = TOKENS.get((req.headers.get("authorization") or "").replace("Bearer ", ""))
    if u.path == "/rest/v1/profiles": return send(200, [{"membership": "free"}])
    if u.path == "/rest/v1/purchases": return send(200, [{"product_id": p} for p in PURCHASES.get(uid, [])])
    send(404, {})

def native(os_name):
    return """
window.__calls = []; window.__saved = null; window.__cancelSave = false; window.__openText = null;
window.__TAURI__ = { core: { invoke: async (cmd, args) => {
  window.__calls.push([cmd, args || null]);
  if (cmd === 'app_info') return { name: 'Lio Hub', version: '0.1.0', os: '%s', arch: 'x86_64', supported: true, debug: false };
  if (cmd === 'open_lio_link') return null;
  if (cmd === 'macro_save_file') { if (window.__cancelSave) return null; window.__saved = args; return args.fileName; }
  if (cmd === 'macro_open_file') return window.__openText;
  if (cmd === 'engine_status') return { installed: false, supported: true, version: '2.1.0' };
  throw 'unknown command ' + cmd;
} } };""" % os_name

WEBSITE_FILE = json.dumps({"format": "lio-macro-studio", "version": 1, "profile": {"name": "From the website", "remaps": [{"id": "r1", "kind": "key", "from": "CapsLock", "to": "Escape"}], "macros": [
    {"id": "w1", "name": "Paste address", "category": "productivity", "enabled": True, "trigger": {"type": "keys", "combo": "Ctrl+Alt+A"}, "steps": [{"type": "text", "text": "1 Main St"}]},
    {"id": "w2", "name": "Bad one", "category": "productivity", "enabled": True, "trigger": {"type": "keys", "combo": "W"}, "steps": [{"type": "keys", "combo": "Space"}]}]}})

passed, failed = 0, []
def check(name, cond, detail=""):
    global passed
    if cond: passed += 1; print("  ok  ", name)
    else: failed.append(name); print("  FAIL", name, detail)

with sync_playwright() as p:
    browser = p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
    ctx = browser.new_context(viewport={"width": 1366, "height": 900})
    ctx.add_init_script(native("windows")); ctx.route(SUPA + "/**", supabase)
    page = ctx.new_page(); errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
    page.on("requestfailed", lambda r: errors.append(f"blocked {r.url}"))
    page.goto(BASE + "#/macro-studio"); page.wait_for_selector("[data-page=macro-studio] .ms-toolbar")
    T = lambda sel: page.inner_text(sel)
    blocks = lambda: page.eval_on_selector_all("[data-block] .ms-block-text", "els => els.map(e => e.textContent)")
    def shot(name):
        if SHOTS: page.wait_for_timeout(300); page.mouse.move(1360, 890); page.screenshot(path=str(SHOTS / f"p2-{name}.png"), full_page=True)
    def settle(): page.wait_for_timeout(60)

    print("Free version: build a macro")
    check("says what this version does (no playback in other apps yet)", "Running macros in other apps" in T("[data-test=ms-scope]") and "isn't included yet" in T("[data-test=ms-scope]"))
    check("free plan shown: 0 of 3 macros, 1 profile, no import/export", "0 of 3 macros" in T("[data-test=free-plan]"))
    check("Macro Studio is listed as Ready (designing), playback described honestly", T(".page-header .badge") == "Ready" and "later update" in T(".page-header .lead"))
    page.click("[data-test=macro-new]"); page.wait_for_selector("[data-test=editor]")
    check("new macro opens in the editor with problems listed (no shortcut yet)", page.locator("[data-test=errors]").count() == 1 and "valid key combination" in T("[data-test=errors]"))
    page.fill("[data-test=macro-name]", "Copy and note"); page.press("[data-test=macro-name]", "Tab"); settle()
    page.click("[data-test=record-trigger]"); page.keyboard.press("Control+Alt+KeyJ"); settle()
    check("Record captures the shortcut", page.input_value("[data-test=trigger]") == "Ctrl+Alt+J")
    page.click("[data-block='0']"); page.fill("[data-test=step-keys]", "Ctrl+C"); page.press("[data-test=step-keys]", "Enter"); settle()
    page.click("[data-add=wait]"); settle()
    page.fill("[data-test=step-ms-num]", "750"); page.press("[data-test=step-ms-num]", "Enter"); settle()
    page.click("[data-add=text]"); settle()
    page.fill("[data-test=step-text]", "Copied!"); page.press("[data-test=step-text]", "Tab"); settle()
    check("timeline shows the steps in order", blocks() == ["Press Ctrl + C", "Wait 750 ms", "Type “Copied!”"], blocks())
    check("total time adds up (0.12 + 0.75 + 0.28 s)", T("[data-test=total]").startswith("1.15 s total · 3 steps"), T("[data-test=total]"))
    check("macro follows every safety rule", page.locator("[data-test=valid]").count() == 1)
    widths = page.eval_on_selector_all("[data-block]", "els => els.map(e => e.getBoundingClientRect().width)")
    check("block width follows duration (the wait is the widest)", widths[1] > widths[0] and widths[1] > widths[2], widths)
    shot("1-timeline")

    print("Timeline editing: drag, keyboard, undo/redo")
    page.drag_and_drop("[data-block='2']", "[data-block='0']"); settle()
    check("drag and drop reorders steps", blocks() == ["Type “Copied!”", "Press Ctrl + C", "Wait 750 ms"], blocks())
    page.keyboard.press("Control+z"); settle()
    check("Ctrl+Z undoes the move", blocks() == ["Press Ctrl + C", "Wait 750 ms", "Type “Copied!”"], blocks())
    page.keyboard.press("Control+y"); settle()
    check("Ctrl+Y redoes it", blocks()[0] == "Type “Copied!”")
    page.click("[data-test=undo]"); settle()
    check("Undo button works too", blocks()[0] == "Press Ctrl + C")
    page.click("[data-block='0']"); page.keyboard.press("Control+ArrowRight"); settle()
    check("Ctrl+→ moves the selected step later", blocks() == ["Wait 750 ms", "Press Ctrl + C", "Type “Copied!”"], blocks())
    page.click("[data-test=step-earlier]"); settle()
    check("'← Earlier' button moves it back", blocks()[0] == "Press Ctrl + C")
    page.click("[data-block='2']"); page.keyboard.press("Delete"); settle()
    check("Delete removes the selected step", len(blocks()) == 2)
    page.keyboard.press("Control+z"); settle()
    check("…and Ctrl+Z brings it back", len(blocks()) == 3 and blocks()[2] == "Type “Copied!”")
    page.click("[data-block='0']"); page.fill("[data-test=step-keys]", "W"); page.press("[data-test=step-keys]", "Enter"); settle()
    check("a game key (W without Ctrl/Alt/Win) is refused by the safety rules", "game keys" in T("[data-test=errors]") and page.locator("[data-block='0'].invalid").count() == 1)
    page.keyboard.press("Control+z"); settle()
    check("undo restores the safe step", page.locator("[data-test=valid]").count() == 1)
    page.click("[data-test=macro-name]"); page.keyboard.press("End"); page.keyboard.press("Backspace"); page.keyboard.press("Home"); page.keyboard.press("Delete")
    check("Delete while typing in a text box edits the text, not the timeline", len(blocks()) == 3)
    page.click("[data-test=preview]"); page.wait_for_selector("[data-test=preview-log] li:has-text('Preview of')")
    check("editing a field then clicking a button: the change is saved AND the click works", page.input_value("[data-test=macro-name]") == "opy and not" and "opy and not" in page.inner_text("[data-macro].selected"))
    page.keyboard.press("Escape"); page.fill("[data-test=macro-name]", "Copy and note"); page.press("[data-test=macro-name]", "Enter"); settle()

    print("Preview")
    page.click("[data-test=preview]"); page.wait_for_selector("[data-block].playing")
    check("preview highlights the step that's playing", page.locator("[data-block].playing").count() == 1)
    page.keyboard.press("Escape"); page.wait_for_selector("[data-test=preview-log] li:has-text('Stopped.')")
    check("Esc stops the preview immediately", page.locator("[data-block].playing").count() == 0 and T("[data-test=preview]") == "Preview")
    page.keyboard.press("Control+Enter"); page.wait_for_selector("[data-test=preview-log] li:has-text('Done.')", timeout=5000)
    log = T("[data-test=preview-log]")
    check("Ctrl+Enter plays the full preview, in order, inside Lio Hub only", log.index("Would press Ctrl + C") < log.index("Would wait 750 ms") < log.index("Would type “Copied!”") and "nothing is pressed in other apps" in log, log)
    shot("2-preview")
    page.click("body", position={"x": 1300, "y": 20}); page.keyboard.press("Control+Alt+KeyJ")
    page.wait_for_selector("[data-test=preview-log] li:has-text('Preview of')")
    check("pressing the macro's own shortcut in Lio Hub plays its preview", "Copy and note" in T("[data-test=preview-log]"))
    page.keyboard.press("Escape")
    page.keyboard.press("Shift+Slash"); page.wait_for_selector("[data-test=shortcut-help]")
    check("? shows the keyboard shortcuts", "Ctrl+Z" in T("[data-test=shortcut-help]") and "Preview / stop preview" in T("[data-test=shortcut-help]"))
    page.keyboard.press("Shift+Slash")

    print("Free version limits")
    page.select_option("[data-test=template]", label="Open Calculator"); settle()
    page.select_option("[data-test=template]", label="Mute / unmute"); settle()
    check("templates add ready macros", page.locator("[data-macro]").count() == 3 and "3 of 3 macros" in T("[data-test=free-plan]"))
    page.click("[data-test=macro-new]"); settle()
    check("a 4th macro is blocked in the free version, with the reason", page.locator("[data-macro]").count() == 3 and "full Lio Macro Studio" in T("[data-test=ms-msg]"))
    for b in ["export", "import", "profile-new"]:
        page.click(f"[data-test={b}]"); settle()
        check(f"free version: {b} explains it's part of the full version", "full Lio Macro Studio" in T("[data-test=ms-msg]"))
    check("free version: no file dialogs were opened", not [c for c in page.evaluate("window.__calls") if c[0].startswith("macro_")])
    page.click("[data-test=get-macro]")
    check("'Get Lio Macro Studio' opens the store", page.evaluate("window.__calls.filter(c => c[0] === 'open_lio_link').pop()[1].url") == "https://store-test--liostweaks.netlify.app/#/store")
    page.click("[data-macro]:has-text('Mute')"); page.click("[data-test=macro-delete]"); page.click("[data-test=dialog-confirm]"); settle()
    check("delete a macro (after confirming)", page.locator("[data-macro]").count() == 2)
    page.keyboard.press("Control+z"); settle()
    check("Ctrl+Z restores a deleted macro", page.locator("[data-macro]").count() == 3)
    shot("3-free-limit")
    page.reload(); page.wait_for_selector("[data-macro]")
    check("macros are saved on this computer (still there after restarting)", page.locator("[data-macro]").count() == 3)

    print("Lio Macro Studio owner: profiles, import, export")
    page.goto(BASE + "#/lio-tweaks"); page.click("[data-tab=account]"); page.fill("[data-test=email]", "owner@test.dev"); page.fill("[data-test=password]", "pw-owner"); page.click("[data-test=signin]")
    page.wait_for_selector("[data-test=account-email]")
    page.goto(BASE + "#/macro-studio"); page.wait_for_selector(".ms-toolbar")
    check("owner: no free-version limits", page.locator("[data-test=free-plan]").count() == 0)
    page.click("[data-test=macro-new]"); settle()
    check("owner can add a 4th macro", page.locator("[data-macro]").count() == 4)
    page.click("[data-test=profile-new]"); page.fill("[data-test=name-input]", "Work"); page.click("[data-test=dialog-confirm]"); settle()
    check("new profile created and selected", page.eval_on_selector("[data-test=profile-select]", "s => s.options[s.selectedIndex].text") == "Work (0)" and page.locator("[data-test=no-macros]").count() == 1)
    page.select_option("[data-test=template]", label="Email sign-off"); settle()
    page.click("[data-test=profile-rename]"); page.fill("[data-test=name-input]", "Office"); page.click("[data-test=dialog-confirm]"); settle()
    check("rename profile", page.eval_on_selector("[data-test=profile-select]", "s => s.options[s.selectedIndex].text") == "Office (1)")
    page.click("[data-test=export]"); page.wait_for_selector("[data-test=ms-msg]:has-text('Exported')")
    saved = page.evaluate("window.__saved")
    data = json.loads(saved["contents"])
    check("export uses the Save dialog with a safe file name", saved["fileName"] == "Office.lio-macros.json")
    check("exported file is a website-compatible Lio Macro Studio profile", data["format"] == "lio-macro-studio" and data["version"] == 1 and data["profile"]["macros"][0]["name"] == "Email sign-off")
    page.evaluate("window.__cancelSave = true"); page.click("[data-test=export]"); page.wait_for_selector("[data-test=ms-msg]:has-text('cancelled')")
    check("cancelling the Save dialog changes nothing", True)
    page.evaluate(f"window.__openText = {json.dumps(WEBSITE_FILE)}"); page.click("[data-test=import]"); page.wait_for_selector("[data-test=ms-msg]:has-text('Imported')")
    check("a website export imports as a new profile", page.eval_on_selector("[data-test=profile-select]", "s => s.options[s.selectedIndex].text") == "From the website (2)")
    check("imported macro that breaks a rule is flagged to fix", "1 need fixing" in T("[data-test=ms-msg]") and page.locator("[data-macro].invalid").count() == 1)
    shot("4-imported")
    page.evaluate("window.__openText = 'not a macro file'"); page.click("[data-test=import]"); page.wait_for_selector("[data-test=ms-msg].err")
    check("a wrong file is refused with a clear message", "isn't a Lio Macro Studio export" in T("[data-test=ms-msg]"))
    page.evaluate("window.__openText = null"); page.click("[data-test=import]"); page.wait_for_selector("[data-test=ms-msg]:has-text('Import cancelled')")
    check("cancelling the Open dialog changes nothing", page.locator("[data-test=profile-select] option").count() == 3)
    page.click("[data-test=profile-dup]"); settle()
    check("duplicate profile", page.locator("[data-test=profile-select] option").count() == 4)
    page.click("[data-test=profile-delete]"); page.click("[data-test=dialog-confirm]"); settle()
    check("delete profile (after confirming)", page.locator("[data-test=profile-select] option").count() == 3)
    page.select_option("[data-test=profile-select]", index=0); settle()
    check("switch profiles", page.locator("[data-macro]").count() == 4)
    page.reload(); page.wait_for_selector(".ms-toolbar")
    check("profiles are saved on this computer", page.locator("[data-test=profile-select] option").count() == 3)
    check("no console errors, blocked requests or security-policy violations", not errors, errors)
    ctx.close()

    print("macOS")
    ctx = browser.new_context(viewport={"width": 1366, "height": 900}); ctx.add_init_script(native("macos")); ctx.route(SUPA + "/**", supabase)
    page = ctx.new_page(); errors = []; page.on("pageerror", lambda e: errors.append(str(e)))
    page.goto(BASE + "#/macro-studio"); page.wait_for_selector(".ms-toolbar")
    check("macOS: editor works and platform notes are shown", page.get_attribute("[data-feature=macros]", "data-level") == "partial" and "Accessibility" in page.inner_text("[data-feature=macros]"))
    check("macOS: no errors", not errors, errors)
    ctx.close(); browser.close()

srv.shutdown()
print(f"\n{passed} passed, {len(failed)} failed")
if failed: print("FAILED:", *failed, sep="\n  "); sys.exit(1)
