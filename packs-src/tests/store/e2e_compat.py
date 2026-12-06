#!/usr/bin/env python3
"""Browser-compatibility checks in Chrome with the Firefox and Safari API surface simulated
(their user agents, and the Chrome-only APIs they don't have removed). This is NOT a real Firefox
or Safari run - those browsers couldn't be installed here - it catches code that depends on
Chrome-only features. Uses the PS5 harness on :8765."""
import asyncio, json, pathlib, re, sys
from playwright.async_api import async_playwright

BASE = "http://localhost:8765/"
ROOT = pathlib.Path(__file__).resolve().parents[3]
FAKE_SB = (ROOT / "packs-src/tests/ps5/fake-supabase.js").read_text()
FAKE_PAD = (ROOT / "packs-src/tests/ps5/fake-gamepad.js").read_text()
STRIP = """
  try { Object.defineProperty(Navigator.prototype, 'userAgentData', { get: () => undefined, configurable: true }); } catch (e) {}
  try { delete Navigator.prototype.getBattery; Object.defineProperty(Navigator.prototype, 'getBattery', { value: undefined, configurable: true }); } catch (e) {}
  try { Object.defineProperty(Navigator.prototype, 'connection', { get: () => undefined, configurable: true }); } catch (e) {}
  try { Object.defineProperty(Navigator.prototype, 'deviceMemory', { get: () => undefined, configurable: true }); } catch (e) {}
"""
PROFILES = {
  "Firefox (Windows)": {"ua": "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0", "vp": {"width": 1280, "height": 900}, "extra": ""},
  "Safari (Mac)": {"ua": "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_5) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15", "vp": {"width": 1280, "height": 900},
                   "extra": "try { Object.defineProperty(Navigator.prototype, 'clipboard', { get: () => ({ writeText: () => Promise.reject(new Error('NotAllowedError')) }), configurable: true }); } catch (e) {}"},
  "Safari (iPhone)": {"ua": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1", "vp": {"width": 390, "height": 844}, "extra": ""},
  "Chrome (Android)": {"ua": "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36", "vp": {"width": 412, "height": 915}, "extra": ""},
  "Edge (Windows)": {"ua": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0", "vp": {"width": 1280, "height": 900}, "extra": "", "keepChrome": True},
}
RESULTS = []
def check(n, ok, d=""): RESULTS.append({"name": n, "ok": bool(ok), "detail": str(d)[:300]}); print(("PASS " if ok else "FAIL ") + n + ("" if ok else f"  -> {d}"))

async def cf(route):
    await asyncio.sleep(0.02); await route.fulfill(status=200, body="", headers={"Access-Control-Allow-Origin": "*"})

async def main():
    async with async_playwright() as pw:
        b = await pw.chromium.launch(executable_path="/usr/bin/google-chrome")
        for name, pr in PROFILES.items():
            mobile = pr["vp"]["width"] < 600
            ctx = await b.new_context(user_agent=pr["ua"], viewport=pr["vp"], is_mobile=mobile, has_touch=mobile)
            await ctx.add_init_script(f"window.__FAKE = {json.dumps({'user': 'pro', 'ps5Table': False})};")
            if not pr.get("keepChrome"): await ctx.add_init_script(STRIP + pr["extra"])
            await ctx.add_init_script(FAKE_PAD + ";window.__pad.set({haptics:false});")
            await ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE_SB, headers={"content-type": "application/javascript"}))
            await ctx.route(re.compile(r"https://fonts.*"), lambda r: r.abort())
            await ctx.route("https://speed.cloudflare.com/**", cf)
            p = await ctx.new_page(); errs = []
            p.on("pageerror", lambda e: errs.append(str(e)))
            p.on("console", lambda m: m.type == "error" and not re.search(r"Failed to load resource|net::ERR", m.text) and errs.append(m.text))
            await p.goto(BASE + "#/"); await p.wait_for_function("window.LT && LT.state.authReady", timeout=10000)
            await p.wait_for_function("LT.store && LT.store.loaded", timeout=8000)
            overflow = []
            for route in ["#/", "#/tools", "#/store", "#/store/ultimate-bundle", "#/download", "#/optimize", "#/pro", "#/dashboard", "#/ps5", "#/account"]:
                await p.evaluate(f"LT.go('{route}')"); await p.wait_for_timeout(250)
                if not await p.evaluate("document.documentElement.scrollWidth <= innerWidth + 1"): overflow.append(route)
            check(f"{name}: main pages open without sideways scrolling", not overflow, overflow)
            await p.evaluate("LT.go('#/optimize/fps')"); await p.wait_for_selector("#ocFpsScan"); await p.click("#ocFpsScan"); await p.wait_for_selector("#ocFpsResult .oc-table", timeout=8000)
            os_row = await p.locator("#ocFpsResult tr:has(th:text('Windows version')) td").inner_text()
            exp = "Windows 10 or 11" if "Windows" in pr["ua"] else "iOS" if "iPhone" in pr["ua"] else "Android" if "Android" in pr["ua"] else "macOS"
            check(f"{name}: FPS scan works and reads the system as {exp}", os_row.startswith(exp) or (exp.startswith("Windows") and re.match(r"Windows 1[01]", os_row)), os_row)
            if not pr.get("keepChrome"):
                bat = await p.locator("#ocFpsResult tr:has(th:text('Battery')) td").inner_text()
                check(f"{name}: missing Battery API shown as not reported (no crash)", "Not reported" in bat, bat)
            await p.evaluate("LT.go('#/optimize/network')"); await p.wait_for_selector("#ocNetRun"); await p.click("#ocNetRun")
            await p.wait_for_selector("#ocNetResult .oc-table", timeout=20000)
            check(f"{name}: network test runs", await p.evaluate("LT.optimize.state.net.sent") == 30)
            await p.evaluate("LT.go('#/aim')"); await p.wait_for_function("LT.aim.fullApi", timeout=8000); await p.wait_for_timeout(200)
            await p.evaluate("__pad.connect()"); await p.wait_for_timeout(300)
            dev = await p.locator("#aimDev").inner_text()
            check(f"{name}: controller detected; no vibration support shown honestly", "PlayStation controller" in dev and "Not available in this browser" in dev, dev[:200])
            await p.click('[data-aimtab="use"]'); await p.click("#aimCopy"); await p.wait_for_timeout(300)
            await p.evaluate("LT.go('#/controller-optimizer')"); await p.wait_for_function("LT.ctrlopt.fullApi", timeout=8000); await p.wait_for_timeout(200)
            await p.click("#coVib"); await p.wait_for_timeout(300)
            check(f"{name}: vibration test explains it isn't supported here", "can't make this controller vibrate" in await p.locator("#coVibMsg").inner_text())
            await p.evaluate("LT.go('#/macros')"); await p.wait_for_selector("#mcRoot .notice")
            await p.evaluate("LT.go('#/download')"); await p.wait_for_selector("#dlRoot .vd-pkgs")
            t = await p.locator("#dlRoot").inner_text()
            if "Windows" not in pr["ua"]: check(f"{name}: download page shows the Windows-only notice", "only run on Windows PCs" in t, t[:200])
            check(f"{name}: no JavaScript errors anywhere", not errs, errs)
            await ctx.close()
        await b.close()
    passed = sum(r["ok"] for r in RESULTS); print(f"\n{passed}/{len(RESULTS)} passed"); sys.exit(0 if passed == len(RESULTS) else 1)
asyncio.run(main())
