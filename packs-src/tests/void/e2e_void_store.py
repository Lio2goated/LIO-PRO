"""Void Gaming Tweaks NEW store (#/shop) and product pages. The old store (#/store) must keep working.
Checks the catalog rules (verified prices exact, pending prices never shown as a number), that every product page
has what-it-does, compatibility, installation, backups, undo and never-touched sections, that there is no checkout
or fake-urgency marketing, and that products.json (used by Stripe and the webhook) is unchanged.
A fake Supabase is loaded only so the page starts. Run from the repo root:  python3 packs-src/tests/void/e2e_void_store.py
"""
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


import subprocess
CAT = json.loads((PUB / "void-products.json").read_text())
PRODUCTS = CAT["products"]
fails = []
def check(name, ok, detail=""):
    print(("  ok    " if ok else "  FAIL  ") + name + ("" if ok else f" -> {detail}")); (None if ok else fails.append(name))

# ---- catalog rules (no browser)
VERIFIED = {"ultimate-bundle": 79.99, "void-optimizer": 49.99, "process-reducer": 14.99, "gpu-optimization": 17.99, "cpu-optimization": 17.99, "controller-optimizer": 19.99, "keyboard-mouse-optimizer": 19.99}
PENDING = {"fps-boost", "zero-delay", "ping-reducer"}
NOT_SOLD = re.compile(r"bios|custom (gaming )?os|wayz|playstation|xbox|console", re.I)
check("catalog has exactly the approved 10 PC products", sorted(p["slug"] for p in PRODUCTS) == sorted(list(VERIFIED) + list(PENDING)), [p["slug"] for p in PRODUCTS])
check("verified prices match the reference prices exactly", all(p["priceStatus"] == "verified" and p["price"] == VERIFIED[p["slug"]] for p in PRODUCTS if p["slug"] in VERIFIED))
check("unverified prices are pending with no number", all(p["priceStatus"] == "pending" and p["price"] is None for p in PRODUCTS if p["slug"] in PENDING))
check("no BIOS, custom OS, Wayz or console product in the store", not [p["name"] for p in PRODUCTS if NOT_SOLD.search(p["name"] + " " + p["slug"])])
B = next(p for p in PRODUCTS if p["slug"] == "ultimate-bundle")
check("bundle includes exactly Void Optimizer, FPS Boost, Zero Delay and Ping Reducer", sorted(B["includes"]) == sorted(["void-optimizer", "fps-boost", "zero-delay", "ping-reducer"]), B["includes"])
check("bundle says later products are not added automatically", "not added to the bundle automatically" in B["summary"])
check("no priority support promised anywhere (catalog or homepage)", not re.search(r"priority (setup )?(help|support)", json.dumps(CAT) + (PUB / "index.html").read_text(), re.I))
check("checkout disabled: no product has a payment link or purchase id yet", not re.search(r"buy\.stripe\.com|paymentLink|purchaseId", json.dumps(CAT)))
check("Void Pro stays $15/month", CAT["pro"]["price"] == 15 and CAT["pro"]["priceType"] == "monthly")
for p in PRODUCTS:
    need = ["summary", "compatibility", "install", "backups", "undo", "neverTouched", "files"] + (["changes"] if p["status"] == "in-testing" else ["planned", "plannedNote"])
    check(f"catalog: {p['slug']} has every required section", all(p.get(k) for k in need), [k for k in need if not p.get(k)])
    if p["status"] == "in-testing":
        check(f"catalog: {p['slug']} never changes the refresh rate (check only)", all(c["undo"] == "check" for c in p["changes"] if c["id"] == "refresh-rate") and not re.search(r"set .*refresh rate|highest refresh rate\b(?! it supports)", " ".join(c["what"] for c in p["changes"]), re.I))
        check(f"catalog: {p['slug']} every change has an undo rule", all(c["undo"] in ("undo", "check", "none", "none-needed") for c in p["changes"]))
# every listed change must be a real item in the tested engine (lio-hub-rebuild 97c67f0), in the right pack
ENGINE = subprocess.run(["git", "-C", str(REPO), "show", "97c67f0:packs-src/app/LioEngine.ps1"], capture_output=True, text=True).stdout
eng = {m.group(1): set(re.findall(r"'([a-z]+)'", m.group(2))) for m in re.finditer(r"@\{ Id = '([a-z-]+)'; Name = '[^']*'; Packs = ([^;]+);", ENGINE)}
check("engine source found (97c67f0)", len(eng) >= 20, len(eng))
for slug, pack in [("fps-boost", "fps"), ("zero-delay", "input"), ("ping-reducer", "network")]:
    listed = [c["id"] for c in next(p for p in PRODUCTS if p["slug"] == slug)["changes"]]
    real = [i for i, packs in eng.items() if pack in packs]
    check(f"{slug}: listed changes are exactly the engine's '{pack}' items", sorted(listed) == sorted(real), (sorted(set(listed) ^ set(real))))
for slug in ("void-optimizer", "ultimate-bundle"):
    listed = sorted(c["id"] for c in next(p for p in PRODUCTS if p["slug"] == slug)["changes"])
    check(f"{slug}: lists every engine change", listed == sorted(eng), sorted(set(listed) ^ set(eng)))
check("engine never changes the display mode (no SetFrequency / ChangeDisplaySettings)", not re.search(r"SetFrequency|ChangeDisplaySettings|DM_DISPLAYFREQUENCY", ENGINE))
base = subprocess.run(["git", "-C", str(REPO), "show", "6e82bd6:public/products.json"], capture_output=True, text=True).stdout
# products.json: only the approved refresh-rate wording (fps features) may differ; ids, prices, links, grants and downloads never
old_p, new_p = json.loads(base), json.loads((PUB / "products.json").read_text())
keys = ("id", "name", "price", "status", "paymentLink", "previousPaymentLinks", "grants", "downloads", "includes", "route")
check("products.json: same products, prices, payment links, grants and downloads as before", [p["id"] for p in old_p] == [p["id"] for p in new_p] and all(o.get(k) == n.get(k) for o, n in zip(old_p, new_p) for k in keys))
check("products.json: the only change is the refresh-rate wording (checks, never changes)", [(o["id"], k) for o, n in zip(old_p, new_p) for k in set(o) | set(n) if o.get(k) != n.get(k)] == [("fps", "features")] and not re.search(r"(?i)monitor set to its highest", json.dumps(new_p)) and "never changed automatically" in json.dumps(new_p))
def _store_js_only_names_changed():
    # store.js may differ from 6e82bd6 ONLY in the two approved Void display-name strings (pack names, download toast)
    orig = subprocess.run(["git", "-C", str(REPO), "show", "6e82bd6:public/assets/js/store.js"], capture_output=True, text=True).stdout
    now = (REPO / "public/assets/js/store.js").read_text()
    back = now.replace('const PACK_NAME = { fps: "Void FPS Boost", input: "Void Zero Delay", network: "Void Ping Reducer", ultimate: "Void Optimizer (all packs in one app)" };',
                       'const PACK_NAME = { fps: "Lio FPS Boost", input: "Input Delay Pack", network: "Lio Ping Reducer", ultimate: "Lio Ultimate Tweaks (all packs in one app)" };'
                       ).replace("Extract the zip, then open Void Gaming Tweaks.bat.", "Extract the zip, then open Lio Tweaks Optimizer.")
    # ... and the approved checkout-closing guard (no Buy button while config.js checkoutOpen is not true)
    back = back.replace('  // New checkout is closed while config.js checkoutOpen is not true: no product shows a Buy button\n  S.canBuy = (p) => LT.config.checkoutOpen === true && p.status',
                        '  S.canBuy = (p) => p.status')
    return bool(orig) and back == orig
# config.js and create-checkout.mjs may differ from 6e82bd6 ONLY by the approved checkout-closing change
CHECKOUT_CLOSE = {
    "public/assets/js/config.js": [('  stripePaymentLink: "",\n\n  // New checkout is CLOSED until the Void packages pass real Windows 10/11 testing and\n  // the owner approves opening it. While false, the Pro button starts no checkout at all\n  // (neither a Payment Link nor the checkout function). Existing members are not affected:\n  // "Manage subscription" (billing portal) and the Stripe webhook keep working.\n  checkoutOpen: false,\n',
                                    '  stripePaymentLink: "https://buy.stripe.com/bJe3cv2tW2nG8dfeHH0Jq01",\n')],
    "netlify/functions/create-checkout.mjs": [('  // New checkout is CLOSED until the owner opens it by setting CHECKOUT_OPEN=true in Netlify.\n  // Existing subscriptions are not affected (billing portal and webhook do not use this).\n  if (process.env.CHECKOUT_OPEN !== "true") return json(503, { error: "New Pro sign-ups are paused while Void Gaming Tweaks is being tested. Existing members are not affected." });\n', '')],
}
def _only_checkout_closed(f):
    orig = subprocess.run(["git", "-C", str(REPO), "show", f"6e82bd6:{f}"], capture_output=True, text=True).stdout
    back = (REPO / f).read_text()
    for new, old in CHECKOUT_CLOSE[f]:
        if back.count(new) != 1: return False
        back = back.replace(new, old)
    return bool(orig) and back == orig
check("old store (only 2 display names rebranded, checkout closed), login, access rules, webhook and database code unchanged", _store_js_only_names_changed() and all(_only_checkout_closed(f) for f in CHECKOUT_CLOSE) and all(subprocess.run(["git", "-C", str(REPO), "diff", "--quiet", "6e82bd6", "--", f]).returncode == 0 for f in ["public/assets/js/auth.js", "netlify/lib/entitlements.mjs", "netlify/lib/server.mjs", "netlify/functions/stripe-webhook.mjs", "netlify/functions/billing-portal.mjs", "supabase"]))
dl = (REPO / "netlify/functions/download.mjs").read_text()
check("download function still checks access before the 'being rebuilt' answer", dl.index("getEntitlements(db, user.id)") < dl.index("if (paused)") and dl.index("getUserFromRequest(req)") < dl.index("if (paused)"))

FORBIDDEN_MKT = re.compile(r"sale ends|\bsold\b|% off|limited time|hurry|only \d+ left|someone in .* purchased", re.I)
with sync_playwright() as p:
    b = p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
    for label, vp, mobile in [("desktop", {"width": 1440, "height": 900}, False), ("mobile", {"width": 390, "height": 844}, True)]:
        ctx = b.new_context(viewport=vp, device_scale_factor=1 if not mobile else 2, is_mobile=mobile, has_touch=mobile)
        ctx.add_init_script(f"window.__FAKE = {json.dumps({'user': None, 'ps5Table': False})};")
        ctx.route(re.compile(r"https://(?!127\.0\.0\.1).*"), lambda r: r.abort())
        ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE_SB, headers={"content-type": "application/javascript"}))
        ctx.route(re.compile(r"https://fonts\.(googleapis|gstatic)\.com/.*"), font_route)
        pg = ctx.new_page(); errs = []
        pg.on("pageerror", lambda e: errs.append(str(e)))
        pg.goto(BASE + "#/shop"); pg.wait_for_selector("#vsList .vs-card"); pg.wait_for_timeout(1200)
        shop = pg.inner_text('[data-view="shop"]')
        check(f"[{label}] store shows the preview notice and a link to the current store", "Store preview" in shop and pg.locator('.vs-preview a[href="#/store"]').count() == 1)
        check(f"[{label}] store lists 10 products plus Void Pro", pg.locator("#vsList .vs-card").count() == 11, pg.locator("#vsList .vs-card").count())
        for slug, price in VERIFIED.items():
            t = pg.inner_text(f'#vsList a[href="#/shop/{slug}"]')
            check(f"[{label}] card {slug} shows ${price:.2f}", f"${price:.2f}" in t, t[-80:])
        for slug in PENDING:
            t = pg.inner_text(f'#vsList a[href="#/shop/{slug}"]')
            check(f"[{label}] card {slug} shows Price pending and no number", "Price pending" in t and "$" not in t, t[-80:])
        for f, n in [("pack", 3), ("coming", 5), ("bundle-app", 2), ("all", 11)]:
            pg.click(f'[data-filter="{f}"]'); pg.wait_for_timeout(150)
            check(f"[{label}] filter {f} shows {n}", pg.locator("#vsList .vs-card").count() == n, pg.locator("#vsList .vs-card").count())
        check(f"[{label}] no fake urgency, sold counts or crossed-out prices", not FORBIDDEN_MKT.search(shop) and pg.locator('[data-view="shop"] s, [data-view="shop"] del').count() == 0)
        check(f"[{label}] no checkout or payment links in the new store", pg.locator('[data-view="shop"] a[href*="stripe"], [data-view="shop"] [data-act="buy"]').count() == 0)
        if mobile: check("[mobile] store: no sideways scrolling", pg.evaluate("document.documentElement.scrollWidth <= innerWidth + 1"))
        else: pg.screenshot(path=str(OUT / "shop-desktop.png"), full_page=True)
        if mobile: pg.screenshot(path=str(OUT / "shop-mobile.png"), full_page=True)

        for prod in PRODUCTS:
            slug = prod["slug"]
            pg.goto(BASE + f"#/shop/{slug}"); pg.wait_for_selector("#vsDetail .vs-hero h1"); pg.wait_for_timeout(250)
            d = pg.inner_text("#vsDetail")
            secs = all(pg.locator(f"#{i}").count() == 1 and len(pg.inner_text(f"#{i}")) > 60 for i in ["vs-does", "vs-compat", "vs-install", "vs-backup", "vs-undo", "vs-never"])
            check(f"[{label}] {slug}: page has what-it-does, compatibility, installation, backups, undo and never-touched", secs)
            check(f"[{label}] {slug}: buy button disabled (no checkout yet)", pg.locator("#vsDetail .vs-buy button[disabled]").count() == 1 and pg.locator('#vsDetail a[href*="stripe"]').count() == 0)
            if slug in PENDING: check(f"[{label}] {slug}: price pending, no number shown", "Price pending" in pg.inner_text("#vsDetail .vs-buy") and "$" not in pg.inner_text("#vsDetail .vs-buy"))
            else: check(f"[{label}] {slug}: shows ${VERIFIED[slug]:.2f}", f"${VERIFIED[slug]:.2f}" in pg.inner_text("#vsDetail .vs-buy"))
            if prod["status"] == "in-testing":
                rows = pg.locator("#vsDetail .vs-table tbody tr").count()
                check(f"[{label}] {slug}: table lists all {len(prod['changes'])} changes", rows == len(prod["changes"]), rows)
                if any(c["id"] == "refresh-rate" for c in prod["changes"]):
                    check(f"[{label}] {slug}: refresh rate row says it is never changed", "never changes your display" in pg.inner_text("#vsDetail .vs-table tr.check"))
            else:
                check(f"[{label}] {slug}: clearly marked not built yet", "Not built yet" in d and "In development" in d)
            check(f"[{label}] {slug}: no fake urgency or FPS promises", not FORBIDDEN_MKT.search(d) and not re.search(r"\+\d+\s*fps|guarantee", d, re.I))
            if mobile and slug in ("ultimate-bundle", "fps-boost"):
                check(f"[mobile] {slug}: no sideways scrolling (table scrolls inside its box)", pg.evaluate("document.documentElement.scrollWidth <= innerWidth + 1"))
            if slug in ("ultimate-bundle", "fps-boost", "process-reducer"):
                pg.screenshot(path=str(OUT / f"product-{slug}-{label}.png"), full_page=True)
        pg.goto(BASE + "#/shop/does-not-exist"); pg.wait_for_timeout(300)
        check(f"[{label}] unknown product falls back to the store list", pg.locator("#vsListWrap:not(.hidden) #vsList .vs-card").count() > 0)
        pg.goto(BASE + "#/store"); pg.wait_for_timeout(700)
        check(f"[{label}] OLD store still works at #/store", pg.locator('.view[data-view="store"].active').count() == 1 and pg.locator("#storeList > *").count() > 0, pg.locator("#storeList > *").count())
        check(f"[{label}] no script errors", not errs, errs[:3])
        ctx.close()
    b.close()
srv.shutdown()
print(f"\n{len(fails)} failed"); sys.exit(1 if fails else 0)
