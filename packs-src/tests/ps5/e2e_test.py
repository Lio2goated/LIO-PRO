#!/usr/bin/env python3
"""End-to-end tests for Lio PS5 Optimizer + existing-site regression.

Runs the real site (public/) and the real /api/ps5-full function (harness.mjs,
with a fake database) in headless Chrome. Supabase, the DualSense controller
and Cloudflare's speed-test server are simulated, so these tests prove the page
logic and access rules — not real hardware, real Stripe or real Supabase.

  node --import ./packs-src/tests/ps5/register.mjs packs-src/tests/ps5/harness.mjs 8765 &
  python3 packs-src/tests/ps5/e2e_test.py
"""
import asyncio, json, pathlib, re, sys, time
from playwright.async_api import async_playwright

BASE = "http://localhost:8765/"
HERE = pathlib.Path(__file__).parent
OUT = HERE / "results"; OUT.mkdir(exist_ok=True)
FAKE_SB = (HERE / "fake-supabase.js").read_text()
FAKE_PAD = (HERE / "fake-gamepad.js").read_text()
RESULTS = []
NET = {"lat": 20, "jitter": 0, "block_cf": False, "load_extra": 0, "block_down": False, "i": 0}


def check(name, ok, detail=""):
    RESULTS.append({"name": name, "ok": bool(ok), "detail": str(detail)[:300]})
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f"  -> {detail}"))


async def cf_route(route):
    url = route.request.url
    if NET["block_cf"]:
        return await route.abort()
    if "bytes=0" in url:
        NET["i"] += 1
        d = NET["lat"] + (NET["jitter"] if NET["i"] % 2 else 0) + NET["load_extra"]
        await asyncio.sleep(d / 1000)
        return await route.fulfill(status=200, body="", headers={"Access-Control-Allow-Origin": "*"})
    if NET["block_down"]:
        return await route.abort()
    NET["load_extra"] = 90          # loaded connection: every ping gets slower
    await asyncio.sleep(6)
    NET["load_extra"] = 0
    return await route.fulfill(status=200, body=b"\0" * 2_000_000, headers={"Access-Control-Allow-Origin": "*"})


class Page:
    def __init__(self, ctx, page):
        self.ctx, self.p, self.errors, self.nav = ctx, page, [], []


async def open_page(browser, user=None, path="#/ps5", viewport=None, ps5_table=False, keep_storage=None):
    ctx = await browser.new_context(viewport=viewport or {"width": 1280, "height": 900}, has_touch=bool(viewport and viewport["width"] < 600),
                                    is_mobile=bool(viewport and viewport["width"] < 600), storage_state=keep_storage)
    await ctx.grant_permissions(["clipboard-read", "clipboard-write"], origin=BASE.rstrip("/"))
    await ctx.add_init_script(f"window.__FAKE = {json.dumps({'user': user, 'ps5Table': ps5_table})};")
    await ctx.add_init_script(FAKE_PAD)
    await ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE_SB, headers={"content-type": "application/javascript"}))
    await ctx.route(re.compile(r"https://fonts\.(googleapis|gstatic)\.com/.*"), lambda r: r.abort())
    await ctx.route("https://speed.cloudflare.com/**", cf_route)
    page = await ctx.new_page()
    P = Page(ctx, page)
    page.on("pageerror", lambda e: P.errors.append("pageerror: " + str(e)))
    page.on("console", lambda m: m.type == "error" and not re.search(r"Failed to load resource|net::ERR|ERR_FAILED|Couldn't load purchases", m.text) and P.errors.append("console: " + m.text))
    page.on("dialog", lambda d: asyncio.ensure_future(d.accept()))
    await ctx.route("https://buy.stripe.com/**", lambda r: (P.nav.append(r.request.url), asyncio.ensure_future(r.fulfill(status=200, body="stripe checkout (test stub)")))[1])
    await page.goto(BASE + path)
    await page.wait_for_function("window.LT && LT.state.authReady === true", timeout=10000)
    if user:
        await page.wait_for_function("['ready','locked','error','guest'].includes(LT.ps5.fullState)", timeout=10000)
    await page.wait_for_timeout(300)
    return P


async def text(P, sel):
    return (await P.p.locator(sel).first.inner_text()).strip()


async def tab(P, name):
    await P.p.click(f'#ps5Tabs [data-tab="{name}"]')
    await P.p.wait_for_function(f"document.querySelector('#ps5-{name}').classList.contains('active')")
    await P.p.wait_for_timeout(150)


def no_errors(name, P):
    check(name + " — no JavaScript errors", not P.errors, P.errors)


async def hits():
    import urllib.request
    return json.loads(urllib.request.urlopen(BASE + "__hits").read())


# ------------------------------------------------------------------ access
async def t_access(b):
    h0 = len(await hits())
    P = await open_page(b, None)
    check("guest: free preview message", "free preview" in (await text(P, "#ps5AccessMsg")).lower())
    await tab(P, "performance")
    check("guest: Performance Checker is locked", await P.p.locator("#ps5-performance .ps5-lock").count() == 1 and await P.p.locator("#perfForm").count() == 0)
    await P.p.click('#ps5-performance [data-ps5-act="login"]')
    await P.p.wait_for_timeout(300)
    check("guest: lock card 'Log in' opens the account page", P.p.url.endswith("#/account"))
    check("guest: no call to the full-version server", len(await hits()) == h0)
    no_errors("guest access", P); await P.ctx.close()

    for u in ("free", "fps"):
        h0 = len(await hits())
        P = await open_page(b, u)
        await tab(P, "fortnite")
        check(f"{u}: Fortnite Settings locked, offers PlayStation Optimization", await P.p.locator('#ps5-fortnite a[href^="#/store"]').count() >= 1 and await P.p.locator("#ps5FnForm").count() == 0)
        check(f"{u}: no server call until asked", len(await hits()) == h0)
        await P.p.click('#ps5-fortnite [data-ps5-act="recheck"]')
        await P.p.wait_for_function("LT.ps5.fullState === 'locked'")
        hs = await hits()
        check(f"{u}: 'check again' asks the server, which says no (403)", len(hs) == h0 + 1 and hs[-1].endswith("tok-" + u))
        check(f"{u}: still locked after server check", await P.p.locator("#ps5FnForm").count() == 0)
        no_errors(f"{u} access", P); await P.ctx.close()

    P = await open_page(b, "free")
    await P.p.evaluate("LT.store.owns = () => true; LT.ps5.fullState = 'unknown'; LT.ps5.loadFull(true)")
    await P.p.wait_for_function("LT.ps5.fullState !== 'loading' && LT.ps5.fullState !== 'unknown'")
    check("tamper: faking ownership in the browser doesn't unlock (server refuses)", await P.p.evaluate("LT.ps5.fullState") == "locked" and await P.p.evaluate("!LT.ps5.full && typeof LT.ps5.perfEngine === 'undefined'"))
    await P.ctx.close()

    for u in ("ult", "pro"):
        P = await open_page(b, u)
        check(f"{u}: full version unlocked", await P.p.evaluate("LT.ps5.fullState") == "ready" and "unlocked" in (await text(P, "#ps5-overview")).lower())
        check(f"{u}: no lock icons on tabs", await P.p.locator("#ps5Tabs .lock").count() == 0)
        await tab(P, "performance")
        check(f"{u}: Performance Checker form shown", await P.p.locator("#perfForm").count() == 1)
        no_errors(f"{u} access", P)
        if u == "ult":
            await P.p.evaluate("LT.logout()")
            await P.p.wait_for_function("LT.ps5.fullState === 'guest'")
            await P.p.goto(BASE + "#/ps5/performance"); await P.p.wait_for_timeout(400)
            check("logout: full version is removed again", await P.p.locator("#perfForm").count() == 0 and await P.p.locator("#ps5-performance .ps5-lock").count() == 1)
        await P.ctx.close()


# ------------------------------------------------------------------ controller
async def drift_run(P, axes, noise=0.004):
    await P.p.evaluate(f"__pad.set({{axes:{json.dumps(axes)}, noise:{noise}}})")
    await P.p.click("#ctlDrift")
    await P.p.wait_for_function("!LT.ps5.controller.test", timeout=12000)
    await P.p.wait_for_timeout(100)


async def t_controller(b):
    P = await open_page(b, None, "#/ps5/controller")
    await P.p.click("#ctlDrift")
    check("controller: no controller -> clear message", "connect your controller" in (await text(P, "#ctlMsg")).lower())
    await P.p.click("#ctlRumble")
    check("controller: rumble without controller -> message", "connect your controller" in (await text(P, "#ctlMsg")).lower())
    await P.p.evaluate("__pad.connect(); __pad.set({axes:[0.5,-0.5,0,0], buttons:{0:1, 7:0.6}})")
    await P.p.wait_for_timeout(300)
    check("controller: connected status shows the controller", "DualSense" in await text(P, "#ctlStatus"))
    left = await P.p.evaluate("document.querySelector('#ctlStickL .ps5-dot').style.left")
    check("controller: live stick dot follows the stick", left == "70%", left)
    check("controller: pressed button lights up", await P.p.locator('#ctlBtns span[data-b="0"].on').count() == 1)
    check("controller: trigger meter shows R2 60%", (await text(P, "#ctlR2v")) == "60%")
    await P.p.evaluate("__pad.set({buttons:{0:0, 7:0}})")

    await drift_run(P, [0.01, -0.02, 0.015, 0.01])
    out = await text(P, "#ctlResult")
    check("drift: centred sticks -> 'No drift detected' on both", out.count("No drift detected") == 2, out)
    check("drift: result is labelled Measured", "MEASURED" in out.upper())
    await drift_run(P, [0.01, 0.0, 0.15, 0.0])
    out = await text(P, "#ctlResult")
    m = re.search(r"right stick deadzone to about (\d+)%", out)
    check("drift: right stick at 15% -> 'Noticeable drift'", "Noticeable drift" in out, out)
    check("drift: deadzone starting point 17-18%", bool(m) and m.group(1) in ("17", "18"), out)
    await drift_run(P, [0.0, 0.0, 0.3, 0.1])
    check("drift: 30%+ -> 'Severe drift' + repair advice", "Severe drift" in (o := await text(P, "#ctlResult")) and "repair" in o)
    await P.p.evaluate("__pad.set({axes:[0,0,0.9,0], noise:0})"); await P.p.click("#ctlDrift")
    await P.p.wait_for_function("!LT.ps5.controller.test", timeout=12000)
    check("drift: stick touched during test -> asks to retry", "moved a lot" in (await text(P, "#ctlMsg")))
    await P.p.evaluate("__pad.set({axes:[0,0,0,0]})")

    await P.p.click("#ctlTrig"); await P.p.wait_for_timeout(600)
    await P.p.evaluate("__pad.set({buttons:{6:1, 7:1}})"); await P.p.wait_for_timeout(500)
    await P.p.evaluate("__pad.set({buttons:{6:0, 7:0}})")
    await P.p.wait_for_function("!LT.ps5.controller.test", timeout=8000)
    check("triggers: full press -> L2 and R2 reached 100%", (o := await text(P, "#ctlResult")).count("reached 100%") == 2, o)
    await P.p.click("#ctlTrig"); await P.p.evaluate("__pad.set({buttons:{6:0.7, 7:1}})")
    await P.p.wait_for_function("!LT.ps5.controller.test", timeout=8000)
    check("triggers: partial L2 -> 'Check this'", "reached 70%" in (await text(P, "#ctlResult")))
    await P.p.click("#ctlRumble"); await P.p.wait_for_timeout(200)
    check("rumble: plays on a supported browser", await P.p.evaluate("__pad.state.rumbles") == 1)
    await P.p.evaluate("__pad.set({haptics:false})"); await P.p.click("#ctlRumble")
    check("rumble: unsupported browser explained (not blamed on controller)", "can't make controllers rumble" in (await text(P, "#ctlMsg")))
    await P.p.click("#ctlSave")
    saved = await P.p.evaluate("LT.ps5.results.list('controller').length")
    check("controller: Save stores the result", saved == 1)
    await P.p.click("#ctlCopy"); await P.p.wait_for_timeout(200)
    clip = await P.p.evaluate("navigator.clipboard.readText()")
    check("controller: Copy puts the result on the clipboard", "CONTROLLER TEST (measured)" in clip, clip)
    await P.p.click('#ps5Tabs [data-tab="overview"]'); await P.p.wait_for_timeout(200)
    check("controller: leaving the tab stops reading the controller", await P.p.evaluate("LT.ps5.controller.raf") == 0)
    no_errors("controller", P); await P.ctx.close()


# ------------------------------------------------------------------ network
async def t_network(b):
    NET.update(lat=20, jitter=0, block_cf=False, load_extra=0, block_down=False)
    P = await open_page(b, None, "#/ps5/network")
    await P.p.click("#netRun")
    await P.p.wait_for_function("!LT.ps5.network.running", timeout=30000)
    out = await text(P, "#netResult"); last = await P.p.evaluate("LT.ps5.network.last")
    check("network: quick test finishes with a result", last and last["sent"] == 20, last)
    check("network: median close to the simulated 20 ms", last and 15 <= last["median"] <= 60, last)
    check("network: says it can't measure the PS5's ping to Fortnite", "can't tell you" in out.lower() and "fortnite server" in out.lower())
    check("network: progress bar reaches 100%", await P.p.evaluate("document.querySelector('#netBar').style.width") == "100%")
    check("network: uses Cloudflare first", "Cloudflare" in out)
    check("network: result saved", await P.p.evaluate("LT.ps5.results.list('network').length") == 1)
    check("network: extra tests locked for guest", await P.p.locator("#netExtra .ps5-lock").count() == 1)
    NET.update(jitter=90)
    await P.p.click("#netRun"); await P.p.wait_for_timeout(1500); await P.p.click("#netStop")
    await P.p.wait_for_function("!LT.ps5.network.running", timeout=30000)
    check("network: Stop ends the test early", "stopped" in (await text(P, "#netMsg")).lower())
    await P.p.click("#netRun"); await P.p.wait_for_function("!LT.ps5.network.running", timeout=40000)
    out = await text(P, "#netResult")
    check("network: unsteady connection flagged as jitter problem", "Unsteady" in out or "Some variation" in out, out)
    NET.update(jitter=0, block_cf=True)
    await P.p.click("#netRun"); await P.p.wait_for_function("!LT.ps5.network.running", timeout=40000)
    check("network: Cloudflare blocked -> falls back to the Lio Tweaks server", "Lio Tweaks server" in (await text(P, "#netResult")))
    NET.update(block_cf=False)
    no_errors("network (free)", P); await P.ctx.close()

    P = await open_page(b, "ult", "#/ps5/network")
    check("network (ult): extra tests unlocked", await P.p.locator("#loadRun").count() == 1)
    await P.p.click("#loadRun")
    await P.p.wait_for_function("!LT.ps5.network.running", timeout=40000)
    out = await text(P, "#loadOut")
    check("load test: extra lag while downloading is detected", "Extra lag while downloading" in out and "bufferbloat" in out.lower(), (await text(P, "#loadMsg")) + " | " + out)
    check("load test: result saved", await P.p.evaluate("LT.ps5.results.list('load').length") == 1)
    NET.update(block_down=True)
    await P.p.click("#loadRun"); await P.p.wait_for_function("!LT.ps5.network.running", timeout=40000)
    check("load test: blocked download explained, quick test still offered", "couldn't run" in (await text(P, "#loadMsg")))
    NET.update(block_down=False)
    await P.p.click("#pnRun")
    check("PS5 reader: asks for NAT type first", "NAT type" in (await text(P, "#pnMsg")))
    await P.p.select_option("#pnNat", "3"); await P.p.fill("#pnDl", "50"); await P.p.fill("#pnUl", "1")
    await P.p.click("#pnRun")
    out = await text(P, "#pnOut")
    check("PS5 reader: NAT 3, low upload and Wi-Fi explained", "Type 3" in out and "UPnP" in out and "Upload speed" in out and "Wi-Fi" in out, out)
    check("PS5 reader: speed doesn't decide in-game lag (honest note)", "rarely changes in-game lag" in out)
    await P.p.select_option("#netWhere", "wifi-near"); await P.p.click("#netRun"); await P.p.wait_for_function("!LT.ps5.network.running", timeout=30000)
    NET.update(lat=5)
    await P.p.select_option("#netWhere", "wired"); await P.p.click("#netRun"); await P.p.wait_for_function("!LT.ps5.network.running", timeout=30000)
    NET.update(lat=20)
    check("compare: Wi-Fi vs wired runs compared", "Wi-Fi vs wired" in (await text(P, "#cmpOut")))
    no_errors("network (ult)", P); await P.ctx.close()


# ------------------------------------------------------------------ display
async def t_display(b):
    P = await open_page(b, None, "#/ps5/display")
    boxes = P.p.locator("[data-step]")
    check("display: 10 setup steps", await boxes.count() == 10)
    for i in range(3): await boxes.nth(i).check()
    check("display: progress counts ticks", "3 of 10" in (await text(P, "#dispCount")))
    await P.p.reload(); await P.p.wait_for_function("LT.state.authReady"); await P.p.wait_for_timeout(300)
    check("display: ticks remembered after reload", "3 of 10" in (await text(P, "#dispCount")))
    await P.p.click("#dispReset")
    check("display: Clear ticks", "0 of 10" in (await text(P, "#dispCount")))
    await P.p.click("#dispCopy"); await P.p.wait_for_timeout(200)
    check("display: Copy steps", "120 Hz Output: Automatic" in await P.p.evaluate("navigator.clipboard.readText()"))
    await P.p.click("#dispCheck")
    check("display: reading check needs an answer", "Pick what" in (await text(P, "#dispVerdict")))
    await P.p.select_option("#dispHz", "60"); await P.p.select_option("#dispVrr", "off"); await P.p.click("#dispCheck")
    out = await text(P, "#dispVerdict")
    check("display: 60Hz reading -> likely limit, VRR 'doesn't raise FPS'", "only sending 60Hz" in out and "doesn't raise FPS" in out, out)
    await P.p.select_option("#dispHz", "120"); await P.p.select_option("#dispVrr", "on"); await P.p.click("#dispCheck")
    check("display: 120Hz + VRR on -> fine", "sending 120Hz" in (await text(P, "#dispVerdict")))
    await P.p.locator('[data-stuck="hz"]').click()
    check("display (guest): I'm stuck -> basic tip + troubleshooter offer", "Stuck on" in (await text(P, "#dispExtra")))
    sources = await P.p.locator("#ps5-display a[href^='https://']").evaluate_all("a => a.map(x => x.href)")
    check("display: steps link to Sony and Epic sources", any("playstation.com" in s for s in sources) and any("epicgames.com" in s for s in sources))
    no_errors("display (guest)", P); await P.ctx.close()

    P = await open_page(b, "ult", "#/ps5/display")
    await P.p.locator('[data-stuck="confirm"]').click(); await P.p.wait_for_timeout(200)
    check("display (ult): I'm stuck opens the matching troubleshooter", await P.p.input_value("#vrrProblem") == "still60" and "Performance Mode" in (await text(P, "#vrrOut")))
    await P.p.select_option("#vrrProblem", "flicker")
    check("display (ult): troubleshooter answers change with the problem", "Video Transfer Rate" in (await text(P, "#vrrOut")))
    no_errors("display (ult)", P); await P.ctx.close()


# ------------------------------------------------------------------ performance + engine
ENGINE_CASES = [
    ({"pScreen": "tv60"}, "Screen"),
    ({"pScreen": "tv120", "pHz": "off", "pPreset": "resolution"}, "120 Hz Output"),
    ({"pScreen": "tv120", "pHz": "auto", "pVoi": "60", "pPreset": "performance", "pFn": "on"}, "Video Output Information"),
    ({"pScreen": "tv120", "pHz": "auto", "pVoi": "120", "pPreset": "resolution", "pFn": "on"}, "Game Presets"),
    ({"pScreen": "mon120", "pHz": "auto", "pVoi": "120", "pPreset": "performance", "pFn": "missing"}, "Fortnite 120 FPS Mode"),
    ({"pScreen": "tv120", "pHz": "auto", "pVoi": "120", "pPreset": "performance", "pFn": "on", "pPort": "receiver", "pCable": "included"}, "HDMI connection"),
    ({"pScreen": "tv120", "pHeat": "warning", "pHz": "off"}, "Heat"),
]
GOOD = {"pScreen": "tv120", "pPort": "direct21", "pCable": "included", "pTvMode": "on", "pGameMode": "on", "pHz": "auto", "pPreset": "performance",
        "pFn": "on", "pVoi": "120", "pVrr": "on", "pHeat": "normal", "pSw": "current", "pConn": "wired", "pNat": "2"}


async def t_performance(b):
    P = await open_page(b, "ult", "#/ps5/performance")
    for ans, top in ENGINE_CASES:
        got = await P.p.evaluate("(a) => (LT.ps5.perfEngine(a, {}).top || {}).area", ans)
        check(f"engine: {json.dumps(ans)} -> top '{top}'", got == top, got)
    got = await P.p.evaluate("(a) => LT.ps5.perfEngine(a, {network:{median:20,jitter:2,loss:0,at:Date.now()}, controller:{at:Date.now(), drift:{left:{maxR:.01,level:'good',word:'No drift detected'},right:{maxR:.02,level:'good',word:'No drift detected'}}}}).top", GOOD)
    check("engine: everything fine -> no 'most likely limit'", got is None, got)
    got = await P.p.evaluate("(a) => LT.ps5.perfEngine(a, {network:{median:120,jitter:30,loss:0,at:Date.now()}}).top.area", GOOD)
    check("engine: only a bad measured network -> Home network", got == "Home network", got)
    txt = await P.p.evaluate("(a) => JSON.stringify(LT.ps5.perfEngine(a, {}))", {"pScreen": "tv120", "pHz": "off"})
    check("engine: no FPS promise in any wording", not re.search(r"(increase|boost|raise|more) (your )?FPS|FPS (boost|increase)|guarantee", txt, re.I), txt[:200])

    await P.p.click("#perfForm button[type=submit]")
    check("performance: needs the screen answer", "Choose your screen" in (await text(P, "#perfMsg")))
    for k, v in {"pScreen": "tv120", "pPort": "directOther", "pHz": "auto", "pPreset": "performance", "pFn": "on", "pVoi": "60"}.items():
        await P.p.select_option("#" + k, v)
    await P.p.click("#perfForm button[type=submit]")
    out = await text(P, "#perfOut")
    check("performance: shows MOST LIKELY LIMIT first", out.upper().find("MOST LIKELY LIMIT") != -1 and "Video Output Information" in out.split("\n")[1] + out[:400], out[:300])
    check("performance: 'can't see your PS5 or measure FPS' disclaimer", "can't see your PS5 or measure FPS" in out)
    check("performance: untested controller/network flagged as Measured checks", "not tested yet" in out)
    await P.p.click("#perfSave")
    await P.p.click("#perfCopy"); await P.p.wait_for_timeout(200)
    check("performance: Copy report", "PERFORMANCE CHECK" in await P.p.evaluate("navigator.clipboard.readText()"))
    await P.p.select_option("#pPort", "direct21"); await P.p.select_option("#pVoi", "120")
    await P.p.click("#perfForm button[type=submit]")
    check("performance: second check compares with the saved one", "Last check" in (await text(P, "#perfOut")))
    await P.p.reload(); await P.p.wait_for_function("LT.ps5.fullState === 'ready'"); await P.p.wait_for_timeout(300)
    check("performance: answers remembered", await P.p.input_value("#pPort") == "direct21")
    await P.p.click("#perfClear"); await P.p.wait_for_timeout(200)
    check("performance: Clear answers", await P.p.input_value("#pPort") == "")
    no_errors("performance", P); await P.ctx.close()


# ------------------------------------------------------------------ storage optimizer
CALC_CASES = [
    ({"total": 667, "used": 500}, {"ok": True, "status": "ok", "free": 167, "overBy": 0}),
    ({"total": 667, "used": 640}, {"ok": True, "status": "low", "free": 27, "overBy": 40}),
    ({"total": 848, "used": 700}, {"ok": True, "status": "over", "free": 148, "overBy": 100}),
    ({"total": 848, "free": 148}, {"ok": True, "status": "over", "used": 700}),
    ({"total": 1890, "used": 600}, {"ok": True, "status": "ok", "overBy": 0}),
    ({"total": 667, "used": 610, "target": 650}, {"ok": True, "status": "ok", "overBy": 0, "free": 57}),
    ({"total": 667, "used": 620, "target": 650}, {"ok": True, "status": "low", "overBy": 0}),
    ({"total": 667, "used": 0}, {"ok": True, "status": "ok", "free": 667}),
    ({"total": 667, "used": 667}, {"ok": True, "status": "low", "free": 0}),
    ({"total": 667, "used": "512,5"}, {"ok": True, "used": 512.5}),
    ({"total": "", "used": 100}, {"ok": False, "field": "total"}),
    ({"total": 0, "used": 0}, {"ok": False, "field": "total"}),
    ({"total": -5, "used": 1}, {"ok": False, "field": "total"}),
    ({"total": 667}, {"ok": False, "field": "value"}),
    ({"total": 667, "used": 700}, {"ok": False, "field": "value"}),
    ({"total": 667, "free": 700}, {"ok": False, "field": "value"}),
    ({"total": 667, "used": -1}, {"ok": False, "field": "value"}),
    ({"total": 667, "used": "abc"}, {"ok": False, "field": "value"}),
    ({"total": 667, "used": 100, "target": 700}, {"ok": False, "field": "target"}),
    ({"total": 667, "used": 100, "target": 0}, {"ok": False, "field": "target"}),
    ({"total": 667, "used": 100, "breakdown": {"games": -1}}, {"ok": False, "field": "breakdown"}),
]


async def t_storage(b):
    P = await open_page(b, None, "#/ps5/storage")
    for inp, exp in CALC_CASES:
        r = await P.p.evaluate("(i) => LT.ps5.storage.calc(i)", inp)
        ok = all(abs(r.get(k) - v) < 0.01 if isinstance(v, (int, float)) and not isinstance(v, bool) else r.get(k) == v for k, v in exp.items())
        check(f"storage calc: {json.dumps(inp)}", ok, r)
    r = await P.p.evaluate("LT.ps5.storage.calc({total: 667, used: 100})")
    check("storage calc: default target is 600 GB", r["target"] == 600)
    check("storage calc: small console note about 600 GB leaving ~67 GB", any("67 GB" in n for n in r["notes"]), r["notes"])
    r = await P.p.evaluate("LT.ps5.storage.calc({total: 667, used: 300, breakdown: {games: 500, media: 10}})")
    check("storage calc: breakdown bigger than used space is flagged", any("more than your used space" in n for n in r["notes"]), r["notes"])

    # UI — free version
    await P.p.click("#ps5StForm button[type=submit]")
    check("storage UI: asks for usable storage first", "usable storage" in (await text(P, "#ps5StMsg")).lower())
    await P.p.select_option("#ps5StModel", "original")
    check("storage UI: picking a model fills in ~667 GB", await P.p.input_value("#ps5StTotal") == "667")
    await P.p.select_option("#ps5StModel", "slim")
    check("storage UI: Slim fills in ~848 GB", await P.p.input_value("#ps5StTotal") == "848")
    await P.p.select_option("#ps5StModel", "original")
    await P.p.fill("#ps5StValue", "520"); await P.p.click("#ps5StForm button[type=submit]")
    out = await text(P, "#ps5StOut")
    check("storage UI: within target result", "within your 600 GB target" in out and "Free 147 GB" in out, out[:300])
    check("storage UI: result labelled Your reading", "YOUR READING" in out.upper())
    check("storage UI: no FPS claim, says it doesn't raise FPS", "doesn't make games run faster or raise FPS" in out)
    check("storage UI: target marker drawn at 600 GB", "Target 600 GB" in out and await P.p.locator(".ps5-sbar-target").count() == 1)
    await P.p.fill("#ps5StValue", "630"); await P.p.click("#ps5StForm button[type=submit]")
    out = await text(P, "#ps5StOut")
    check("storage UI: under 50 GB free -> warning", "under 50 GB" in out and "may fail" in out, out[:300])
    check("storage UI: warning bar styling", await P.p.locator(".ps5-sbar.low").count() == 1)
    await P.p.fill("#ps5StValue", "610"); await P.p.fill("#ps5StTarget", "500"); await P.p.click("#ps5StForm button[type=submit]")
    out = await text(P, "#ps5StOut")
    check("storage UI: custom target used (500 GB) and over-by shown", "110 GB over your 500 GB target" in out, out[:300])
    await P.p.click("#ps5StTarget600")
    check("storage UI: Reset target button sets 600", await P.p.input_value("#ps5StTarget") == "600")
    await P.p.select_option("#ps5StMode", "free")
    check("storage UI: switching to Free space relabels the field", (await text(P, "label[for=ps5StValue]")) == "Free space (GB)")
    await P.p.fill("#ps5StValue", "800"); await P.p.click("#ps5StForm button[type=submit]")
    check("storage UI: free bigger than total rejected", "can't be more than your usable storage" in (await text(P, "#ps5StMsg")))
    await P.p.fill("#ps5StValue", "100"); await P.p.click("summary:has-text('Optional')")
    await P.p.fill("#ps5SGames", "450"); await P.p.fill("#ps5SMedia", "60"); await P.p.fill("#ps5SOther", "40")
    await P.p.click("#ps5StForm button[type=submit]")
    out = await text(P, "#ps5StOut")
    check("storage UI: breakdown table + Media Gallery tip", "what's using the space" in out.replace("’", "'").lower() and "Media Gallery" in out and "Copy the ones you want" in out, out[:500])
    await P.p.click("#ps5StCopy"); await P.p.wait_for_timeout(200)
    clip = await P.p.evaluate("navigator.clipboard.readText()")
    check("storage UI: Copy summary", "STORAGE CHECK" in clip and "raise FPS" in clip, clip)
    check("storage UI (free): no Save button — saving is Ultimate", await P.p.locator("#ps5StSave").count() == 0)
    check("storage UI (free): planner is locked", await P.p.locator("#ps5StExtra .ps5-lock").count() == 1 and await P.p.locator("#ps5GPlan").count() == 0)
    tips = await text(P, "#ps5StTips")
    check("storage tips: 7 safe steps, safest first", await P.p.locator(".ps5-tips li").count() == 7 and tips.find("Delete games you no longer play") < tips.find("Saved data"))
    check("storage tips: PS5 games can't be played from USB (Sony)", "can't be played from USB" in tips)
    check("storage tips: saved data only after backup", "back it up before deleting" in tips.lower())
    check("storage tips: warns against Safe Mode resets", "Reset PS5" in tips and "erase everything" in tips)
    links = await P.p.locator("#ps5StTips a").evaluate_all("a => a.map(x => x.href)")
    check("storage tips: link Sony's USB and M.2 pages", any("ps5-extended-storage" in l for l in links) and any("ps5-install-m2-ssd" in l for l in links), links)
    await P.p.reload(); await P.p.wait_for_function("LT.state.authReady"); await P.p.wait_for_timeout(300)
    check("storage UI: inputs remembered on this device", await P.p.input_value("#ps5StValue") == "100" and await P.p.input_value("#ps5StMode") == "free")
    await P.p.click("#ps5StClear"); await P.p.wait_for_timeout(200)
    check("storage UI: Clear empties the form", await P.p.input_value("#ps5StValue") == "" and await P.p.input_value("#ps5StTarget") == "600")
    no_errors("storage (free)", P); await P.ctx.close()

    # Ultimate: planner + saving
    P = await open_page(b, "ult", "#/ps5/storage")
    plan = lambda games, need, usb: P.p.evaluate("([g, n, u]) => LT.ps5.storagePlan(g, n, {usb: u})", [games, need, usb])
    G = [
        {"name": "Old PS4 game", "size": 50, "type": "ps4", "last": "old", "source": "digital"},
        {"name": "Finished PS5 game", "size": 120, "type": "ps5", "last": "months", "source": "disc"},
        {"name": "Current game", "size": 90, "type": "ps5", "last": "week", "source": "digital"},
        {"name": "Plus game", "size": 70, "type": "ps5", "last": "never", "source": "plus"},
        {"name": "Kept favourite", "size": 150, "type": "ps5", "last": "old", "source": "digital", "keep": True},
        {"name": "Recent-ish", "size": 40, "type": "ps5", "last": "month", "source": "digital"}]
    r = await plan(G, 100, True)
    check("planner: with USB, PS4 game goes to USB first (still playable)", r["steps"][0]["name"] == "Old PS4 game" and r["steps"][0]["action"] == "usb-play", r["steps"])
    check("planner: then old PS5 game archived to USB", r["steps"][1]["action"] == "usb-store", r["steps"])
    check("planner: stops once target is reached", r["reached"] and r["freed"] >= 100 and len(r["steps"]) == 2, r)
    check("planner: never touches games played this week or marked Keep", not any(s["name"] in ("Current game", "Kept favourite") for s in r["steps"]))
    r = await plan(G, 100, False)
    check("planner: without USB, suggests deleting oldest-played first", all(s["action"] == "delete" for s in r["steps"]) and r["steps"][0]["name"] == "Plus game", r["steps"])
    r = await plan(G, 1000, False)
    check("planner: reports a shortfall when the list can't cover it", not r["reached"] and r["shortfall"] > 0, r)
    check("planner: 'played this month' only as a last resort", r["steps"][-1]["name"] == "Recent-ish", [s["name"] for s in r["steps"]])
    r = await plan(G, 0, True)
    check("planner: nothing needed when already within target", r["steps"] == [] and r["reached"], r)
    r = await plan([{"name": "", "size": 10, "type": "ps5", "last": "old"}, {"name": "x", "size": -3, "type": "ps5", "last": "old"}, {"name": "y", "size": 5, "type": "xbox", "last": "old"}], 10, True)
    check("planner: bad rows rejected with clear reasons", not r["ok"] and len(r["errors"]) == 3, r)

    await P.p.click("#ps5GPlan")
    check("planner UI: asks to run the calculator first", "Run the Storage Calculator" in (await text(P, "#ps5GMsg")))
    await P.p.select_option("#ps5StModel", "original"); await P.p.fill("#ps5StValue", "640"); await P.p.click("#ps5StForm button[type=submit]")
    check("storage (ult): Save this check button present", await P.p.locator("#ps5StSave").count() == 1)
    await P.p.click("#ps5StSave")
    check("storage (ult): check saved", await P.p.evaluate("LT.ps5.results.list('storage').length") == 1)
    evil = '<img src=x onerror="window.__pwned=1">'
    await P.p.fill("#ps5GName0", evil); await P.p.fill("#ps5GSize0", "60"); await P.p.select_option("#ps5GType0", "ps4"); await P.p.select_option("#ps5GLast0", "old")
    await P.p.click("#ps5GAdd")
    await P.p.fill("#ps5GName1", "Big PS5 game"); await P.p.fill("#ps5GSize1", "80"); await P.p.select_option("#ps5GLast1", "never")
    await P.p.click("#ps5GAdd")
    check("planner UI: Add a game adds a row", await P.p.locator(".ps5-game-row").count() == 3)
    await P.p.click('[data-del="2"]')
    check("planner UI: Remove deletes the row", await P.p.locator(".ps5-game-row").count() == 2)
    await P.p.check("#ps5GUsb"); await P.p.click("#ps5GPlan")
    out = await text(P, "#ps5GOut")
    check("planner UI: plan reaches target (need 40 GB: 600 target / 50 GB free rule)", "your storage plan" in out.lower() and "Move to USB extended storage" in out, out[:400])
    check("planner UI: game names shown as text, never run as code", await P.p.evaluate("!window.__pwned && document.querySelectorAll('#ps5GOut img').length === 0") and "<img" in out)
    check("planner UI: plan disclaimer says it doesn't raise FPS", "doesn't raise FPS" in out)
    await P.p.click("#ps5GSave"); await P.p.click("#ps5GCopy"); await P.p.wait_for_timeout(200)
    check("planner UI: Save and Copy plan", await P.p.evaluate("LT.ps5.results.list('storage').length") == 2 and "STORAGE PLAN" in await P.p.evaluate("navigator.clipboard.readText()"))
    await P.p.reload(); await P.p.wait_for_function("LT.ps5.fullState === 'ready'"); await P.p.wait_for_timeout(300)
    check("planner UI: game list remembered", await P.p.locator(".ps5-game-row").count() == 2 and await P.p.input_value("#ps5GName1") == "Big PS5 game")
    await P.p.click("#ps5GClearList")
    check("planner UI: Clear list", await P.p.locator(".ps5-game-row").count() == 1 and await P.p.input_value("#ps5GName0") == "")
    await tab(P, "history")
    await P.p.wait_for_function("!document.querySelector('#hAcct .spinner')")
    check("history: storage checks and plans listed", (await text(P, "#ps5-history")).count("Storage check / plan") == 2)
    no_errors("storage (ult)", P); await P.ctx.close()


# ------------------------------------------------------------------ fortnite / maintenance / history / overview / checklist
async def t_full_rest(b):
    P = await open_page(b, "ult", "#/ps5/fortnite")
    await P.p.click("#ps5FnForm button[type=submit]")
    check("fortnite: needs screen", "Choose your screen" in (await text(P, "#ps5FnMsg")))
    await P.p.select_option("#ps5FnScreen", "60"); await P.p.click("#ps5FnForm button[type=submit]")
    out = await text(P, "#ps5FnOut")
    check("fortnite: 60Hz screen -> 120 FPS Mode Off", re.search(r"120 FPS Mode.{0,40}Off", out, re.S) is not None and "Performance Mode" not in out, out[:300])
    check("fortnite: no drift test -> deadzones marked as starting points", "Run the Controller Drift Test" in out)
    await P.p.evaluate("""LT.ps5.results.add('controller','test',{at:Date.now(),device:'x',drift:{left:{maxR:.13,level:'bad',word:'Noticeable drift',deadzone:15},right:{maxR:.02,level:'good',word:'No drift detected',deadzone:null}}})""")
    await P.p.click('#ps5Tabs [data-tab="overview"]'); await tab(P, "fortnite")
    await P.p.select_option("#ps5FnScreen", "120"); await P.p.select_option("#ps5FnMode", "zb"); await P.p.click("#ps5FnForm button[type=submit]")
    out = await text(P, "#ps5FnOut")
    check("fortnite: measured left drift -> 15% deadzone, labelled Measured", "15%" in out and "MEASURED" in out.upper(), out[:400])
    check("fortnite: 120Hz -> Performance Mode + 120 FPS Mode On (Epic steps)", "Performance Mode" in out and "120 FPS Mode" in out)
    check("fortnite: Zero Build -> Combat Pro, no Turbo Building", "Combat Pro" in out and "Turbo Building" not in out)
    await P.p.click("#ps5FnCopy"); await P.p.wait_for_timeout(200)
    check("fortnite: Copy settings card", "FORTNITE SETTINGS" in await P.p.evaluate("navigator.clipboard.readText()"))
    await P.p.click("#ps5FnSave"); check("fortnite: Save", await P.p.evaluate("LT.ps5.results.list('fortnite').length") == 1)

    await tab(P, "maintenance")
    n = await P.p.locator("[data-mdone]").count()
    check("maintenance: 7 care jobs", n == 7)
    check("maintenance: data-erasing resets clearly warned", "delete all your data" in (await text(P, "#ps5-maintenance")))
    await P.p.locator('[data-mdone="sw"]').click(); await P.p.wait_for_timeout(150)
    check("maintenance: Mark done today", "Last done today" in (await text(P, "#ps5-maintenance")))
    await P.p.locator('[data-mundo="sw"]').click(); await P.p.wait_for_timeout(150)
    check("maintenance: Undo", await P.p.locator('[data-mundo="sw"]').count() == 0)
    await P.p.locator('[data-mdone="dust"]').click()
    await tab(P, "overview")
    check("overview (ult): shows maintenance jobs due", "maintenance jobs due" in (await text(P, "#ps5-overview")))

    await tab(P, "history")
    await P.p.wait_for_function("!document.querySelector('#hAcct .spinner')")
    before = await P.p.locator("[data-hdel]").count()
    check("history: lists saved results", before >= 2, before)
    check("history: no account table -> says results stay on this device", "isn't switched on" in (await text(P, "#hAcct")))
    await P.p.locator("[data-hdel]").first.click(); await P.p.wait_for_timeout(200)
    check("history: Delete one", await P.p.locator("[data-hdel]").count() == before - 1)
    await P.p.click("#hCopy"); await P.p.wait_for_timeout(200)
    check("history: Copy all", "SAVED RESULTS" in await P.p.evaluate("navigator.clipboard.readText()"))
    await P.p.click("#hClear"); await P.p.wait_for_timeout(300)
    check("history: Delete all (after confirm)", await P.p.locator("[data-hdel]").count() == 0)
    no_errors("fortnite/maintenance/history", P); await P.ctx.close()

    P = await open_page(b, "ult", "#/ps5/display", ps5_table=True)
    await P.p.select_option("#dispHz", "120"); await P.p.click("#dispCheck"); await P.p.wait_for_timeout(300)
    await tab(P, "history"); await P.p.wait_for_function("!document.querySelector('#hAcct .spinner')")
    check("history: with ps5_results table, saved results go to the account", await P.p.locator("[data-adel]").count() == 1, await text(P, "#hAcct"))
    await P.p.locator("[data-adel]").first.click(); await P.p.wait_for_timeout(300)
    check("history: delete from account", await P.p.locator("[data-adel]").count() == 0)
    no_errors("account sync", P); await P.ctx.close()

    P = await open_page(b, None, "#/ps5")
    cards = await P.p.locator(".ps5-card").count()
    check("overview: a card for each of the 9 sections", cards == 9, cards)
    await P.p.locator('.ps5-card[data-tab="controller"]').click(); await P.p.wait_for_timeout(200)
    check("overview: card opens its section", P.p.url.endswith("#/ps5/controller"))
    for t in ["overview", "performance", "controller", "network", "storage", "display", "fortnite", "maintenance", "checklist", "history"]:
        await tab(P, t)
    check("tabs: all 10 tabs open their panel", P.p.url.endswith("#/ps5/history"))
    await P.p.go_back(); await P.p.wait_for_timeout(300)
    check("tabs: browser Back returns to the previous tab", await P.p.evaluate("LT.ps5.tab") == "checklist")
    await P.p.click("#psForm button[type=submit]")
    check("quick checklist (existing): builds", await P.p.locator("#psResults input[type=checkbox]").count() > 10)
    await P.p.locator("#psResults input[type=checkbox]").first.check()
    check("quick checklist: progress updates", (await text(P, "#psCount")).startswith("1 of"))
    await P.p.click("#psCopy"); await P.p.wait_for_timeout(200)
    check("quick checklist: Copy", "PS5 CHECKLIST" in await P.p.evaluate("navigator.clipboard.readText()"))
    await P.p.click("#psReset")
    check("quick checklist: Clear ticks", (await text(P, "#psCount")).startswith("0 of"))
    check("quick checklist: 'fully optimized' claim removed", "fully optimized" not in (await P.p.content()))
    no_errors("overview/tabs/checklist", P); await P.ctx.close()


# ------------------------------------------------------------------ every button sweep
async def t_sweep(b):
    for user in (None, "ult"):
        P = await open_page(b, user, "#/ps5")
        clicked = 0
        for t in ["overview", "performance", "controller", "network", "storage", "display", "fortnite", "maintenance", "checklist", "history"]:
            await P.p.goto(BASE + "#/ps5/" + t); await P.p.wait_for_timeout(250)
            n = await P.p.locator(f"#ps5-{t} button").count()
            for i in range(n):
                btn = P.p.locator(f"#ps5-{t} button").nth(i)
                if not await btn.is_visible() or not await btn.is_enabled(): continue
                label = (await btn.inner_text()).strip()
                if re.search(r"lag test|lag-under-load|drift test|Test triggers", label, re.I): continue   # long tests covered above
                try:
                    await btn.click(timeout=2000); clicked += 1
                except Exception as e:
                    P.errors.append(f"click {t}/{label}: {e}")
                await P.p.wait_for_timeout(80)
                if not P.p.url.split("#")[1].startswith("/ps5"):
                    await P.p.goto(BASE + "#/ps5/" + t); await P.p.wait_for_timeout(200)
                if t != P.p.url.split("/")[-1]: await P.p.goto(BASE + "#/ps5/" + t); await P.p.wait_for_timeout(200)
        check(f"button sweep ({user or 'guest'}): clicked {clicked} buttons with no errors", clicked > 15 and not P.errors, P.errors)
        dups = await P.p.evaluate("(() => { const c = {}; document.querySelectorAll('[id]').forEach(e => c[e.id] = (c[e.id] || 0) + 1); return Object.keys(c).filter(k => c[k] > 1); })()")
        check(f"no duplicate element IDs on the site after opening every PS5 tab ({user or 'guest'})", not dups, dups)
        await P.p.goto(BASE + "#/fortnite"); await P.p.wait_for_timeout(200)
        await P.p.fill("#fnCpu", "Ryzen 5 5600"); await P.p.fill("#fnGpu", "RTX 3060"); await P.p.locator("#fnForm button[type=submit]").click(); await P.p.wait_for_timeout(300)
        check(f"existing Fortnite Optimizer still works after the PS5 Fortnite tab ({user or 'guest'})", "empty" not in (await P.p.locator("#fnResults").inner_html())[:40] and await P.p.locator("#fnResults .result-block").count() > 0)
        await P.ctx.close()


# ------------------------------------------------------------------ security: hostile saved data
async def t_security(b):
    P = await open_page(b, "ult", "#/ps5")
    evil = '<img src=x onerror="window.__pwned=1">'
    await P.p.evaluate("""(evil) => {
      const k = 'lt_ps5_results_u-ult', now = Date.now();
      localStorage.setItem(k, JSON.stringify([
        {id:'a', kind:'controller', summary: evil, at: now, data: {at: now, device: evil, drift: {left:{maxR:.3, level:'bad" onmouseover="window.__pwned=1', word: evil, deadzone: evil}, right:{maxR:.01, level:'good', word: evil, deadzone:null}}}},
        {id:'b', kind:'network', summary: evil, at: now, data: {median: evil, jitter: evil, loss: evil, where: 'wired', target: evil, at: now}},
        {id:'c', kind:'load', summary: evil, at: now, data: {idle: evil, loaded: evil, added: 99, mbps: evil, at: now}},
        {id:'d', kind:'performance', summary: evil, at: now, data: {bad: evil, check: evil, at: now}},
        {id:'e', kind:'display', summary: evil, at: now, data: {hz: evil, vrr: evil, at: now}}]));
      localStorage.setItem('lt_ps5_maint_u-ult', JSON.stringify({sw: evil}));
      localStorage.setItem('lt_ps5_perf_answers_u-ult', JSON.stringify({pScreen: 'tv120', pPort: evil}));
    }""", evil)
    for t in ["overview", "performance", "network", "fortnite", "maintenance", "history", "display"]:
        await P.p.goto(BASE + "#/ps5/" + t); await P.p.wait_for_timeout(300)
        if t == "performance":
            await P.p.click("#perfForm button[type=submit]"); await P.p.wait_for_timeout(200)
            await P.p.click("#perfForm button[type=submit]"); await P.p.wait_for_timeout(200)
        if t == "fortnite":
            await P.p.select_option("#ps5FnScreen", "120"); await P.p.click("#ps5FnForm button[type=submit]"); await P.p.wait_for_timeout(200)
        await P.p.mouse.move(300, 400); await P.p.mouse.move(600, 600)
    injected = await P.p.evaluate("document.querySelectorAll('img[src=x], [onmouseover], [onerror]').length")
    pwned = await P.p.evaluate("!!window.__pwned")
    check("security: hostile saved data is shown as text, never run as code", injected == 0 and not pwned, (injected, pwned))
    await P.ctx.close()


# ------------------------------------------------------------------ existing site regression
async def t_regression(b):
    P = await open_page(b, None, "#/")
    routes = await P.p.locator("#mainNav a").evaluate_all("a => a.map(x => x.getAttribute('href'))")
    for r in routes:
        await P.p.goto(BASE + r); await P.p.wait_for_timeout(150)
    check(f"site: all {len(routes)} menu pages open", not P.errors and await P.p.locator(".view.active").count() == 1, P.errors)
    await P.p.goto(BASE + "#/store"); await P.p.wait_for_selector("#storeGrid .prod-card")
    check("store: 10 products listed (retired packs hidden)", await P.p.locator("#storeGrid .prod-card").count() == 10)
    check("store: nothing buyable until Stripe checkout is set up", await P.p.locator('#storeGrid [data-act="buy"]').count() == 0 and "Checkout isn't open yet" in (await text(P, "#storeNotice")))
    await P.p.goto(BASE + "#/store/ultimate-bundle"); await P.p.wait_for_selector("#storeDetail .prod-hero")
    check("store: Ultimate Bundle page shows $59.99 and paused checkout", "$59.99" in (await text(P, "#storeDetail")) and "Checkout not set up yet" in (await text(P, "#storeDetail")))
    await P.p.goto(BASE + "#/account")
    await P.p.click('#acctForms [data-tab="login"]')
    await P.p.fill("#loginEmail", "ult@test.local"); await P.p.fill("#loginPw", "wrong"); await P.p.click("#loginForm button")
    await P.p.wait_for_timeout(300)
    check("login: wrong password -> error message", "incorrect" in (await text(P, "#acctMsg")).lower())
    await P.p.fill("#loginPw", "correct-horse"); await P.p.click("#loginForm button")
    await P.p.wait_for_function("location.hash === '#/dashboard' && LT.state.user", timeout=5000)
    check("login: correct password -> dashboard, signed in", await P.p.evaluate("LT.state.user.email") == "ult@test.local")
    await P.p.wait_for_function("LT.ps5.fullState === 'ready'", timeout=8000)
    check("login: full PS5 version unlocks after logging in (no reload)", True)
    await P.p.wait_for_timeout(400)
    check("dashboard: previous-Ultimate owner keeps all 4 downloads", await P.p.locator('#dashDownloads [data-act="download"]').count() == 4)
    await P.p.goto(BASE + "#/store"); await P.p.wait_for_selector("#storeGrid .prod-card")
    dl = await P.p.locator('#storeGrid [data-act="download"]').evaluate_all("bs => bs.map(b => b.closest('[data-product]').dataset.product)")
    check("store: previous-Ultimate owner sees Download on Ultimate Tweaks, FPS Boost and Ping Reducer", sorted(dl) == ["fps", "network", "ultimate-tweaks"], dl)
    check("store: and PlayStation Optimization shows Open", await P.p.locator('[data-product="playstation"] a[href="#/ps5"]').count() == 1)
    await P.p.evaluate("LT.logout()"); await P.p.wait_for_function("!LT.state.user")
    check("logout works", True)
    no_errors("site regression (store/login)", P); await P.ctx.close()

    P = await open_page(b, "free", "#/store"); await P.p.wait_for_selector("#storeGrid .prod-card")
    # New checkout is CLOSED on the live site (config.js checkoutOpen: false): even a product switched to
    # on-sale in the page shows no Buy button
    await P.p.evaluate("""(() => { const p = LT.store.byId('aim'); p.status = 'on-sale'; p.paymentLink = 'https://buy.stripe.com/test_aim'; LT.go('#/store/lio-aim-optimizer'); })()""")
    await P.p.wait_for_selector('#storeDetail'); await P.p.wait_for_timeout(500)
    check("store: checkout closed -> no Buy button, even for a product switched to on-sale", await P.p.locator('#storeDetail [data-act="buy"]').count() == 0)
    # With checkout opened (in the page only), the buy flow still works
    await P.p.evaluate("""(() => { LT.config.checkoutOpen = true; LT.go('#/store'); setTimeout(() => LT.go('#/store/lio-aim-optimizer'), 100); })()""")
    await P.p.wait_for_selector('#storeDetail [data-act="buy"]')
    await P.p.locator('#storeDetail [data-act="buy"]').click(); await P.p.wait_for_timeout(800)
    url = P.nav[-1] if P.nav else ""
    check("store: with checkout opened, logged-in Buy opens the Stripe payment link with the user id", url.startswith("https://buy.stripe.com/test_aim") and "client_reference_id=u-free" in url, url)
    await P.p.goto(BASE + "#/pro"); await P.p.wait_for_timeout(300)
    await P.p.evaluate("LT.config.checkoutOpen = false"); nav_before = len(P.nav)
    pro_btn = P.p.locator("#view-pro button, [data-view=pro] button, [data-view=pro] a.btn").filter(has_text=re.compile("Pro", re.I)).first
    await pro_btn.click(); await P.p.wait_for_timeout(800)
    check("pro: checkout closed -> the subscribe button opens no Stripe page and says sign-ups are paused",
          not any("buy.stripe.com" in u for u in P.nav[nav_before:]) and "paused" in (await text(P, "#proMsg")).lower(), (P.nav[nav_before:], await text(P, "#proMsg")))
    no_errors("site regression (stripe links)", P); await P.ctx.close()

    P = await open_page(b, None, "#/account")
    await P.p.click('#acctForms [data-tab="signup"]')
    await P.p.fill("#suEmail", "new@test.local"); await P.p.fill("#suPw", "short"); await P.p.fill("#suPw2", "short"); await P.p.click("#signupForm button")
    check("signup: short password rejected", "8 characters" in (await text(P, "#acctMsg")))
    await P.p.fill("#suPw", "longenough1"); await P.p.fill("#suPw2", "longenough1"); await P.p.click("#signupForm button"); await P.p.wait_for_timeout(300)
    check("signup: success asks to confirm email", "confirmation link" in (await text(P, "#acctMsg")))
    await P.p.goto(BASE + "#/controller"); await P.p.click("#ctForm button[type=submit]")
    check("Controller Lab (existing) still works", "Your controller profile".upper() in (await text(P, "#ctResults")).upper())
    await P.p.goto(BASE + "#/fortnite"); await P.p.wait_for_timeout(200)
    await P.p.fill("#fnCpu", "Ryzen 5 5600"); await P.p.fill("#fnGpu", "RTX 3060"); await P.p.locator("#fnForm button[type=submit]").click(); await P.p.wait_for_timeout(300)
    check("Fortnite Optimizer (existing) still works", await P.p.locator("#fnResults .result-block").count() > 0)
    no_errors("site regression (signup/tools)", P); await P.ctx.close()


# ------------------------------------------------------------------ mobile
async def t_mobile(b):
    for vp in ({"width": 390, "height": 844}, {"width": 360, "height": 740}):
        P = await open_page(b, "ult", "#/ps5", viewport=vp)
        bad = []
        for t in ["overview", "performance", "controller", "network", "storage", "display", "fortnite", "maintenance", "checklist", "history"]:
            await P.p.goto(BASE + "#/ps5/" + t); await P.p.wait_for_timeout(300)
            sw = await P.p.evaluate("[document.documentElement.scrollWidth, innerWidth]")
            if sw[0] > sw[1] + 1: bad.append((t, sw))
            if vp["width"] == 390 and t in ("overview", "controller", "performance", "network", "storage"):
                await P.p.screenshot(path=str(OUT / f"mobile-{t}.png"), full_page=False)
        check(f"mobile {vp['width']}px: no sideways scrolling on any tab", not bad, bad)
        h = await P.p.locator("#ps5Tabs .ps5-tab").first.evaluate("e => e.getBoundingClientRect().height")
        check(f"mobile {vp['width']}px: tabs are finger-sized (>=44px)", h >= 44, h)
        small = await P.p.evaluate("Array.from(document.querySelectorAll('.view[data-view=ps5] input, .view[data-view=ps5] select')).filter(e => parseFloat(getComputedStyle(e).fontSize) < 16).length")
        check(f"mobile {vp['width']}px: PS5 form fields are 16px (no iPhone zoom-on-tap)", small == 0, small)
        ov = await P.p.evaluate("(() => { const t = document.querySelector('#ps5Tabs'); return t.scrollWidth > t.clientWidth && getComputedStyle(t).overflowX === 'auto'; })()")
        check(f"mobile {vp['width']}px: tab bar swipes sideways", ov)
        await P.p.goto(BASE + "#/ps5/performance"); await P.p.wait_for_timeout(200)
        await P.p.select_option("#pScreen", "tv60"); await P.p.click("#perfForm button[type=submit]"); await P.p.wait_for_timeout(700)
        if vp["width"] == 390: await P.p.screenshot(path=str(OUT / "mobile-performance-result.png"))
        check(f"mobile {vp['width']}px: Performance result scrolls into view", await P.p.evaluate("document.querySelector('#perfOut').getBoundingClientRect().top < innerHeight"))
        await P.p.goto(BASE + "#/ps5/storage"); await P.p.wait_for_timeout(300)
        inside = True
        for total, target in ((610, 600), (667, 600), (1890, 60)):
            await P.p.fill("#ps5StTotal", str(total)); await P.p.fill("#ps5StValue", "300"); await P.p.fill("#ps5StTarget", str(target)); await P.p.click("#ps5StForm button[type=submit]"); await P.p.wait_for_timeout(250)
            box = await P.p.evaluate("(() => { const l = document.querySelector('.ps5-sbar-target span').getBoundingClientRect(), c = document.querySelector('#ps5StOut .result-block').getBoundingClientRect(); return [l.left >= c.left - 1, l.right <= c.right + 1, document.documentElement.scrollWidth <= innerWidth + 1]; })()")
            inside = inside and all(box)
        check(f"mobile {vp['width']}px: storage bar and target label stay on screen", inside)
        await P.p.goto(BASE + "#/"); await P.p.wait_for_timeout(200)
        await P.p.click("#navToggle")
        check(f"mobile {vp['width']}px: site menu still opens", await P.p.evaluate("document.querySelector('#mainNav').classList.contains('open')"))
        no_errors(f"mobile {vp['width']}", P); await P.ctx.close()
    P = await open_page(b, "ult", "#/ps5")
    for t in ("overview", "performance", "controller", "display"):
        await P.p.goto(BASE + "#/ps5/" + t); await P.p.wait_for_timeout(300)
        await P.p.screenshot(path=str(OUT / f"desktop-{t}.png"))
    await P.ctx.close()


async def main():
    only = sys.argv[1:]
    async with async_playwright() as pw:
        b = await pw.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
        for fn in (t_access, t_controller, t_network, t_storage, t_display, t_performance, t_full_rest, t_sweep, t_security, t_regression, t_mobile):
            if only and fn.__name__ not in only: continue
            try:
                await fn(b)
            except Exception as e:
                check(fn.__name__ + " crashed", False, repr(e))
        await b.close()
    fails = [r for r in RESULTS if not r["ok"]]
    (OUT / "e2e-results.json").write_text(json.dumps({"when": time.strftime("%Y-%m-%d %H:%M"), "passed": len(RESULTS) - len(fails), "failed": len(fails), "results": RESULTS}, indent=1))
    print(f"\n{len(RESULTS) - len(fails)}/{len(RESULTS)} passed")
    sys.exit(1 if fails else 0)


asyncio.run(main())
