#!/usr/bin/env python3
"""Void Gaming Tweaks Downloads page (#/download) in headless Chrome. Uses the PS5 harness on :8765.
Checks the real (paused) state against public/download/void-packages.json, that no code-signing claim is made,
and the download flow with downloads simulated as open (a stand-in file, never a real package)."""
import asyncio, hashlib, json, pathlib, re, sys
from playwright.async_api import async_playwright

BASE = "http://localhost:8765/"
ROOT = pathlib.Path(__file__).resolve().parents[3]
OUT = pathlib.Path(__file__).parent / "results"; OUT.mkdir(exist_ok=True)
FAKE_SB = (ROOT / "packs-src/tests/ps5/fake-supabase.js").read_text()
REL = json.loads((ROOT / "public/download/release.json").read_text())
PKGS = json.loads((ROOT / "public/download/void-packages.json").read_text())
STAND_IN = b"PK" + b"void-test-stand-in-zip-not-a-real-package" * 300
FIX_PKGS = {**PKGS, "packages": [{**p, "bytes": len(STAND_IN), "sha256": hashlib.sha256(STAND_IN).hexdigest()} for p in PKGS["packages"]]}
WIN = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
CROS = "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
RESULTS = []
def check(n, ok, d=""): RESULTS.append({"name": n, "ok": bool(ok), "detail": str(d)[:300]}); print(("PASS " if ok else "FAIL ") + n + ("" if ok else f"  -> {d}"))

async def page(b, user=None, ua=WIN, open_=False, api=None, viewport=None):
    ctx = await b.new_context(user_agent=ua, accept_downloads=True, viewport=viewport or {"width": 1280, "height": 900})
    await ctx.add_init_script(f"window.__FAKE = {json.dumps({'user': user, 'ps5Table': False})};")
    await ctx.route(re.compile(r"https://(?!127).*"), lambda r: r.abort())
    await ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE_SB, headers={"content-type": "application/javascript"}))
    if open_:   # simulate downloads being open: not paused, released, tested (signing is not part of it)
        rel = {**REL, "paused": False, "released": True, "ciTested": True, "realPcTested": True}
        await ctx.route("**/download/release.json", lambda r: r.fulfill(status=200, body=json.dumps(rel), headers={"content-type": "application/json"}))
        await ctx.route("**/download/void-packages.json", lambda r: r.fulfill(status=200, body=json.dumps(FIX_PKGS), headers={"content-type": "application/json"}))
    if api: await ctx.route("**/api/download?**", api)
    p = await ctx.new_page(); errs = []
    p.on("pageerror", lambda e: errs.append(str(e)))
    await p.goto(BASE + "#/download"); await p.wait_for_function("window.LT && LT.state.authReady", timeout=10000)
    if user: await p.wait_for_function("LT.store && LT.store.loaded", timeout=8000)
    await p.wait_for_selector("#dlRoot .vd-pkgs"); await p.wait_for_timeout(300)
    return ctx, p, errs

async def main():
    async with async_playwright() as pw:
        b = await pw.chromium.launch(executable_path="/usr/bin/google-chrome")
        ctx, p, errs = await page(b, user="ult")
        t = await p.locator("#dlRoot").inner_text()
        check("paused: says downloads are being rebuilt and tested, purchases safe", "being rebuilt and tested" in t and "purchases are safe" in t, t[:200])
        check("paused: no Download button anywhere", await p.locator(".vd-dl").count() == 0)
        check("paused: two testing checks shown, none done", await p.locator(".dl-gate li").count() == 2 and await p.locator(".dl-gate li.ok").count() == 0)
        check("no code-signing claim or promise on the page", not re.search(r"(?i)code-signed, so|windows trusts it|digitally signed", t) and "not code-signed" in t)
        names = [await e.inner_text() for e in await p.locator(".vd-pkg h3").all()]
        check("lists the four Void packages, Void Optimizer first", names == ["Void Optimizer", "Void FPS Boost", "Void Zero Delay", "Void Ping Reducer"], names)
        shown = [await e.inner_text() for e in await p.locator(".vd-facts code").all()]
        check("every package shows the SHA-256 from void-packages.json", sorted(shown) == sorted(x["sha256"] for x in PKGS["packages"]), shown)
        check("file names and version shown", all(x["file"] in t for x in PKGS["packages"]) and PKGS["version"] in t)
        check("6 install steps including the fingerprint check and Undo All", await p.locator(".vs-steps li").count() == 6 and "Get-FileHash" in t and "Undo All" in t)
        check("old customers: v1 undo file and backup folder explained", "Undo old Lio Tweaks version (v1).bat" in t and "C:\\ProgramData\\LioTweaks" in t)
        check("no old brand as the product name (only the old-customer note)", not re.search(r"Lio Tweaks Optimizer|LIO TWEAKS|Download Lio", t))
        await p.screenshot(path=str(OUT / "dl-1-paused.png"), full_page=True)
        check("no JavaScript errors", not errs, errs); await ctx.close()

        ctx, p, errs = await page(b, user="ult", ua=CROS, open_=True)
        t = await p.locator("#dlRoot").inner_text()
        check("open + Chromebook: told to use a Windows PC, no download", await p.locator(".vd-dl").count() == 0 and "only run on Windows PCs" in t); await ctx.close()
        ctx, p, errs = await page(b, user=None, open_=True)
        check("open + logged out: Log in to download", await p.locator('.vd-pkg a[href="#/account"]').count() == 4); await ctx.close()
        ctx, p, errs = await page(b, user="free", open_=True)
        check("open + owns nothing: links to the store, no Download", await p.locator(".vd-dl").count() == 0 and await p.locator('.vd-pkg a[href="#/shop"]').count() == 4); await ctx.close()
        ctx, p, errs = await page(b, user="fps", open_=True)
        check("open + FPS buyer: only the FPS Boost package can be downloaded", [await e.get_attribute("data-key") for e in await p.locator(".vd-dl").all()] == ["fps"]); await ctx.close()

        calls = []
        async def good(r): calls.append(r.request.url); await r.fulfill(status=200, body=STAND_IN, headers={"content-type": "application/zip"})
        ctx, p, errs = await page(b, user="ult", open_=True, api=good)
        keys = [await e.get_attribute("data-key") for e in await p.locator(".vd-dl").all()]
        check("open + previous Ultimate owner: all four packages downloadable", keys == ["ultimate", "fps", "input", "network"], keys)
        async with p.expect_download() as d: await p.locator('.vd-dl[data-key="ultimate"]').click()
        dl = await d.value
        check("download saves the zip with the package's file name", dl.suggested_filename == "Void-Optimizer.zip", dl.suggested_filename)
        check("asks the server for the zip (no installer format)", calls and "product=ultimate" in calls[0] and "format=" not in calls[0], calls)
        check("file is byte-identical and the fingerprint was checked", pathlib.Path(await dl.path()).read_bytes() == STAND_IN and "checked its fingerprint" in await p.locator(".vd-pkg .msg").first.inner_text())
        await p.screenshot(path=str(OUT / "dl-2-open.png"), full_page=True)
        check("no JavaScript errors", not errs, errs); await ctx.close()

        async def bad(r): await r.fulfill(status=200, body=STAND_IN[:-10] + b"0123456789", headers={"content-type": "application/zip"})
        ctx, p, errs = await page(b, user="ult", open_=True, api=bad)
        await p.locator('.vd-dl[data-key="fps"]').click(); await p.wait_for_selector(".vd-pkg .msg.err")
        check("corrupted download is rejected and not saved", "didn't download correctly" in await p.locator(".vd-pkg .msg.err").inner_text()); await ctx.close()
        async def paused(r): await r.fulfill(status=503, body='{"error":"This download is being rebuilt and isn\'t available right now. Your purchase is safe and stays on your account."}', headers={"content-type": "application/json"})
        ctx, p, errs = await page(b, user="ult", open_=True, api=paused)
        await p.locator('.vd-dl[data-key="fps"]').click(); await p.wait_for_selector(".vd-pkg .msg.err")
        check("server says paused: its message is shown", "being rebuilt" in await p.locator(".vd-pkg .msg.err").inner_text()); await ctx.close()
        async def expired(r): await r.fulfill(status=401, body='{"error":"x"}', headers={"content-type": "application/json"})
        ctx, p, errs = await page(b, user="ult", open_=True, api=expired)
        await p.locator('.vd-dl[data-key="fps"]').click(); await p.wait_for_selector(".vd-pkg .msg.err")
        check("expired login: clear message", "login expired" in await p.locator(".vd-pkg .msg.err").inner_text()); await ctx.close()
        async def offline(r): await r.abort()
        ctx, p, errs = await page(b, user="ult", open_=True, api=offline)
        await p.locator('.vd-dl[data-key="fps"]').click(); await p.wait_for_selector(".vd-pkg .msg.err")
        check("network failure: message, no crash", len(await p.locator(".vd-pkg .msg.err").inner_text()) > 5 and not errs); await ctx.close()

        ctx, p, errs = await page(b, user="ult", viewport={"width": 360, "height": 800})
        check("360px: no sideways scrolling", await p.evaluate("document.documentElement.scrollWidth <= innerWidth + 1"))
        await p.screenshot(path=str(OUT / "dl-3-mobile.png"), full_page=True); await ctx.close()
        await b.close()
    passed = sum(r["ok"] for r in RESULTS); print(f"\n{passed}/{len(RESULTS)} passed"); sys.exit(0 if passed == len(RESULTS) else 1)
asyncio.run(main())
