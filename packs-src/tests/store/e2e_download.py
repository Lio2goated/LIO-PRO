#!/usr/bin/env python3
"""Download Lio Tweaks page (#/download) in headless Chrome. Uses the PS5 harness on :8765."""
import asyncio, json, pathlib, re, sys
from playwright.async_api import async_playwright

BASE = "http://localhost:8765/"
ROOT = pathlib.Path(__file__).resolve().parents[3]
OUT = pathlib.Path(__file__).parent / "results"; OUT.mkdir(exist_ok=True)
FAKE_SB = (ROOT / "packs-src/tests/ps5/fake-supabase.js").read_text()
import hashlib
REL = json.loads((ROOT / "public/download/release.json").read_text())
PAUSED = bool(REL.get("paused"))
if REL["installers"]:
    EXE = (ROOT / "packs-src/dist" / REL["installers"]["ultimate"]["filename"]).read_bytes()
    FIXTURE = REL["installers"]
else:
    # Downloads are paused on this branch (no real installer exists). The "released" checks below test the
    # download PAGE with a stand-in file: it is not a real installer and is never served by the site.
    EXE = b"MZ" + b"void-test-stand-in-installer-not-a-real-program" * 400
    FIXTURE = {"ultimate": {"filename": "Void-Test-Stand-In-Setup.exe", "bytes": len(EXE), "sha256": hashlib.sha256(EXE).hexdigest()}}
WIN = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
CROS = "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
RESULTS = []
def check(n, ok, d=""): RESULTS.append({"name": n, "ok": bool(ok), "detail": str(d)[:300]}); print(("PASS " if ok else "FAIL ") + n + ("" if ok else f"  -> {d}"))

async def page(b, user=None, ua=WIN, released=False, api=None, viewport=None):
    ctx = await b.new_context(user_agent=ua, accept_downloads=True, viewport=viewport or {"width": 1280, "height": 900})
    await ctx.add_init_script(f"window.__FAKE = {json.dumps({'user': user, 'ps5Table': False})};")
    await ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE_SB, headers={"content-type": "application/javascript"}))
    await ctx.route(re.compile(r"https://fonts.*"), lambda r: r.abort())
    if released:
        rel = {**REL, "ciTested": True, "realPcTested": True, "signed": True, "released": True, "paused": False, "installers": FIXTURE, "testedOn": "Windows 11 23H2 gaming PC (test)"}
        await ctx.route("**/download/release.json", lambda r: r.fulfill(status=200, body=json.dumps(rel), headers={"content-type": "application/json"}))
    if api: await ctx.route("**/api/download?**", api)
    p = await ctx.new_page(); errs = []
    p.on("pageerror", lambda e: errs.append(str(e)))
    await p.goto(BASE + "#/download"); await p.wait_for_function("window.LT && LT.state.authReady", timeout=10000)
    if user: await p.wait_for_function("LT.store && LT.store.loaded", timeout=8000)
    await p.wait_for_selector("#dlRoot .dl-hero"); await p.wait_for_timeout(300)
    return ctx, p, errs

async def main():
    async with async_playwright() as pw:
        b = await pw.chromium.launch(executable_path="/usr/bin/google-chrome")
        ctx, p, errs = await page(b, user="ult")
        t = await p.locator("#dlRoot").inner_text()
        if PAUSED:
            check("paused: no Download button, says downloads are being rebuilt", await p.locator("#dlBtn").count() == 0 and "being rebuilt" in t, t[:200])
            check("paused: tells customers their purchases are safe", "purchases are safe" in t)
            check("paused: no installer size or file shown", "Size" not in t and ".exe" not in t)
        else:
            check("not released: no Download button", await p.locator("#dlBtn").count() == 0 and "being tested" in t)
            done = sum(bool(REL[k]) for k in ("ciTested", "realPcTested", "signed"))
            check(f"not released: shows the 3 release checks, {done} done (matches release.json)", await p.locator(".dl-gate li").count() == 3 and await p.locator(".dl-gate li.ok").count() == done and not REL["released"])
            check("not released: points customers to their Dashboard downloads", await p.locator('.dl-wait a[href="#/dashboard"]').count() == 1)
        check("not released: no Launch button", await p.locator("#dlLaunch").count() == 0)
        check("shows installer version, latest tested release and Windows requirements", f"Installer version {REL['version']}" in t.replace("\n", " ") and "Latest tested release" in t and "64-bit" in t, t[:300])
        check("5 install steps + troubleshooting", await p.locator(".dl-steps li").count() == 5 and await p.locator(".card details").count() >= 6)
        imgs = await p.locator(".dl-shots img").evaluate_all("is => is.map(i => i.complete && i.naturalWidth > 0)")
        check("real app screenshots load", len(imgs) == 3 and all(imgs), imgs)
        await p.screenshot(path=str(OUT / "dl-1-testing.png"), full_page=True)
        check("no JavaScript errors", not errs, errs); await ctx.close()

        ctx, p, errs = await page(b, user="ult", ua=CROS, released=True)
        t = await p.locator("#dlRoot").inner_text()
        check("Chromebook: told to use a Windows PC, no download", await p.locator("#dlBtn").count() == 0 and "Chromebooks can't run Windows apps" in t); await ctx.close()

        ctx, p, errs = await page(b, user=None, released=True)
        check("released + logged out: Log in to download", await p.locator('a.dl-big[href="#/account"]').count() == 1); await ctx.close()
        ctx, p, errs = await page(b, user="free", released=True)
        check("released + owns nothing: Get Lio Tweaks (store)", await p.locator('a.dl-big[href="#/store"]').count() == 1); await ctx.close()

        async def good(r): await r.fulfill(status=200, body=EXE, headers={"content-type": "application/vnd.microsoft.portable-executable", "content-length": str(len(EXE))})
        ctx, p, errs = await page(b, user="ult", released=True, api=good)
        check("released + previous Ultimate owner: Download for Windows (all-in-one app)", await p.locator("#dlBtn").get_attribute("data-key") == "ultimate" and "Lio Ultimate Tweaks" in await p.locator(".dl-hero-action").inner_text())
        async with p.expect_download() as d: await p.click("#dlBtn")
        dl = await d.value
        check("download saves the installer with the right name", dl.suggested_filename == FIXTURE["ultimate"]["filename"], dl.suggested_filename)
        check("file is byte-identical and the fingerprint was checked", pathlib.Path(await dl.path()).read_bytes() == EXE and "checked" in await p.locator("#dlProgText").inner_text())
        check("progress bar reached 100%", await p.locator("#dlBar").evaluate("e => e.style.width") == "100%")
        check("Launch Lio Tweaks button uses liotweaks:// (no parameters reach the app)", await p.locator("#dlLaunch").get_attribute("href") == "liotweaks://launch")
        await p.screenshot(path=str(OUT / "dl-2-released.png"), full_page=True)
        check("no JavaScript errors", not errs, errs); await ctx.close()

        async def bad(r): await r.fulfill(status=200, body=EXE[:-10] + b"0123456789", headers={"content-type": "application/octet-stream"})
        ctx, p, errs = await page(b, user="ult", released=True, api=bad)
        await p.click("#dlBtn"); await p.wait_for_selector("#dlMsg.err")
        check("corrupted download is rejected and not saved", "didn't download correctly" in await p.locator("#dlMsg").inner_text()); await ctx.close()
        async def expired(r): await r.fulfill(status=401, body='{"error":"x"}', headers={"content-type": "application/json"})
        ctx, p, errs = await page(b, user="ult", released=True, api=expired)
        await p.click("#dlBtn"); await p.wait_for_selector("#dlMsg.err")
        check("expired login: clear message", "login expired" in await p.locator("#dlMsg").inner_text()); await ctx.close()
        async def offline(r): await r.abort()
        ctx, p, errs = await page(b, user="ult", released=True, api=offline)
        await p.click("#dlBtn"); await p.wait_for_selector("#dlMsg.err")
        check("network failure: message, no crash", len(await p.locator("#dlMsg").inner_text()) > 5 and not errs, await p.locator("#dlMsg").inner_text()); await ctx.close()

        ctx, p, errs = await page(b, user="ult", released=True, viewport={"width": 360, "height": 800})
        check("360px: no sideways scrolling", await p.evaluate("document.documentElement.scrollWidth <= innerWidth + 1"))
        await p.screenshot(path=str(OUT / "dl-3-mobile.png"), full_page=True); await ctx.close()
        await b.close()
    passed = sum(r["ok"] for r in RESULTS); print(f"\n{passed}/{len(RESULTS)} passed"); sys.exit(0 if passed == len(RESULTS) else 1)
asyncio.run(main())
