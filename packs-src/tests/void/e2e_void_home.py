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
        # Playwright runs the LAST matching route first, so the catch-all block goes first
        ctx.route(re.compile(r"https://(?!127\.0\.0\.1).*"), lambda r: r.abort())
        ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE_SB, headers={"content-type": "application/javascript"}))
        ctx.route(re.compile(r"https://fonts\.(googleapis|gstatic)\.com/.*"), font_route)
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
        check(f"[{label}] fake Supabase loaded (so the account checks are real)", pg.evaluate("!!(window.LT && LT.sb && window.__SBLOG)"))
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
        # --- Ultimate Bundle is the main featured product
        check(f"[{label}] Ultimate Bundle is the spotlight product at $79.99", pg.locator('#bundle .v-spot h3').inner_text().strip().upper().startswith("ULTIMATE") and "$79.99" in pg.inner_text('#bundle .v-spot'))
        check(f"[{label}] Void Pro shown at $15/month", "$15" in pg.inner_text('#bundle .v-cards') and "/mo" in pg.inner_text('#bundle .v-cards'))
        # --- login, sign-up and account links (fake Supabase: free@test.local / correct-horse)
        pg.goto(BASE + "#/"); pg.wait_for_selector(".v-hero h1")
        pg.click('[data-view=home] a[data-scroll="bundle"]'); pg.wait_for_timeout(900)
        check(f"[{label}] hero 'Get the Ultimate Bundle' scrolls to the bundle and stays on home", pg.locator('.view[data-view="home"].active').count() == 1 and pg.evaluate("document.getElementById('bundle').getBoundingClientRect().top < innerHeight*0.6"))
        if mobile:
            pg.click("#navToggle"); pg.wait_for_timeout(200); pg.click('#mainNav a[data-route="account"]')
        else:
            pg.click("#accountChip")
        pg.wait_for_timeout(400)
        check(f"[{label}] {'menu Account link' if mobile else 'header account chip'} opens the account page with the log-in form", pg.locator('.view[data-view="account"].active').count() == 1 and pg.locator("#loginForm").is_visible())
        pg.click('[data-tab="signup"]'); check(f"[{label}] Create Account tab shows the sign-up form", pg.locator("#signupForm").is_visible())
        pg.fill("#suEmail", "new@test.local"); pg.fill("#suPw", "longpassword1"); pg.fill("#suPw2", "longpassword1"); pg.click("#signupForm button[type=submit]"); pg.wait_for_timeout(400)
        check(f"[{label}] sign-up calls Supabase and says to confirm the email", "Account created" in pg.inner_text("#acctMsg") and pg.evaluate("window.__SBLOG.some(x => x.auth === 'signUp' && x.email === 'new@test.local')"))
        pg.click('[data-tab="forgot"]'); pg.fill("#fpEmail", "free@test.local"); pg.click("#forgotForm button[type=submit]"); pg.wait_for_timeout(400)
        check(f"[{label}] Forgot Password sends a reset request", "reset link" in pg.inner_text("#acctMsg") and pg.evaluate("window.__SBLOG.some(x => x.auth === 'reset')"))
        pg.click('[data-tab="login"]'); pg.fill("#loginEmail", "free@test.local"); pg.fill("#loginPw", "wrong"); pg.click("#loginForm button[type=submit]"); pg.wait_for_timeout(400)
        check(f"[{label}] wrong password shows an error and stays logged out", "incorrect" in pg.inner_text("#acctMsg").lower() and "Not logged in" in pg.inner_text("#accountChip"))
        pg.fill("#loginPw", "correct-horse"); pg.click("#loginForm button[type=submit]"); pg.wait_for_timeout(900)
        check(f"[{label}] log-in works and opens the dashboard", pg.locator('.view[data-view="dashboard"].active').count() == 1 and "free@test.local" in pg.inner_text("#accountChip"), pg.inner_text("#accountChip"))
        pg.goto(BASE + "#/account"); pg.wait_for_timeout(400)
        check(f"[{label}] account page shows the signed-in email", pg.locator("#acctSignedIn").is_visible() and "free@test.local" in pg.inner_text("#acctEmail"))
        pg.click('#acctSignedIn [data-action="logout"]'); pg.wait_for_timeout(700)
        check(f"[{label}] log-out works and returns to the homepage", "Not logged in" in pg.inner_text("#accountChip") and pg.locator('.view[data-view="home"].active').count() == 1 and pg.evaluate("window.__SBLOG.some(x => x.auth === 'signOut')"))
        pg.goto(BASE + "#/dashboard"); pg.wait_for_timeout(400)
        pg.click('[data-view=dashboard] a[href="#/account"]'); pg.wait_for_timeout(400)
        check(f"[{label}] dashboard 'Log In or Create Account' link opens the account page", pg.locator('.view[data-view="account"].active').count() == 1)
        pg.goto(BASE + "#/"); pg.wait_for_timeout(300); pg.click('footer a[href="#/account"]'); pg.wait_for_timeout(400)
        check(f"[{label}] footer Account link opens the account page", pg.locator('.view[data-view="account"].active').count() == 1)
        check(f"[{label}] no script errors during the account checks", not errs, errs[:3])
        if not mobile:
            for route in ["store", "tools", "pro", "account", "download", "guides", "dashboard", "optimize"]:
                errs.clear(); pg.goto(BASE + f"#/{route}"); pg.wait_for_timeout(500)
                check(f"[desktop] #/{route} renders without script errors", pg.locator(f'.view.active').count() == 1 and pg.locator('.view[data-view="notfound"].active').count() == 0 and not errs, errs[:2])
                if route in ("store", "tools"): pg.screenshot(path=str(OUT / f"page-{route}-desktop.png"))
        ctx.close()
    b.close()
srv.shutdown()
print(f"\n{len(fails)} failed"); sys.exit(1 if fails else 0)
