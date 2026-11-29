// Lio Hub shell: sidebar, routing between modules, preferences and messages.
import { createRegistry, GROUPS } from "./registry.js";
import { resolveRoute, routeHref } from "./router.js";
import { createStore } from "./store.js";
import { createBridge } from "./bridge.js";
import { h, trustedSvg } from "./dom.js";
import { ICONS } from "./icons.js";
import { PLATFORM_NAMES, canUse } from "./capabilities.js";
import { env as activeEnv } from "../config.js";
import { createSupabase } from "./supabase.js";
import { createAccount } from "./account.js";

const GROUP_TITLES = { main: "Lio", devices: "Lio Devices", system: "" };

export async function startHub({ root, modules, win = window, environment = activeEnv() }) {
  const registry = createRegistry(modules);
  const store = createStore(win.localStorage, registry.all().map((m) => m.id));
  const bridge = createBridge(win);
  const info = await bridge.appInfo();
  const supabase = createSupabase({ url: environment.supabaseUrl, key: environment.supabaseKey, fetchImpl: win.fetch.bind(win) });
  const account = createAccount({ supabase, envId: environment.id, storage: win.localStorage });
  let cleanup = null;
  let currentId = null;

  // ---------- messages ----------
  const toastBox = h("div", { class: "toasts", role: "status", "aria-live": "polite" });
  const toast = (text, kind = "ok") => {
    const t = h("div", { class: `toast ${kind}`, text });
    toastBox.replaceChildren(t);   // only the newest message, so they never pile up
    setTimeout(() => t.remove(), 3200);
  };

  // ---------- layout ----------
  const nav = h("nav", { class: "nav", "aria-label": "Lio Hub sections" });
  for (const g of GROUPS) {
    const items = registry.group(g);
    if (!items.length) continue;
    const list = h("ul", { class: "nav-list" }, items.map((m) => h("li", {},
      h("a", { href: routeHref(m.id), class: "nav-link", "data-nav": m.id, title: m.name },
        trustedSvg(m.icon), h("span", { class: "nav-text", text: m.name }),
        m.status !== "ready" && h("span", { class: `dot dot-${m.status}`, "aria-label": m.status === "planned" ? "planned" : "in development" })))));
    nav.append(h("div", { class: `nav-group nav-group-${g}` }, GROUP_TITLES[g] && h("p", { class: "nav-title", text: GROUP_TITLES[g] }), list));
  }
  const sidebar = h("aside", { class: "sidebar" },
    h("a", { class: "brand", href: routeHref("home"), "aria-label": "Lio Hub home" },
      trustedSvg(ICONS.logo), h("span", { class: "brand-text" }, "LIO ", h("span", { class: "accent", text: "HUB" }))),
    nav,
    h("button", { class: "account-chip", type: "button", "data-test": "account-chip", onclick: () => { win.location.hash = routeHref("lio-tweaks"); } }),
    h("div", { class: "sidebar-foot" },
      h("span", { class: "platform-chip", "data-test": "platform-chip", text: info.preview ? "Preview" : PLATFORM_NAMES[info.os] || info.os }),
      environment.id !== "production" && h("span", { class: "env-chip", "data-test": "env-chip", title: environment.label, text: "TEST" }),
      h("span", { class: "small muted", text: `v${info.version}` })),
  );
  const main = h("main", { class: "content", id: "content", tabindex: "-1" });
  root.replaceChildren(h("a", { class: "skip", href: "#content", text: "Skip to content", onclick: (e) => { e.preventDefault(); main.focus(); } }), sidebar, main, toastBox);

  const chip = sidebar.querySelector("[data-test=account-chip]");
  const drawChip = (a) => {
    chip.textContent = a.status === "signed-in" ? `${a.email}${a.pro ? " · Pro" : ""}` : a.status === "loading" ? "Checking account…" : "Not signed in";
    chip.classList.toggle("signed-in", a.status === "signed-in");
  };
  account.subscribe(drawChip);
  drawChip(account.snapshot());

  const applyPrefs = (s) => {
    document.documentElement.classList.toggle("reduce-motion", s.reduceMotion);
    document.documentElement.classList.toggle("compact", s.compactSidebar);
  };
  applyPrefs(store.get());
  store.subscribe(applyPrefs);

  // ---------- routing ----------
  const ctx = {
    info, registry, store, toast, bridge, account, env: environment,
    os: info.os,
    canUse: (feature) => canUse(feature, info.os),
    openLioLink: (url) => bridge.openLioLink(url),
    navigate: (id, force = false) => {
      if (win.location.hash !== routeHref(id)) win.location.hash = routeHref(id);
      else if (force) render();
    },
  };

  function render() {
    const { id, unknown } = resolveRoute(win.location.hash, registry, store.get().startPage);
    const m = registry.get(id);
    if (typeof cleanup === "function") { try { cleanup(); } catch (e) { console.error(e); } }
    cleanup = null;
    main.replaceChildren();
    const page = h("div", { class: "page", "data-page": m.id });
    main.append(page);
    try {
      cleanup = m.mount(page, ctx);
    } catch (e) {
      console.error(e);
      page.replaceChildren(h("div", { class: "notice err", role: "alert" }, h("strong", { text: `${m.name} couldn't open. ` }), "The rest of Lio Hub still works."));
    }
    for (const a of nav.querySelectorAll("[data-nav]")) {
      const on = a.dataset.nav === m.id;
      a.classList.toggle("active", on);
      if (on) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current");
    }
    document.title = m.id === "home" ? "Lio Hub" : `${m.name} · Lio Hub`;
    if (unknown) toast("That page doesn't exist - showing the start page.", "warn");
    if (currentId !== null && currentId !== m.id) main.focus({ preventScroll: true });
    currentId = m.id;
    main.scrollTop = 0;
  }

  win.addEventListener("hashchange", render);
  render();
  account.restore().catch(() => {});   // "Keep me signed in": quietly restore the session
  return { registry, store, info, render, ctx, account };
}
