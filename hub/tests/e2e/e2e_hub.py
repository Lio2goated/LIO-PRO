#!/usr/bin/env python3
"""Lio Hub interface tests (Playwright + Chrome).

Serves hub/ui/ with the same Content-Security-Policy as the app and simulates the
native side (Windows / macOS) or runs in plain browser preview mode.
Run:  python3 tests/e2e/e2e_hub.py [screenshot-folder]
"""
import functools, http.server, json, pathlib, sys, threading
from playwright.sync_api import sync_playwright

UI = pathlib.Path(__file__).resolve().parents[2] / "ui"
SHOTS = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else None
CSP = json.loads((UI.parent / "src-tauri" / "tauri.conf.json").read_text())["app"]["security"]["csp"].replace("connect-src ipc:", "connect-src 'self' ipc:")

class Handler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Content-Security-Policy", CSP); self.send_header("Cache-Control", "no-store"); super().end_headers()
    def log_message(self, *a): pass

srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Handler, directory=str(UI)))
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}/index.html"

def mock(os_name):
    return """
      window.__calls = [];
      window.__TAURI__ = { core: { invoke: async (cmd, args) => {
        window.__calls.push([cmd, args || null]);
        if (cmd === 'app_info') return { name: 'Lio Hub', version: '0.1.0', os: '%s', arch: 'x86_64', supported: true, debug: false };
        if (cmd === 'open_lio_link') return null;
        throw new Error('unknown command ' + cmd);
      } } };""" % os_name

passed, failed = 0, []
def check(name, cond, detail=""):
    global passed
    if cond: passed += 1; print("  ok  ", name)
    else: failed.append(name); print("  FAIL", name, detail)

with sync_playwright() as p:
    browser = p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])

    def open_page(os_name=None, hash_="", storage=None):
        ctx = browser.new_context(viewport={"width": 1280, "height": 800})
        if os_name: ctx.add_init_script(mock(os_name))
        if storage: ctx.add_init_script("localStorage.setItem('lio-hub:settings:v1', %s)" % json.dumps(json.dumps(storage)))
        page = ctx.new_page()
        errors = []
        page.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
        page.on("response", lambda r: errors.append(f"{r.status} {r.url}") if r.status >= 400 else None)
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.goto(BASE + hash_)
        page.wait_for_selector(".page")
        return ctx, page, errors

    # ---------------- Windows ----------------
    print("Windows (simulated native app)")
    ctx, page, errors = open_page("windows")
    check("boots to Home", page.locator("[data-page=home]").count() == 1)
    links = page.locator("[data-nav]")
    check("sidebar has all 7 sections", links.count() == 7, links.count())
    check("sidebar groups: Lio, Lio Devices", page.locator(".nav-title").all_inner_texts() == ["LIO", "LIO DEVICES"], page.locator(".nav-title").all_inner_texts())
    check("platform chip says Windows", page.inner_text("[data-test=platform-chip]") == "Windows")
    check("home shows platform Windows", page.inner_text("[data-test=platform]") == "Windows")
    check("no unsupported-platform warning on Windows", page.locator("[data-test=unsupported-note]").count() == 0)
    check("home lists 6 section cards", page.locator(".module-card").count() == 6)
    check("Home is marked current", page.get_attribute("[data-nav=home]", "aria-current") == "page")
    if SHOTS: page.wait_for_timeout(450); page.mouse.move(1270, 790); page.wait_for_timeout(250); page.screenshot(path=str(SHOTS / "windows-1-home.png"))

    expected = {"lio-tweaks": "Ready", "macro-studio": "Ready", "lio-controller": "Planned", "lio-keyboard": "Planned", "lio-mouse": "Planned", "settings": "Ready"}
    for i, (mid, badge) in enumerate(expected.items(), start=2):
        page.click(f"[data-nav={mid}]")
        page.wait_for_selector(f"[data-page={mid}]")
        check(f"{mid}: opens and is marked current", page.get_attribute(f"[data-nav={mid}]", "aria-current") == "page")
        check(f"{mid}: honest status badge '{badge}'", page.inner_text(".page-header .badge").strip() == badge, page.inner_text(".page-header .badge"))
        if SHOTS: page.wait_for_timeout(450); page.mouse.move(1270, 790); page.wait_for_timeout(250); page.screenshot(path=str(SHOTS / f"windows-{i}-{mid}.png"), full_page=True)

    page.click("[data-nav=lio-tweaks]"); page.wait_for_selector("[data-page=lio-tweaks] .tab-panel")
    check("Lio Tweaks section has its tabs (details in e2e_lio_tweaks.py)", page.locator("[data-page=lio-tweaks] [role=tab]").count() == 7)
    page.click("[data-tab=website]"); page.click("[data-link='#/store']")
    page.wait_for_selector("[data-tab=website][aria-selected=true]")
    call = page.evaluate("window.__calls.find(c => c[0] === 'open_lio_link')")
    check("website button asks the app to open a Lio Tweaks page", call[1] == {"url": "https://store-test--liostweaks.netlify.app/#/store"}, call)

    page.click("[data-nav=macro-studio]"); page.wait_for_selector("[data-page=macro-studio] [data-test=macro-rules]")
    rules = page.inner_text("[data-test=macro-rules]")
    check("Macro Studio shows the safety rules", all(s in rules for s in ["blocked while a game is running", "turbo", "never uploaded"]), rules)
    check("Macro Studio editor is there and says running macros in other apps isn't included yet (details in e2e_macro_studio.py)", page.locator("[data-test=macro-new]").count() == 1 and "isn't included yet" in page.inner_text("[data-test=ms-scope]"))

    for d in ["lio-controller", "lio-keyboard", "lio-mouse"]:
        page.click(f"[data-nav={d}]"); page.wait_for_selector(f"[data-page={d}]")
        check(f"{d}: says the device isn't released", "hasn't been released yet" in page.inner_text("[data-test=device-not-released]"))
        check(f"{d}: no device controls (nothing fake)", page.locator(f"[data-page={d}] button, [data-page={d}] input, [data-page={d}] select").count() == 0)
        check(f"{d}: device features marked Planned", page.get_attribute("[data-feature=lioDevices]", "data-level") == "planned")

    # Settings
    page.click("[data-nav=settings]"); page.wait_for_selector("[data-page=settings]")
    check("support table lists every feature", page.locator("[data-test=support-table] tbody tr").count() == 10)
    check("current platform column highlighted", page.inner_text("[data-test=support-table] thead th.current") == "WINDOWS")
    check("about: release build on Windows", "Release build" in page.inner_text("[data-test=about]"))
    page.select_option("[data-test=start-page]", "macro-studio")
    page.click("label[for=set-reduceMotion]")
    check("reduce motion applied", page.evaluate("document.documentElement.classList.contains('reduce-motion')"))
    page.click("label[for=set-compactSidebar]")
    check("compact sidebar hides labels", not page.locator(".nav-text").first.is_visible())
    check("compact sidebar: nothing cut off at the bottom", not page.locator("[data-test=platform-chip]").is_visible())
    check("messages don't pile up", page.locator(".toast").count() == 1, page.locator(".toast").count())
    if SHOTS: page.wait_for_timeout(450); page.mouse.move(1270, 790); page.wait_for_timeout(250); page.screenshot(path=str(SHOTS / "windows-8-compact.png"))
    page.goto(BASE); page.wait_for_selector(".page")
    check("start page preference survives a restart", page.locator("[data-page=macro-studio]").count() == 1)
    check("reduce motion survives a restart", page.evaluate("document.documentElement.classList.contains('reduce-motion')"))
    page.click("[data-nav=settings]"); page.wait_for_selector("[data-page=settings]")
    page.click("[data-test=reset]")
    page.goto(BASE); page.wait_for_selector(".page")
    check("reset restores defaults", page.locator("[data-page=home]").count() == 1 and not page.evaluate("document.documentElement.classList.contains('compact')"))

    page.goto(BASE + "#/does-not-exist"); page.wait_for_selector(".page")
    check("unknown address falls back to Home with a message", page.locator("[data-page=home]").count() == 1 and "doesn't exist" in page.inner_text(".toasts"))
    page.goto(BASE + "#/<script>"); page.wait_for_selector(".page")
    check("malformed address can't inject anything", page.locator("[data-page=home]").count() == 1 and page.evaluate("[...document.scripts].map(s => s.getAttribute('src'))") == ["shared-init.js", "shared/data-guides.js", "js/main.js"])

    page.goto(BASE); page.wait_for_selector(".page"); page.keyboard.press("Tab")
    check("keyboard: first Tab reaches 'Skip to content'", page.evaluate("document.activeElement.className") == "skip")
    check("Windows: no console errors or CSP violations", not errors, errors)
    ctx.close()

    # ---------------- Damaged settings ----------------
    print("Damaged settings file")
    ctx, page, errors = open_page("windows", storage={"startPage": "deleted", "reduceMotion": "yes", "compactSidebar": 7})
    check("bad saved values are ignored", page.locator("[data-page=home]").count() == 1 and not page.evaluate("document.documentElement.classList.contains('compact')"))
    check("no errors", not errors, errors)
    ctx.close()

    # ---------------- macOS ----------------
    print("macOS (simulated native app)")
    ctx, page, errors = open_page("macos", "#/settings")
    check("platform chip says macOS", page.inner_text("[data-test=platform-chip]") == "macOS")
    row = lambda label: page.locator("[data-test=support-table] tbody tr", has_text=label).locator("td.current .badge").inner_text()
    check("macOS: Windows optimizer marked Not supported", row("Windows optimizations") == "Not supported")
    check("macOS: analyzer partly supported", row("PC performance analyzer") == "Partly supported")
    page.click("[data-nav=macro-studio]"); page.wait_for_selector("[data-page=macro-studio] [data-feature=macros]")
    check("macOS: macros partly supported, permission note shown", page.get_attribute("[data-feature=macros]", "data-level") == "partial" and "Accessibility" in page.inner_text("[data-feature=macros]"))
    if SHOTS: page.wait_for_timeout(450); page.mouse.move(1270, 790); page.wait_for_timeout(250); page.screenshot(path=str(SHOTS / "macos-macro-studio.png"), full_page=True)
    check("macOS: no errors", not errors, errors)
    ctx.close()

    # ---------------- Browser preview ----------------
    print("Plain browser (design preview)")
    ctx, page, errors = open_page(None)
    check("preview chip shown", page.inner_text("[data-test=platform-chip]") == "Preview")
    check("preview note explains native features are off", "Design preview" in page.inner_text("[data-test=unsupported-note]"))
    check("preview: no errors", not errors, errors)
    ctx.close()

    # ---------------- A broken module doesn't take the hub down ----------------
    print("Fault isolation")
    ctx, page, errors = open_page("windows")
    page.evaluate("""async () => {
      const { startHub } = await import('./js/core/app.js');
      const mods = (await import('./js/modules/index.js')).default;
      const broken = { ...mods[1], mount() { throw new Error('boom'); } };
      location.hash = '#/lio-tweaks';
      await startHub({ root: document.getElementById('app'), modules: [mods[0], broken, ...mods.slice(2)] });
    }""")
    page.wait_for_selector("[data-page=lio-tweaks] .notice.err")
    check("a crashing section shows an error, the rest keeps working", "couldn't open" in page.inner_text("[data-page=lio-tweaks]"))
    page.click("[data-nav=settings]"); page.wait_for_selector("[data-page=settings]")
    check("other sections still open afterwards", page.locator("[data-page=settings]").count() == 1)
    ctx.close()
    browser.close()

srv.shutdown()
print(f"\n{passed} passed, {len(failed)} failed")
if failed: print("FAILED:", *failed, sep="\n  "); sys.exit(1)
