#!/usr/bin/env python3
"""Runs the existing Fortnite, PC and System tools on the old branch (port 8766)
and on ps5-test (port 8765) with identical inputs, and compares the results HTML."""
import asyncio, re, sys, json, pathlib
from playwright.async_api import async_playwright
FAKE = (pathlib.Path(__file__).parent / "fake-supabase.js").read_text()
TOOLS = {"fortnite": ("#fnForm", "#fnResults"), "pc": ("#pcForm", "#pcResults"), "controller": ("#ctForm", "#ctResults"), "kbm": ("#kmForm", "#kmResults"), "ps5": ("#psForm", "#psResults")}

async def run(b, base, tool, form, out, plan):
    ctx = await b.new_context(); await ctx.add_init_script("window.__FAKE={user:null}")
    await ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE, headers={"content-type": "application/javascript"}))
    await ctx.route(re.compile(r"https://fonts.*"), lambda r: r.abort())
    p = await ctx.new_page(); await p.goto(base + "#/" + tool); await p.wait_for_timeout(500)
    results = []
    for step in plan:
        for sel, kind, val in step:
            await p.evaluate("([s, v]) => { const e = document.querySelector(s); e.value = v; e.dispatchEvent(new Event('input', {bubbles: true})); e.dispatchEvent(new Event('change', {bubbles: true})); }", [sel, val])
        await p.evaluate("(f) => document.querySelector(f).requestSubmit()", form); await p.wait_for_timeout(120)
        html = await p.locator(out).inner_html()
        results.append(re.sub(r"\s+", " ", html))
    await ctx.close(); return results

async def plan_for(b, base, tool, form):
    ctx = await b.new_context(); await ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(status=200, body=FAKE, headers={"content-type": "application/javascript"}))
    await ctx.route(re.compile(r"https://fonts.*"), lambda r: r.abort())
    p = await ctx.new_page(); await p.goto(base + "#/" + tool); await p.wait_for_timeout(500)
    fields = await p.evaluate(f"""Array.from(document.querySelectorAll('{form} select, {form} input')).filter(e => e.id && e.type !== 'checkbox' && e.type !== 'range').map(e => ({{id: e.id, tag: e.tagName, type: e.type, opts: e.tagName === 'SELECT' ? Array.from(e.options).map(o => o.value) : null}}))""")
    await ctx.close()
    texts = [(f"#{f['id']}", "fill", {"fnCpu": "Ryzen 5 5600", "fnGpu": "RTX 3060", "pcCpu": "Intel i5-12400F", "pcGpu": "GTX 1660 Super"}.get(f["id"], "16")) for f in fields if f["tag"] == "INPUT"]
    plan = [texts]
    for f in fields:
        if f["opts"]:
            for v in f["opts"]: plan.append(texts + [(f"#{f['id']}", "select", v)])
    return plan

async def main():
    async with async_playwright() as pw:
        b = await pw.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--no-sandbox"])
        ok_all = True
        for tool, (form, out) in TOOLS.items():
            plan = await plan_for(b, "http://localhost:8766/", tool, form)
            old = await run(b, "http://localhost:8766/", tool, form, out, plan)
            new = await run(b, "http://localhost:8765/", tool, form, out, plan)
            # The PS5 checklist had 3 deliberate wording fixes - undo them, then everything else must match
            EDITS = [("Off — no extra trigger resistance", "Off — faster trigger pulls"),
                     ("— it usually reduces the TV&#39;s own input delay.", "to cut input delay."),
                     ("— it usually reduces the TV's own input delay.", "to cut input delay."),
                     ("Ethernet is often the biggest fix", "Ethernet is the biggest fix")]
            if tool == "ps5":
                for a, b2 in EDITS: new = [x.replace(a, b2) for x in new]
            same = old == new
            ok_all &= same
            print(f"{'SAME' if same else 'DIFFERENT'}  {tool}: {len(plan)} input combinations compared")
            if not same:
                i = next(i for i in range(len(old)) if old[i] != new[i]); print("   first difference at", i, old[i][:200], "|", new[i][:200])
        await b.close()
        sys.exit(0 if ok_all else 1)
asyncio.run(main())
