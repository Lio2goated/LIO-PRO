"""Void Gaming Tweaks homepage + design system (Phase 2): desktop and mobile screenshots, fake Supabase.
Checks: no script errors, header/nav/router and mobile menu work, auth chip still set, homepage has no old brand
text, existing pages still render. Fonts come from @fontsource if installed in /tmp/fonts (npm i @fontsource/sora
@fontsource/inter there); otherwise the font check is skipped.
Run from the repo root:  python3 packs-src/tests/void/e2e_void_home.py   (needs Playwright + Chrome)"""
import functools, http.server, json, pathlib, re, sys, threading
from playwright.sync_api import sync_playwright

REPO = pathlib.Path(__file__).resolve().parents[3]
PUB, OUT = REPO / "public", pathlib.Path(__file__).resolve().parent / "results"; OUT.mkdir(parents=True, exist_ok=True)
FAKE_SB = (REPO / "packs-src/tests/ps5/fake-supabase.js").read_text()
FONTS = pathlib.Path("/tmp/fonts/node_modules/@fontsource")
font_files = {f"sora-{w}": FONTS / f"sora/files/sora-latin-{w}-normal.woff2" for w in (600, 700, 800)}
font_files.update({f"inter-{w}": FONTS / f"inter/files/inter-latin-{w}-normal.woff2" for w in (400, 500, 600, 700)})
HAVE_FONTS = all(f.exists() for f in font_files.values())
FONT_CSS = "".join(f"@font-face{{font-family:'{k.split('-')[0].title()}';font-weight:{k.split('-')[1]};font-style:normal;font-display:swap;src:url(https://fonts.gstatic.com/local/{k}.woff2) format('woff2')}}" for k in font_files)

class H(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(H, directory=str(PUB)))
threading.Thread(target=srv.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{srv.server_port}/"

def font_route(route):
    url = route.request.url
    if "fonts.googleapis.com" in url: return route.fulfill(status=200, body=FONT_CSS, headers={"content-type": "text/css"})
    m = re.search(r"/local/([a-z]+-\d+)\.woff2", url)
    if m and m.group(1) in font_files: return route.fulfill(status=200, body=font_files[m.group(1)].read_bytes(), headers={"content-type": "font/woff2"})
    route.abort()

fails, notes = [], []
def check(name, ok, detail=""):
    print(("  ok    " if ok else "  FAIL  ") + name + ("" if ok else f" -> {detail}")); (None if ok else fails.append(name))

with sync_playwright() as p:
    b = p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
    for label, vp, mobile in [("desktop", {"width": 1440, "height": 900}, False), ("mobile", {"width": 390, "height": 844}, True)]:
        ctx = b.new_context(viewport=vp, device_scale_factor=1 if not mobile else 2, is_mobile=mobile, has_touch=mobile)
        ctx.add_init_script(f"window.__FAKE = {json.dumps({'user': None, 'ps5Table': False})};")
        ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE_SB, headers={"content-type": "application/javascript"}))
        ctx.route(re.compile(r"https://fonts\.(googleapis|gstatic)\.com/.*"), font_route)
        ctx.route(re.compile(r"https://(?!127\.0\.0\.1).*"), lambda r: r.abort())
        pg = ctx.new_page(); errs = []
        pg.on("pageerror", lambda e: errs.append(str(e)))
        pg.goto(BASE + "#/"); pg.wait_for_selector(".v-hero h1"); pg.wait_for_timeout(2600)
        pg.evaluate("document.querySelectorAll('.reveal').forEach(e=>e.classList.add('in'))"); pg.wait_for_timeout(900)
        pg.screenshot(path=str(OUT / f"home-{label}-hero.png"))
        pg.screenshot(path=str(OUT / f"home-{label}-full.png"), full_page=True)
        check(f"[{label}] no page script errors on home", not errs, errs[:3])
        if HAVE_FONTS: check(f"[{label}] fonts loaded (Sora + Inter)", pg.evaluate("document.fonts.check('800 40px Sora') && document.fonts.check('400 16px Inter')"))
        else: print(f"  skip  [{label}] fonts (not installed in /tmp/fonts)")
        check(f"[{label}] featured guides + games still filled by guides.js", pg.locator("#featuredGuides > *").count() > 0 and pg.locator("#gamesGrid > *").count() > 0)
        check(f"[{label}] account chip set by auth.js", pg.inner_text("#accountChip").strip() == "Not logged in", pg.inner_text("#accountChip"))
        check(f"[{label}] no old brand text on the home view", not re.search(r"lio", pg.inner_text('[data-view="home"]'), re.I))
        check(f"[{label}] home links to the free Optimization Center", pg.locator('[data-view=home] a.card[href="#/optimize"]').count() == 1)
        check(f"[{label}] no fake urgency, sold counts or crossed-out prices on home", not re.search(r"sale ends|\bsold\b|% off|limited time", pg.inner_text('[data-view="home"]'), re.I) and pg.locator('[data-view=home] s, [data-view=home] del').count() == 0)
        if mobile:
            pg.click("#navToggle"); pg.wait_for_timeout(300)
            check("[mobile] menu opens", pg.locator("#mainNav.open").count() == 1)
            pg.screenshot(path=str(OUT / "home-mobile-menu.png"))
            pg.click('#mainNav a[data-route="store"]'); pg.wait_for_timeout(500)
        else:
            pg.click('#mainNav a[data-route="store"]'); pg.wait_for_timeout(500)
        check(f"[{label}] nav routes to the store and marks it active", pg.locator('.view[data-view="store"].active').count() == 1 and pg.locator('#mainNav a.active[data-route="store"]').count() == 1)
        if not mobile:
            for route in ["store", "tools", "pro", "account", "download", "guides", "dashboard", "optimize"]:
                errs.clear(); pg.goto(BASE + f"#/{route}"); pg.wait_for_timeout(500)
                check(f"[desktop] #/{route} renders without script errors", pg.locator(f'.view.active').count() == 1 and pg.locator('.view[data-view="notfound"].active').count() == 0 and not errs, errs[:2])
                if route in ("store", "tools"): pg.screenshot(path=str(OUT / f"page-{route}-desktop.png"))
        ctx.close()
    b.close()
srv.shutdown()
print(f"\n{len(fails)} failed"); sys.exit(1 if fails else 0)
