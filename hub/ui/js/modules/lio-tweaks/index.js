// Lio Tweaks section: account, Pro, PC analysis, FPS recommendations, the Windows Optimizer,
// Fortnite settings and guides, and links to the website. One file per tab (tabs/).
import { h } from "../../core/dom.js";
import { ICONS } from "../../core/icons.js";
import { pageHeader } from "../common.js";
import { windowsOnlyBadge } from "../../core/ui.js";
import overview from "./tabs/overview.js";
import account from "./tabs/account.js";
import analysis from "./tabs/analysis.js";
import recommendations from "./tabs/recommendations.js";
import optimizer from "./tabs/optimizer.js";
import fortnite from "./tabs/fortnite.js";
import website from "./tabs/website.js";

export const TABS = [overview, account, analysis, recommendations, optimizer, fortnite, website];

// Results shared between tabs while the hub is open (never saved to disk)
export const state = { signingIn: false, tab: "overview", analysis: null, full: null, scan: null, preselect: null, guide: null };

export default {
  id: "lio-tweaks",
  name: "Lio Tweaks",
  group: "main",
  order: 10,
  icon: ICONS.tweaks,
  status: "ready",
  summary: "Your Lio Tweaks account and Pro, PC analysis, FPS recommendations, the Windows Optimizer, Fortnite settings and guides.",
  features: ["account", "analyzer", "optimizer", "guides"],
  mount(el, ctx) {
    const tabBar = h("div", { class: "tabs", role: "tablist", "aria-label": "Lio Tweaks" });
    const panel = h("section", { class: "tab-panel", role: "tabpanel", tabindex: "-1" });
    let cleanup = null;

    const show = (id, focus = false) => {
      const tab = TABS.find((t) => t.id === id) || TABS[0];
      state.tab = tab.id;
      for (const b of tabBar.children) {
        const on = b.dataset.tab === tab.id;
        b.setAttribute("aria-selected", String(on)); b.tabIndex = on ? 0 : -1;
        if (on && focus) b.focus();
      }
      if (typeof cleanup === "function") cleanup();
      panel.replaceChildren();
      panel.setAttribute("aria-labelledby", `tab-${tab.id}`);
      cleanup = tab.render(panel, { ...ctx, state, show });
    };

    TABS.forEach((t) => tabBar.append(h("button", {
      class: "tab", type: "button", role: "tab", id: `tab-${t.id}`, "data-tab": t.id, "aria-selected": "false",
      onclick: () => show(t.id),
      onkeydown: (e) => {
        const i = TABS.indexOf(t);
        if (e.key === "ArrowRight" || e.key === "ArrowLeft") { e.preventDefault(); show(TABS[(i + (e.key === "ArrowRight" ? 1 : TABS.length - 1)) % TABS.length].id, true); }
      },
    }, t.label, t.windowsOnly && ctx.info.os !== "windows" ? windowsOnlyBadge() : null)));

    // Redraw account-related tabs when the account changes - except while the sign-in form is
    // working, so its own messages (e.g. "wrong password") stay on screen.
    const off = ctx.account.subscribe(() => { if (!state.signingIn && ["overview", "account"].includes(state.tab)) show(state.tab); });
    el.append(pageHeader(this), ctx.env.id !== "production" && h("p", { class: "env-note", "data-test": "env-note", text: `${ctx.env.label}: test accounts, Stripe test mode and the test database. Nothing here touches real customers or payments.` }), tabBar, panel);
    show(state.tab);
    return () => { off(); if (typeof cleanup === "function") cleanup(); };
  },
};
