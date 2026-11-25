#!/usr/bin/env python3
"""Store v2 + Lio Aim Optimizer + Lio Controller Optimizer + Lio Macro Studio, in headless Chrome.
Same local harness as the PS5 tests (real site, fake Supabase, simulated controller):
  node --import ./packs-src/tests/ps5/register.mjs packs-src/tests/ps5/harness.mjs 8765 &
  python3 packs-src/tests/store/e2e_store.py
"""
import asyncio, json, pathlib, re, sys
from playwright.async_api import async_playwright

BASE = "http://localhost:8765/"
ROOT = pathlib.Path(__file__).resolve().parents[3]
OUT = pathlib.Path(__file__).parent / "results"; OUT.mkdir(exist_ok=True)
FAKE_SB = (ROOT / "packs-src/tests/ps5/fake-supabase.js").read_text()
FAKE_PAD = (ROOT / "packs-src/tests/ps5/fake-gamepad.js").read_text()
PRODUCTS = json.loads((ROOT / "public/products.json").read_text())
RESULTS = []


def check(name, ok, detail=""):
    RESULTS.append({"name": name, "ok": bool(ok), "detail": str(detail)[:300]})
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f"  -> {detail}"))


async def open_page(b, path, user=None, viewport=None, purchases=None):
    ctx = await b.new_context(viewport=viewport or {"width": 1280, "height": 900}, is_mobile=bool(viewport and viewport["width"] < 600), has_touch=bool(viewport and viewport["width"] < 600))
    await ctx.grant_permissions(["clipboard-read", "clipboard-write"], origin=BASE.rstrip("/"))
    await ctx.add_init_script(f"window.__FAKE = {json.dumps({'user': user, 'ps5Table': False})};")
    if purchases is not None:   # give the fake user other purchases
        await ctx.add_init_script(f"window.__FAKE_PURCHASES = {json.dumps(purchases)};")
    await ctx.add_init_script(FAKE_PAD)
    await ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE_SB.replace("purchases: [] },\n    pro", "purchases: (window.__FAKE_PURCHASES || []) },\n    pro") if purchases is not None else FAKE_SB, headers={"content-type": "application/javascript"}))
    await ctx.route(re.compile(r"https://fonts\.(googleapis|gstatic)\.com/.*"), lambda r: r.abort())
    nav = []
    await ctx.route("https://buy.stripe.com/**", lambda r: (nav.append(r.request.url), asyncio.ensure_future(r.fulfill(status=200, body="stub")))[1])
    p = await ctx.new_page()
    errs = []
    p.on("pageerror", lambda e: errs.append("pageerror: " + str(e)))
    p.on("console", lambda m: m.type == "error" and not re.search(r"Failed to load resource|net::ERR|ERR_FAILED|Couldn't load purchases", m.text) and errs.append("console: " + m.text))
    p.on("dialog", lambda d: asyncio.ensure_future(d.accept()))
    await p.goto(BASE + path)
    await p.wait_for_function("window.LT && LT.state.authReady === true", timeout=10000)
    if user: await p.wait_for_function("LT.store && LT.store.loaded", timeout=8000)
    await p.wait_for_timeout(300)
    return ctx, p, errs, nav


async def main():
    async with async_playwright() as pw:
        b = await pw.chromium.launch(executable_path="/usr/bin/google-chrome", headless=True)

        # ---------------- store ----------------
        ctx, p, errs, nav = await open_page(b, "#/store")
        await p.wait_for_selector("#storeGrid .prod-card")
        names = await p.locator("#storeGrid .prod-card h3").all_inner_texts()
        check("store lists the 10 products", len(names) == 10 and "Controller Macro Elite Edition" in names and "Input Delay Pack" not in names, names)
        prices = dict(await p.locator("#storeGrid .prod-card").evaluate_all("cs => cs.map(c => [c.querySelector('h3').textContent, c.querySelector('.prod-price').textContent])"))
        check("prices shown as proposed", prices["Lio Ultimate Tweaks"].startswith("$34.99") and "proposed" in prices["Ultimate Bundle"] and "Price not set" in prices["Controller Macro Elite Edition"], prices)
        check("no crossed-out 'original' prices (no real discounts configured)", await p.locator("#storeGrid .prod-price s").count() == 0)
        check("no Buy buttons while checkout isn't set up", await p.locator('#storeGrid [data-act="buy"]').count() == 0)
        dis = await p.locator('#storeGrid [data-act="soon"]').evaluate_all("bs => bs.map(b => b.disabled && b.textContent)")
        check("every product shows a disabled status button", len(dis) == 10 and all(dis), dis)
        check("in-development products are labelled", await p.locator('[data-product="xbox"] .prod-status.dev').count() == 1 and await p.locator('[data-product="macro-elite"] .prod-status.dev').count() == 1)
        for k, n in (("controller", 2), ("macros", 2), ("console", 2), ("pc", 3), ("bundle", 1)):
            await p.click(f'[data-cat="{k}"]')
            check(f"category {k}: {n} products", await p.locator("#storeGrid .prod-card").count() == n, await p.locator("#storeGrid .prod-card h3").all_inner_texts())
        await p.click('[data-cat="all"]')
        comp = await p.locator("#storeCompare").inner_text()
        check("comparison: single vs Ultimate Tweaks vs Bundle vs Pro", all(s in comp for s in ("Single products", "Lio Ultimate Tweaks", "Ultimate Bundle", "Lio Tweaks Pro", "Keep forever", "Ends when you cancel")), comp[:200])
        await p.screenshot(path=str(OUT / "1-store.png"), full_page=True)
        for prod in [x for x in PRODUCTS if x["status"] != "retired"]:
            await p.goto(BASE + f"#/store/{prod['slug']}"); await p.wait_for_selector("#storeDetail .prod-hero")
            t = await p.locator("#storeDetail").inner_text()
            ok = prod["name"] in t and all(f[:30] in t for f in prod["features"]) and all(c[:30] in t for c in prod["compat"]) and "Testing status" in t
            check(f"details page: {prod['name']} (description, features, compatibility, testing status)", ok, t[:150])
        await p.goto(BASE + "#/store/lio-fps-boost"); await p.wait_for_selector("#storeDetail .prod-hero")
        await p.screenshot(path=str(OUT / "2-product.png"), full_page=True)
        await p.goto(BASE + "#/store/not-a-product"); await p.wait_for_timeout(300)
        check("unknown product link falls back to the store", await p.locator("#storeList:not(.hidden) #storeGrid .prod-card").count() == 10)
        check("store: no JavaScript errors", not errs, errs)
        await ctx.close()

        # previous buyers + Pro
        ctx, p, errs, nav = await open_page(b, "#/store", user="pro")
        await p.wait_for_selector('#storeGrid [data-product="aim"] .badge.owned')
        check("Pro: every product shows Included with Pro", await p.locator("#storeGrid .badge.owned").count() == 10)
        await p.goto(BASE + "#/dashboard"); await p.wait_for_timeout(600)
        dash = await p.locator("#dashDownloads").inner_text()
        check("Pro dashboard: 4 Windows downloads + Aim Optimizer, Controller Optimizer, Macro Studio, PlayStation", await p.locator('#dashDownloads [data-act="download"]').count() == 4 and all(s in dash for s in ("Lio Aim Optimizer", "Lio Macro Studio", "PlayStation Optimization")), dash[:300])
        await ctx.close()
        ctx, p, errs, nav = await open_page(b, "#/store", user="fps")
        await p.wait_for_selector('#storeGrid [data-product="fps"] [data-act="download"]')
        check("previous FPS Boost Pack buyer owns Lio FPS Boost (and nothing else)", await p.locator("#storeGrid .badge.owned").count() == 1)
        check("FPS buyer: not unlocked for the Aim Optimizer full version", not await p.evaluate("LT.store.has('aim')"))
        await ctx.close()

        # ---------------- Lio Aim Optimizer ----------------
        ctx, p, errs, nav = await open_page(b, "#/aim")
        await p.wait_for_selector("#aimRoot .ps5-tabs")
        check("aim: free preview labelled honestly", "Free preview" in await p.locator("#aimRoot .notice").inner_text() and "can't change settings inside games" in await p.locator("#aimRoot .notice").inner_text())
        check("aim: no controller -> clear message", "no controller" in (await p.locator("#aimStatus").inner_text()).lower())
        await p.evaluate("__pad.connect()"); await p.wait_for_timeout(300)
        dev = await p.locator("#aimDev").inner_text()
        check("aim: detects the controller and what it supports", "PlayStation controller" in dev and "Standard" in dev and "Supported in this browser" in dev, dev)
        await p.click('[data-aimtab="calibrate"]')
        await p.evaluate("__pad.set({axes:[0.06,-0.03,0.11,0.02]})")
        await p.click("#aimDrift"); await p.wait_for_selector("#aimCalRes table", timeout=6000); await p.wait_for_timeout(200)
        cal = await p.locator("#aimCalRes").inner_text()
        check("aim: drift measured from the controller (6.7% left, 11.2% right)", "Left stick resting drift\t7%" in cal and "11%" in cal, cal)
        check("aim: recommends the smallest safe deadzone", "Left 9% · Right 14%" in cal, cal)
        await p.click("#aimApplyCal")
        st = await p.evaluate("[LT.aim.current.left.inner, LT.aim.current.right.inner]")
        check("aim: 'Use these deadzones' updates the profile", st == [0.09, 0.14], st)
        await p.evaluate("__pad.set({axes:[0,0,0,0]})")
        await p.click('[data-aimtab="sticks"]'); await p.wait_for_selector("#aimCv_right")
        await p.evaluate("__pad.set({axes:[0,0,0.5,0]})"); await p.wait_for_timeout(200)
        await p.locator("#aimCt_right").select_option("dynamic")
        await p.locator("#aimIn_right").fill("20"); await p.locator("#aimIn_right").dispatch_event("input")
        check("aim: deadzone slider updates the profile", await p.evaluate("LT.aim.current.right.inner") == 0.2)
        maths = await p.evaluate("[LT.pad.process(0.1,0,{inner:0.2,outer:0.95,curve:{type:'linear'}}).mag, Math.round(LT.pad.process(0.575,0,{inner:0.2,outer:0.95,curve:{type:'linear'}}).mag*100), Math.round(LT.pad.process(0.575,0,{inner:0.2,outer:0.95,curve:{type:'exponential',exponent:2}}).mag*100), LT.pad.process(1,0,{inner:0.2,outer:0.95,curve:{type:'dynamic',exponent:2}}).mag]")
        check("aim: deadzone/curve maths (inside deadzone 0, halfway 50%, exponential 25%, edge 100%)", maths == [0, 50, 25, 1], maths)
        await p.screenshot(path=str(OUT / "3-aim-curves.png"), full_page=True)
        await p.click('[data-aimtab="sens"]'); await p.locator("#aimLook").fill("8"); await p.locator("#aimLook").dispatch_event("input")
        await p.click('[data-aimtab="use"]')
        use = await p.locator("#aimUse").inner_text()
        check("aim: 'Use in game' lists the Fortnite values", "Right Stick Deadzone\t20%" in use and "Look Sensitivity\t8" in use and "Look Input Curve\tExponential" in use, use)
        await p.click('[data-aimtab="profiles"]'); await p.fill("#aimName", "Comp"); await p.click("#aimSave")
        check("aim: profile saved", "Saved" in await p.locator("#aimMsg").inner_text() and await p.evaluate("LT.aim.load().length") == 1)
        await p.click("#aimNew"); await p.fill("#aimName", "Second"); await p.click("#aimSave")
        check("aim: free preview limited to 1 saved profile", "free preview saves 1" in (await p.locator("#aimMsg").inner_text()).lower())
        check("aim: import/export locked in the free preview", await p.locator("#aimExport").is_disabled())
        await p.locator('#aimList [data-aim="load"]').first.click()
        check("aim: load restores the saved profile", await p.evaluate("LT.aim.current.name") == "Comp" and await p.evaluate("LT.aim.current.right.inner") == 0.2)
        await p.locator('#aimList [data-aim="del"]').first.click(); await p.wait_for_timeout(200)
        check("aim: delete removes it", await p.evaluate("LT.aim.load().length") == 0)
        imp = await p.evaluate("""[LT.aim.importText('nope').ok, LT.aim.importText(JSON.stringify({format:'other'})).ok,
            LT.aim.importText(JSON.stringify({format:'lio-aim-profiles', profiles:[{name:'<img src=x onerror=alert(1)>', left:{inner:9}, right:{inner:-1}, sens:{look:99}}]})).ok]""")
        clean = await p.evaluate("LT.aim.load()[0]")
        check("aim: import rejects bad files and clamps values", imp == [False, False, True] and clean["left"]["inner"] == 0.5 and clean["right"]["inner"] == 0 and clean["sens"]["look"] == 10, clean)
        await p.click('[data-aimtab="profiles"]'); await p.wait_for_timeout(200)
        check("aim: imported names are shown as text, never run as HTML", await p.locator("#aimList img").count() == 0 and "<img" in await p.locator("#aimList").inner_text())
        check("aim: no JavaScript errors", not errs, errs)
        await ctx.close()
        ctx, p, errs, nav = await open_page(b, "#/aim", user="pro")
        await p.wait_for_selector("#aimRoot .notice")
        check("aim: Pro gets the full version (import/export on)", "Full version" in await p.locator("#aimRoot .notice").inner_text())
        await p.click('[data-aimtab="profiles"]'); await p.click("#aimExport")
        exp = json.loads(await p.locator("#aimExportBox").input_value())
        check("aim full: export produces a Lio file", exp["format"] == "lio-aim-profiles")
        await ctx.close()

        # ---------------- Lio Controller Optimizer ----------------
        ctx, p, errs, nav = await open_page(b, "#/controller-optimizer")
        await p.evaluate("__pad.connect(); __pad.set({axes:[0.02,0,0.14,0.05]})"); await p.wait_for_timeout(200)
        await p.click("#coDrift"); await p.wait_for_selector("#coDriftRes table", timeout=6000)
        d = await p.locator("#coDriftRes").inner_text()
        check("controller: drift verdicts (left none, right strong)", "no drift" in d.lower() and "strong drift" in d.lower(), d)
        check("controller free: recommendations locked", "full version" in (await p.locator("#coReco").inner_text()).lower() and await p.locator("#coVib").is_disabled())
        for i in (0, 1, 2, 12):
            await p.evaluate(f"__pad.set({{buttons:{{{i}:1}}}})"); await p.wait_for_timeout(80); await p.evaluate(f"__pad.set({{buttons:{{{i}:0}}}})")
        await p.wait_for_timeout(150)
        check("controller: button test lights up pressed buttons", await p.locator("#coBtns .co-btn.on").count() == 4 and "4 of 17" in await p.locator("#coBtnCount").inner_text())
        check("controller: no JavaScript errors", not errs, errs)
        await ctx.close()
        ctx, p, errs, nav = await open_page(b, "#/controller-optimizer", user="pro")
        await p.evaluate("__pad.connect(); __pad.set({axes:[0.02,0,0.14,0.05], buttons:{6:1, 7:0.8}})"); await p.wait_for_timeout(300)
        trig = await p.locator("#coTrigRes").inner_text()
        check("controller full: trigger range read", "L2 100%, R2 80%" in trig and "may be worn" in trig, trig)
        await p.click("#coVib"); await p.wait_for_timeout(200)
        check("controller full: vibration test sends a real rumble request", await p.evaluate("__pad.state.rumbles") == 1 and "Sent" in await p.locator("#coVibMsg").inner_text())
        await p.click("#coDrift"); await p.wait_for_selector("#coReco table", timeout=6000)
        reco = await p.locator("#coReco").inner_text()
        check("controller full: recommended deadzones and repair note", "Right stick deadzone\t17%" in reco and "repair" in reco, reco)
        await p.screenshot(path=str(OUT / "4-controller.png"), full_page=True)
        await ctx.close()

        # ---------------- Lio Macro Studio ----------------
        ctx, p, errs, nav = await open_page(b, "#/macros")
        await p.wait_for_selector("#mcRoot .notice")
        n = await p.locator("#mcRoot .notice").inner_text()
        check("macros: says the website never runs macros, and the safety rules", "never runs macros" in n and "no mouse automation" in n)
        v = await p.evaluate("""[
          LT.macros.validate({name:'a',category:'productivity',trigger:{type:'keys',combo:'Ctrl+Alt+K'},steps:[{type:'keys',combo:'Ctrl+C'}]},[]).length,
          LT.macros.validate({name:'a',category:'productivity',trigger:{type:'keys',combo:'K'},steps:[{type:'keys',combo:'Ctrl+C'}]},[])[0],
          LT.macros.validate({name:'a',category:'productivity',trigger:{type:'keys',combo:'Ctrl+Alt+K'},steps:[{type:'keys',combo:'W'},{type:'keys',combo:'Space'}]},[]).length,
          LT.macros.validate({name:'a',category:'productivity',trigger:{type:'keys',combo:'Ctrl+Alt+K'},steps:[{type:'keys',combo:'Shift+W'}]},[]).length,
          LT.macros.validate({name:'a',category:'productivity',trigger:{type:'pad',buttons:[7]},steps:[{type:'keys',combo:'Ctrl+C'}]},[]).length,
          LT.macros.validate({name:'a',category:'productivity',trigger:{type:'keys',combo:'Ctrl+Alt+K'},steps:[{type:'wait',ms:10}]},[]).length,
          LT.macros.validate({name:'a',category:'gaming',trigger:{type:'keys',combo:'Ctrl+Alt+K'},steps:[{type:'keys',combo:'Enter'}]},[]).length]""")
        check("macros: rules (valid ok; bare key trigger, W/Space combos, Shift+W, 1-button pad trigger, 10 ms waits and non-allowed types all refused)", v[0] == 0 and "Ctrl, Alt or Win" in v[1] and v[2] == 2 and v[3] == 1 and v[4] == 1 and v[5] == 1 and v[6] == 1, v)
        await p.locator("#mcTpl").select_option("2"); await p.wait_for_selector("#mcSave")
        await p.click("#mcSave"); await p.wait_for_selector("#mcList .mc-item")
        check("macros: template creates a macro (off until switched on)", await p.locator("#mcList .mc-item").count() == 1 and not await p.locator('[data-mc="toggle"]').first.is_checked())
        await p.locator('[data-mc="toggle"]').first.check()
        check("macros: valid macro can be switched on", await p.evaluate("LT.macros.load().macros[0].enabled") is True)
        await p.click("#mcNew"); await p.fill("#mcName", "Bad")
        await p.fill("#mcCombo", "Ctrl+Alt+Q"); await p.locator("#mcCombo").dispatch_event("input")
        await p.locator('#mcSteps [data-f="combo"]').fill("W"); await p.locator('#mcSteps [data-f="combo"]').dispatch_event("input")
        errs_txt = await p.locator("#mcErrs").inner_text()
        check("macros: editor shows why a step isn't allowed", "game keys" in errs_txt, errs_txt)
        await p.click("#mcSave")
        check("macros: invalid macro can't be saved", await p.locator("#mcErrs li").count() >= 1 and await p.evaluate("LT.macros.load().macros.length") == 1)
        await p.locator('#mcSteps [data-f="type"]').select_option("text")
        await p.locator('#mcSteps [data-f="text"]').fill("Hello"); await p.locator('#mcSteps [data-f="text"]').dispatch_event("input")
        await p.locator('#mcSteps').evaluate("e => 0")
        await p.click("#mcAddStep"); await p.locator('#mcSteps [data-si="1"] [data-f="combo"]').fill("Enter"); await p.locator('#mcSteps [data-si="1"] [data-f="combo"]').dispatch_event("input")
        await p.click("#mcSave"); await p.wait_for_selector("#mcList")
        check("macros: multi-step text + Enter macro saved", await p.evaluate("LT.macros.load().macros.length") == 2)
        await p.locator('#mcList [data-mc="test"]').nth(1).click(); await p.wait_for_selector("#mcStop")
        await p.keyboard.press("Control+Alt+KeyQ"); await p.wait_for_timeout(300)
        log = await p.locator("#mcLog").inner_text()
        check("macros: test preview runs on the real shortcut and only simulates steps", "Trigger detected: Ctrl + Alt + Q" in log and "Would type “Hello”" in log and "preview only" in log, log)
        await p.click("#mcStop")
        await p.locator('#mcList [data-mc="dup"]').first.click(); await p.wait_for_timeout(200)
        check("macros: duplicate (third macro, free limit reached)", await p.evaluate("LT.macros.load().macros.length") == 3)
        await p.click("#mcNew")
        check("macros: free preview limited to 3 macros", "holds 3 macros" in await p.locator("#mcMsg").inner_text())
        await p.locator('#mcList [data-mc="del"]').last.click(); await p.wait_for_timeout(200)
        check("macros: delete", await p.evaluate("LT.macros.load().macros.length") == 2)
        await p.screenshot(path=str(OUT / "5-macros.png"), full_page=True)
        await p.click('[data-mctab="remaps"]')
        await p.fill("#rmFrom", "CapsLock"); await p.fill("#rmTo", "Escape"); await p.click("#rmAdd")
        await p.click('[name="rmKind"][value="pad"]'); await p.locator("#rmFrom").select_option("0"); await p.locator("#rmTo").select_option("1"); await p.click("#rmAdd")
        how = await p.locator("#rmHow").inner_text()
        check("macros: key and controller remaps with official setup steps", "CapsLock → Escape" in how and "Custom Button Assignments: A / Cross → B / Circle" in how and "Button mapping" in how, how)
        await p.click('[data-mctab="devices"]'); await p.keyboard.press("KeyA"); await p.evaluate("__pad.connect()"); await p.wait_for_timeout(300)
        devs = await p.locator("#mcDev").inner_text()
        check("macros: detects keyboard and controller", "Detected (last key: a)" in devs and "PlayStation controller" in devs, devs)
        await p.click('[data-mctab="profiles"]')
        check("macros: import/export locked in free preview", await p.locator("#mcExport").is_disabled())
        where = await p.locator("#mcWhere").inner_text()
        check("macros: shows honestly where each macro can run", "Lio Tweaks Control Center" in where and "consoles don't allow system-wide macros" in where, where[:200])
        imp = await p.evaluate("""(() => { const r = LT.macros.importText(JSON.stringify({format:'lio-macro-studio', profile:{name:'x', macros:[{name:'evil', category:'productivity', enabled:true, trigger:{type:'keys',combo:'W'}, steps:[{type:'keys',combo:'W'}]}], remaps:[{kind:'key',from:'A',to:'A'}]}})); return [r.ok, r.profile.macros[0].enabled, r.disabled, r.profile.remaps.length]; })()""")
        check("macros: imported macros that break the rules are switched off; bad remaps dropped", imp == [True, False, 1, 0], imp)
        check("macros: no JavaScript errors", not errs, errs)
        await ctx.close()
        ctx, p, errs, nav = await open_page(b, "#/macros", user="pro")
        await p.click('[data-mctab="profiles"]'); await p.click("#mcExport")
        check("macros full: export works for Pro", json.loads(await p.locator("#mcOut").input_value())["format"] == "lio-macro-studio")
        await ctx.close()

        # ---------------- phones ----------------
        for path in ("#/store", "#/store/ultimate-bundle", "#/aim", "#/controller-optimizer", "#/macros"):
            ctx, p, errs, nav = await open_page(b, path, viewport={"width": 360, "height": 800})
            await p.wait_for_timeout(500)
            ok = await p.evaluate("document.documentElement.scrollWidth <= window.innerWidth + 1")
            check(f"360px {path}: no sideways scrolling, no errors", ok and not errs, errs)
            if path == "#/store": await p.screenshot(path=str(OUT / "6-store-mobile.png"), full_page=True)
            await ctx.close()
        await b.close()
    (OUT / "e2e-results.json").write_text(json.dumps(RESULTS, indent=1))
    passed = sum(r["ok"] for r in RESULTS)
    print(f"\n{passed}/{len(RESULTS)} passed")
    sys.exit(0 if passed == len(RESULTS) else 1)

asyncio.run(main())
