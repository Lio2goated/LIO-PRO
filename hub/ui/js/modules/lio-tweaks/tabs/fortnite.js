import { h } from "../../../core/dom.js";
import { act, windowsOnlyBadge, levelIcon } from "../../../core/ui.js";
import { engineState, gateView } from "./engine-gate.js";
import { authMessage } from "../../../core/auth-messages.js";

const LT = () => globalThis.LT || {};
export const freeGuides = () => (LT().GUIDES || []).filter((g) => g && g.id && Array.isArray(g.steps));
export const guideCats = () => (LT().GUIDE_CATS || []).filter((c) => c.id !== "pro");
export const proCatalog = () => LT().PRO_CATALOG || [];
let proCache = null;   // Pro guides from the database, kept while the hub is open

export function guideView(g, back) {
  return h("article", { class: "card guide", "data-guide": g.id },
    h("button", { class: "btn small ghost", type: "button", "data-test": "guide-back", onclick: back }, "← All guides"),
    h("h2", { text: g.title }),
    g.intro && h("p", { class: "lead", text: g.intro }),
    h("ol", { class: "steps" }, (g.steps || []).map(([t, d]) => h("li", {}, h("strong", { text: t }), h("p", { text: d })))),
    g.tip && h("p", { class: "notice" }, h("strong", { text: "Tip: " }), g.tip));
}

export default {
  id: "fortnite",
  label: "Fortnite & guides",
  render(el, ctx) {
    const site = (path) => () => ctx.openLioLink(ctx.env.siteUrl + "/" + path).catch((e) => ctx.toast(e.message, "err"));
    const onPc = h("div", { class: "card" });
    const guides = h("div", {});
    el.append(onPc, guides);

    // ---------- Fortnite on this PC (engine, Windows only) ----------
    const drawPc = async () => {
      const title = h("h2", { class: "card-title" }, "Fortnite on this PC ", windowsOnlyBadge());
      const s = await engineState(ctx);
      const webBtn = h("button", { class: "btn ghost", type: "button", "data-test": "fn-website", onclick: site("#/fortnite") }, "Fortnite Optimizer on the website");
      if (s.state !== "ready") {
        onPc.replaceChildren(title, h("p", { class: "small muted", text: "Reads Fortnite's own settings file (frame cap, V-Sync, rendering mode, graphics) and can apply the Lio Tweaks Fortnite settings." }),
          gateView(ctx, s, drawPc), h("p", { class: "small muted", text: "On any device, the website's Fortnite Optimizer recommends settings for your hardware:" }), h("div", { class: "btn-row" }, webBtn));
        return;
      }
      const out = h("div", {});
      const note = h("p", { class: "msg", role: "alert", "data-test": "fn-msg" });
      const show = () => {
        const items = (ctx.state.full?.fps || []).filter((f) => /fortnite/i.test(`${f.area} ${f.text}`));
        out.replaceChildren(ctx.state.full
          ? (items.length ? h("ul", { class: "recs", "data-test": "fn-items" }, items.map((f) => h("li", { class: "rec" }, levelIcon(f.level === "warn" ? "warn" : f.level === "ok" ? "ok" : "info"), h("p", { text: f.text }))))
            : h("p", { class: "muted", "data-test": "fn-none", text: "No Fortnite settings file was found for this Windows account (Fortnite may not be installed, or hasn't been started yet)." }))
          : h("p", { class: "muted", text: "Check reads Fortnite's settings file. Nothing is changed." }));
      };
      const check = h("button", { class: "btn", type: "button", "data-test": "fn-check" }, "Check my Fortnite settings");
      check.addEventListener("click", () => act(check, "Checking…", note, async () => { ctx.state.full = await ctx.bridge.engineRun("health"); show(); }));
      const apply = h("button", { class: "btn ghost", type: "button", "data-test": "fn-apply", onclick: () => { ctx.state.preselect = ["fortnite-settings", "fortnite-gpu"]; ctx.state.scan = null; ctx.show("optimizer"); } }, "Apply Lio Tweaks Fortnite settings…");
      show();
      onPc.replaceChildren(title, out, h("div", { class: "btn-row" }, check, apply, webBtn), note);
    };
    drawPc().catch((e) => onPc.append(h("p", { class: "msg err", text: e.message })));

    // ---------- Guides ----------
    let cat = "fortnite";
    const drawGuides = () => {
      if (ctx.state.guide) { guides.replaceChildren(guideView(ctx.state.guide, () => { ctx.state.guide = null; drawGuides(); })); guides.scrollIntoView?.({ block: "start" }); return; }
      const a = ctx.account.snapshot();
      const chips = h("div", { class: "chips", role: "group", "aria-label": "Guide categories" }, guideCats().map((c) => h("button", {
        class: "chip", type: "button", "aria-pressed": String(c.id === cat), "data-cat": c.id, onclick: () => { cat = c.id; drawGuides(); } }, c.name)));
      const list = freeGuides().filter((g) => g.cat === cat);
      const proNote = h("p", { class: "msg", role: "alert", "data-test": "pro-msg" });
      const proList = h("div", { class: "grid", "data-test": "pro-guides" }, proCatalog().map((p) => {
        const btn = h("button", { class: "card tile", type: "button", "data-pro-guide": p.id },
          h("div", { class: "tile-top" }, h("h3", { text: p.title }), h("span", { class: `badge ${a.pro ? "badge-ready" : "badge-planned"}`, text: a.pro ? "Unlocked" : "Pro" })), h("p", { text: p.summary }));
        btn.addEventListener("click", async () => {
          if (!a.pro) { (a.status === "signed-in" ? site("#/pro") : () => ctx.show("account"))(); return; }
          await act(btn, "Loading…", proNote, async () => {
            try { proCache = proCache || await ctx.account.proGuides(); }
            catch (e) { throw new Error(authMessage(e, ctx.env)); }
            const g = proCache.find((x) => x.id === p.id);
            if (!g) throw new Error("This Pro guide isn't available for your account. Try Refresh membership on the Account tab.");
            ctx.state.guide = { id: g.id, title: g.title, intro: g.body?.intro, steps: g.body?.steps || [], tip: g.body?.tip };
            drawGuides();
          });
        });
        return btn;
      }));
      guides.replaceChildren(
        h("div", { class: "card" },
          h("h2", { class: "card-title", text: "Free guides" }), chips,
          h("div", { class: "grid", "data-test": "free-guides" }, list.map((g) => h("button", { class: "card tile", type: "button", "data-free-guide": g.id, onclick: () => { ctx.state.guide = g; drawGuides(); } },
            h("div", { class: "tile-top" }, h("h3", { text: g.title }), g.mins ? h("span", { class: "small muted", text: `${g.mins} min` }) : null), h("p", { text: g.summary }))))),
        h("div", { class: "card" },
          h("h2", { class: "card-title", text: "Pro guides" }),
          h("p", { class: "small muted", text: a.pro ? "Included with your Pro membership." : a.status === "signed-in" ? "Included with Lio Tweaks Pro. Click one to see Pro." : "Sign in with a Pro account to read these." }),
          proList, proNote));
    };
    drawGuides();
    const off = ctx.account.subscribe(() => { proCache = null; drawGuides(); });
    return off;
  },
};
