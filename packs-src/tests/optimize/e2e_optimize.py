#!/usr/bin/env python3
"""End-to-end tests for the Gaming Optimization Center (#/optimize) in headless Chrome.

Uses the same local harness as the PS5 tests (real public/ site, fake Supabase,
simulated Cloudflare speed-test server):
  node --import ./packs-src/tests/ps5/register.mjs packs-src/tests/ps5/harness.mjs 8765 &
  python3 packs-src/tests/optimize/e2e_optimize.py
"""
import asyncio, json, pathlib, re, sys
from playwright.async_api import async_playwright

BASE = "http://localhost:8765/"
ROOT = pathlib.Path(__file__).resolve().parents[3]
HERE = pathlib.Path(__file__).parent
OUT = HERE / "results"; OUT.mkdir(exist_ok=True)
FAKE_SB = (ROOT / "packs-src/tests/ps5/fake-supabase.js").read_text()
WIN_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
NET = {"lat": 20, "jitter": 0, "block_cf": False, "drop_every": 0, "i": 0, "hits": 0}
RESULTS = []


def check(name, ok, detail=""):
    RESULTS.append({"name": name, "ok": bool(ok), "detail": str(detail)[:300]})
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f"  -> {detail}"))


async def cf_route(route):
    if NET["block_cf"]:
        return await route.abort()
    NET["i"] += 1; NET["hits"] += 1
    if NET["drop_every"] and NET["i"] % NET["drop_every"] == 0:
        await asyncio.sleep(2.3)            # longer than the page's 2 s timeout -> counted as lost
        return await route.fulfill(status=200, body="", headers={"Access-Control-Allow-Origin": "*"})
    await asyncio.sleep((NET["lat"] + (NET["jitter"] if NET["i"] % 2 else 0)) / 1000)
    return await route.fulfill(status=200, body="", headers={"Access-Control-Allow-Origin": "*"})


async def open_page(browser, path, viewport=None, ua=WIN_UA, storage=None):
    ctx = await browser.new_context(viewport=viewport or {"width": 1280, "height": 900}, user_agent=ua, storage_state=storage,
                                    is_mobile=bool(viewport and viewport["width"] < 600), has_touch=bool(viewport and viewport["width"] < 600))
    await ctx.add_init_script(f"window.__FAKE = {json.dumps({'user': None, 'ps5Table': False})};")
    await ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE_SB, headers={"content-type": "application/javascript"}))
    await ctx.route(re.compile(r"https://fonts\.(googleapis|gstatic)\.com/.*"), lambda r: r.abort())
    await ctx.route("https://speed.cloudflare.com/**", cf_route)
    page = await ctx.new_page()
    errors = []
    page.on("pageerror", lambda e: errors.append("pageerror: " + str(e)))
    page.on("console", lambda m: m.type == "error" and not re.search(r"Failed to load resource|net::ERR|ERR_FAILED|Couldn't load purchases", m.text) and errors.append("console: " + m.text))
    await page.goto(BASE + path)
    await page.wait_for_function("window.LT && LT.state.authReady === true", timeout=10000)
    await page.wait_for_timeout(200)
    return ctx, page, errors


def engine_presets():
    src = (ROOT / "packs-src/app/LioEngine.ps1").read_text()
    body = src[src.index("function Get-LioPresets"):]
    body = body[:body.index("\n}\n")]
    arr = lambda name: re.findall(r"'([a-z0-9-]+)'", re.search(rf"\${name} = [^\n]*", body).group(0))
    bal = arr("bal"); perf = bal + arr("perf")[0:0] + [x for x in arr("perf") if x not in ("bal",)]
    comp = perf + arr("comp")
    return {"balanced": bal, "performance": perf, "competitive": comp}


def engine_catalog_ids():
    src = (ROOT / "packs-src/app/LioEngine.ps1").read_text()
    cat = src[src.index("function Get-LioCatalog"):src.index("function Get-LioTweaks")]
    return re.findall(r"@\{ Id = '([a-z0-9-]+)'", cat)


async def no_overflow(page):
    return await page.evaluate("document.documentElement.scrollWidth <= window.innerWidth + 1")


async def main():
    async with async_playwright() as pw:
        b = await pw.chromium.launch(executable_path="/usr/bin/google-chrome", headless=True)

        # ---------------- Gaming Tools page + hub ----------------
        ctx, p, errs = await open_page(b, "#/tools")
        cards = await p.locator('[data-view="tools"] .oc-card').evaluate_all("els => els.map(e => [e.querySelector('h3').textContent, e.getAttribute('href')])")
        check("Gaming Tools: three Optimization Center cards first", cards == [["FPS Boost", "#/optimize/fps"], ["Network Boost", "#/optimize/network"], ["PC Health Check", "#/optimize/health"]], cards)
        await p.click('[data-view="tools"] .oc-card[href="#/optimize/network"]')
        await p.wait_for_selector("#ocNetRun")
        check("card opens its own page", "network" in p.url)
        check("nav keeps Gaming Tools highlighted", await p.locator('#mainNav a[data-route="tools"]').get_attribute("class") == "active")
        await p.goto(BASE + "#/optimize"); await p.wait_for_selector('#ocRoot .oc-card[data-card="fps"]')
        hub = await p.locator("#ocRoot .oc-card").evaluate_all("els => els.map(e => e.querySelector('.oc-go').textContent)")
        check("hub: three large cards with their buttons", hub == ["Improve My FPS →", "Fix My Network →", "Scan My PC →"], hub)
        honest = await p.locator(".oc-honest").inner_text()
        check("hub explains what a website can't do", "Browsers block websites" in honest and "never turns off your antivirus, firewall" in honest, honest[:120])
        await p.screenshot(path=str(OUT / "1-hub.png"), full_page=True)
        home_card = await p.evaluate("!!document.querySelector('[data-view=home] a.card[href=\"#/optimize\"]')")
        check("home page links to the Optimization Center", home_card)
        check("hub: no JavaScript errors", not errs, errs)
        await ctx.close()

        # ---------------- FPS Boost ----------------
        ctx, p, errs = await open_page(b, "#/optimize/fps")
        check("FPS: big Improve My FPS button", (await p.locator("#ocFpsScan").inner_text()).strip() == "⚡ Improve My FPS")
        await p.click("#ocFpsScan")
        await p.wait_for_selector("#ocFpsResult .oc-table", timeout=8000)
        rows = dict(await p.locator("#ocFpsResult .oc-table tr").evaluate_all("rs => rs.map(r => [r.querySelector('th').textContent, r.querySelector('td').textContent])"))
        uap = await p.evaluate("navigator.userAgentData && navigator.userAgentData.getHighEntropyValues(['platformVersion']).then(v => v.platformVersion)")
        expect = "Windows 11" if uap and int(uap.split(".")[0]) >= 13 else "Windows 10" if uap and int(uap.split(".")[0]) >= 1 else "Windows 10 or 11"
        check(f"FPS scan: Windows version read from the browser (platformVersion {uap})", rows.get("Windows version", "").startswith(expect), rows.get("Windows version"))
        osr = await p.evaluate("""(async () => { const P = Object.getPrototypeOf(navigator.userAgentData), real = P.getHighEntropyValues; const out = [];
            for (const v of ['15.0.0', '10.0.0', '']) { Object.defineProperty(P, 'getHighEntropyValues', { value: async () => ({ platformVersion: v }), configurable: true, writable: true }); out.push((await LT.optimize.os()).label); }
            Object.defineProperty(P, 'getHighEntropyValues', { value: real, configurable: true, writable: true }); return out; })()""")
        check("Windows 11 / 10 / unknown version told apart (never guesses)", osr == ["Windows 11", "Windows 10", "Windows 10 or 11"], osr)
        real_threads = await p.evaluate("navigator.hardwareConcurrency")
        check("FPS scan: processor threads are the browser's real value", rows.get("Processor threads") == str(real_threads), rows.get("Processor threads"))
        for k in ("CPU usage", "GPU usage", "RAM usage", "Storage space", "Background apps"):
            check(f"FPS scan: {k} clearly unavailable (not invented)", rows.get(k) == "Not available in a browser", rows.get(k))
        gpu = await p.evaluate("LT.optimize.gpu()")
        bott = await p.locator("#ocFpsResult .oc-problem b").all_inner_texts()
        if gpu and re.search(r"swiftshader|llvmpipe|software", gpu, re.I):
            check("FPS scan: software graphics (this test machine) flagged as a bottleneck", "Graphics are running in software mode" in bott, bott)
        else:
            check("FPS scan: bottleneck list rendered", len(bott) >= 1, bott)
        # bottleneck rules with controlled readings
        res = await p.evaluate("""[LT.optimize.bottlenecks({gpu:'NVIDIA GeForce RTX 3060', threads:12, memory:8, battery:{level:80,charging:true}, hz:144}).length,
                                   LT.optimize.bottlenecks({gpu:'Intel(R) UHD Graphics 620', threads:4, memory:4, battery:{level:40,charging:false}, hz:60}).map(x=>x.t)]""")
        check("bottleneck rules: a strong gaming PC gets no invented problems", res[0] == 0, res[0])
        check("bottleneck rules: built-in GPU, 4 threads, low memory, battery and 60Hz all found", len(res[1]) == 5 and "Running on battery (40%)" in res[1], res[1])
        # presets
        counts = {}
        for k in ("balanced", "performance", "competitive"):
            await p.click(f'[data-preset="{k}"]')
            counts[k] = await p.locator("#ocFixList .oc-fix").count()
            check(f"preset {k} selected (aria-checked)", await p.get_attribute(f'[data-preset="{k}"]', "aria-checked") == "true")
        # refresh rate is check-only (never applied), so it is in no preset: 10 / 14 / 21 changes
        check("presets grow: Balanced < Performance < Competitive", counts["balanced"] == 10 and counts["performance"] == 14 and counts["competitive"] == 21, counts)
        check("refresh rate is in no preset (check only, never changed)", await p.evaluate("['balanced','performance','competitive'].every(k => !LT.optimize.presetIds(k).includes('refresh-rate'))") and await p.locator('#ocFixList .oc-fix[data-fix="refresh-rate"]').count() == 0)
        rr = await p.evaluate("(() => { const f = (LT.optimize.FIXES || []).find(x => x.id === 'refresh-rate') || null; return f && { app: f.app, checkOnly: f.checkOnly, what: f.what, title: f.title }; })()")
        check("refresh-rate item says it is check only and is not an app change", rr is None or (rr["app"] is False and rr["checkOnly"] is True and "Nothing is changed" in rr["what"] and "Sets the screen" not in rr["what"]), rr)
        ep = engine_presets()
        wp = await p.evaluate("({balanced: LT.optimize.presetIds('balanced'), performance: LT.optimize.presetIds('performance'), competitive: LT.optimize.presetIds('competitive')})")
        check("website presets are exactly the Windows app's presets", all(sorted(ep[k]) == sorted(wp[k]) for k in ep), {"engine": ep, "web": wp})
        fix_ids = await p.evaluate("LT.optimize.FIXES.map(f => f.id)")
        missing = [i for i in engine_catalog_ids() if i not in fix_ids]
        check("every Windows app change is explained on the website", not missing and len(engine_catalog_ids()) == 20, missing)
        # explanation before doing it + done tick + undo text
        card = p.locator('#ocFixList .oc-fix[data-fix="power-plan"]')
        await card.locator("summary").click()
        txt = await card.inner_text()
        check("fix explains what, why, how and how to undo", all(s in txt for s in ("What it changes", "Why", "How to do it", "How to undo it", "Power mode > Balanced")), txt[:200])
        await card.locator('input[data-done="power-plan"]').check()
        check("ticking 'I've done this' marks it done", "DONE" in (await card.locator("summary").inner_text()).upper() and await p.evaluate("!!LT.optimize.getDone()['power-plan']"))
        st = await ctx.storage_state()
        await p.screenshot(path=str(OUT / "2-fps.png"), full_page=True)
        body = await p.locator("#ocRoot").inner_text() + await p.locator("#ocLead").inner_text()
        bad = re.findall(r"(\+\s?\d+\s?%|\d+\s?%\s?(more|higher|faster)|\d+\s?(more )?fps (boost|gain|increase)|guarantee[ds]?|double your fps)", body, re.I)
        check("FPS page promises no specific FPS gain", not bad and "no specific FPS gain is promised" in body, bad)
        check("FPS: no JavaScript errors", not errs, errs)
        await ctx.close()
        ctx, p, errs = await open_page(b, "#/optimize/fps", storage=st)
        await p.click('[data-preset="performance"]')
        check("done tick is remembered after reload", await p.locator('#ocFixList .oc-fix[data-fix="power-plan"].done').count() == 1)
        await p.locator('#ocFixList .oc-fix[data-fix="power-plan"] summary').click()
        await p.locator('input[data-done="power-plan"]').uncheck()
        check("unticking removes it", await p.evaluate("!LT.optimize.getDone()['power-plan']"))
        await ctx.close()

        # ---------------- Network Boost ----------------
        NET.update(lat=20, jitter=0, block_cf=False, drop_every=0, i=0, hits=0)
        ctx, p, errs = await open_page(b, "#/optimize/network")
        check("Network: big Fix My Network button", (await p.locator("#ocNetRun").inner_text()).strip() == "📶 Fix My Network")
        tabs = await p.locator(".oc-tabs [data-topic]").all_inner_texts()
        check("Network: Connection Test, High Ping, Packet Loss, Wi-Fi, Ethernet", tabs == ["Connection Test", "High Ping Help", "Packet Loss Help", "Wi-Fi Optimization", "Ethernet Optimization"], tabs)
        await p.click("#ocNetRun")
        await p.wait_for_selector("#ocNetResult .oc-table", timeout=20000)
        r = await p.evaluate("LT.optimize.state.net")
        check("network test measured 30 requests", r["sent"] == 30 and r["lost"] == 0 and 15 <= r["median"] <= 120, r)
        found = await p.locator("#ocNetResult .oc-problem b").all_inner_texts()
        check("good connection: no invented problems", found == ["No connection problems found in this test."], found)
        conn_row = await p.locator("#ocNetResult tr:has(th:text('Connection')) td").inner_text()
        check("Wi-Fi/Ethernet: honest when the browser doesn't report it", "Not reported by this browser" in conn_row, conn_row)
        await p.screenshot(path=str(OUT / "3-network-good.png"), full_page=True)
        NET.update(lat=110, jitter=40, drop_every=6, i=0)
        await p.select_option("#ocConn", "Wi-Fi")
        await p.click("#ocNetRun")
        await p.wait_for_function("LT.optimize.state.net && LT.optimize.state.net.median > 100", timeout=60000)
        await p.wait_for_selector("#ocNetResult .oc-problem.bad")
        found = " | ".join(await p.locator("#ocNetResult .oc-problem b").all_inner_texts())
        r = await p.evaluate("LT.optimize.state.net")
        check("bad connection: high delay, jitter, lost requests and Wi-Fi all reported", all(s in found for s in ("High delay", "Unstable connection", "requests lost", "You're on Wi-Fi")) and r["lost"] >= 3, found)
        await p.screenshot(path=str(OUT / "4-network-bad.png"), full_page=True)
        await p.click('[data-topic="loss"]')
        help_txt = await p.locator("#ocNetHelp").inner_text()
        check("Packet Loss Help opens with explained steps", "PACKET LOSS HELP" in help_txt.upper() and "Restart router and modem" in help_txt, help_txt[:100])
        check("help topic is in the address (shareable)", p.url.endswith("#/optimize/network/loss"), p.url)
        await p.locator("#ocNetHelp .oc-fix summary").first.click()
        t1 = await p.locator("#ocNetHelp .oc-fix").first.inner_text()
        nf = await p.locator("#ocNetFixes .oc-fix").evaluate_all("es => es.map(e => e.dataset.fix)")
        check("network page lists every Windows network change, each explained", nf == ["nic-power", "delivery-optimization", "network-throttling", "flush-dns", "dns-cloudflare"], nf)
        check("each network fix explains why, how and undo", all(s in t1 for s in ("Why", "How to do it", "How to undo it")), t1[:150])
        all_txt = ""
        for k in ("ping", "loss", "wifi", "eth"):
            await p.click(f'[data-topic="{k}"]'); all_txt += await p.locator("#ocNetHelp").inner_text()
        all_txt += await p.locator("#ocRoot").inner_text() + await p.locator("#ocLead").inner_text()
        sec = [s for s in re.split(r"(?<=[.!?])\s+", all_txt) if re.search(r"firewall|antivirus|defender|security protection", s, re.I)]
        check("security is only ever mentioned as never turned off", sec and all(re.search(r"\bnever\b", s, re.I) for s in sec), sec)
        check("network: no JavaScript errors", not errs, errs)
        await ctx.close()
        NET.update(lat=20, jitter=0, drop_every=0, block_cf=True)
        ctx, p, errs = await open_page(b, "#/optimize/network/wifi")
        check("deep link opens Wi-Fi Optimization", "Use 5 GHz" in await p.locator("#ocNetHelp").inner_text())
        await p.click("#ocNetRun")
        await p.wait_for_selector("#ocNetResult .oc-table", timeout=30000)
        tgt = await p.locator("#ocNetResult tr:has(th:text('Test server')) td").inner_text()
        check("Cloudflare blocked: falls back to the Lio Tweaks server", tgt == "Lio Tweaks server", tgt)
        await ctx.close()
        NET["block_cf"] = False

        # ---------------- PC Health Check ----------------
        ctx, p, errs = await open_page(b, "#/optimize/health")
        check("Health: big Scan My PC button", (await p.locator("#ocHealthScan").inner_text()).strip() == "🩺 Scan My PC")
        await p.click("#ocHealthScan")
        await p.wait_for_selector("#ocHealthResult .oc-table", timeout=8000)
        hr = await p.locator("#ocHealthResult tr").evaluate_all("rs => rs.map(r => [r.querySelector('th').textContent, r.querySelector('td').textContent, r.querySelector('td').className])")
        names = [x[0] for x in hr]
        check("Health shows every requested reading", all(n in names for n in ("CPU usage", "GPU usage", "RAM usage", "Storage usage", "Temperature", "Startup apps", "Background processes")), names)
        na = [x for x in hr if x[0] in ("CPU usage", "GPU usage", "RAM usage", "Storage usage", "Temperature", "Startup apps", "Background processes")]
        check("browser-blocked readings are marked Not available (never made up)", all(x[2] == "na" and "Not available" in x[1] and not re.search(r"\d", x[1]) for x in na), na)
        thr = [x for x in hr if x[0] == "Processor threads"][0]
        check("readings the browser does share are shown", str(await p.evaluate("navigator.hardwareConcurrency")) in thr[1], thr)
        steps = await p.locator(".oc-section details .oc-fix-title").all_inner_texts()
        check("Health explains how to check the rest in Windows", steps == ["CPU, GPU and RAM usage", "Temperatures", "Storage", "Startup apps", "Background processes"], steps)
        await p.screenshot(path=str(OUT / "5-health.png"), full_page=True)
        ids = await p.evaluate("(() => { const s = {}, d = []; document.querySelectorAll('[id]').forEach(e => { if (s[e.id]) d.push(e.id); s[e.id] = 1; }); return d; })()")
        check("no duplicate element IDs on the site", not ids, ids)
        check("health: no JavaScript errors", not errs, errs)
        await ctx.close()

        # ---------------- phones ----------------
        for w in (390, 360):
            ctx, p, errs = await open_page(b, "#/optimize", viewport={"width": w, "height": 820})
            ok = await no_overflow(p)
            for path, btn in (("#/optimize/fps", "#ocFpsScan"), ("#/optimize/network", "#ocNetRun"), ("#/optimize/health", "#ocHealthScan")):
                await p.goto(BASE + path); await p.wait_for_selector(btn)
                await p.click(btn); await p.wait_for_timeout(3500 if "fps" in path or "health" in path else 6000)
                ok = ok and await no_overflow(p)
                bw = await p.locator(btn).evaluate("e => e.getBoundingClientRect().width")
                check(f"{w}px {path}: big button is full width", bw >= w - 90, bw)
            check(f"{w}px: no sideways scrolling on any Optimization Center page", ok)
            if w == 390: await p.screenshot(path=str(OUT / "6-mobile-health.png"), full_page=True)
            check(f"{w}px: no JavaScript errors", not errs, errs)
            await ctx.close()
        await b.close()

    (OUT / "e2e-results.json").write_text(json.dumps(RESULTS, indent=1))
    passed = sum(r["ok"] for r in RESULTS)
    print(f"\n{passed}/{len(RESULTS)} passed")
    sys.exit(0 if passed == len(RESULTS) else 1)

asyncio.run(main())
