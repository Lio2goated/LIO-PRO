import { h, levelBadge } from "../core/dom.js";
import { ICONS } from "../core/icons.js";
import { FEATURES, PLATFORMS, PLATFORM_NAMES, support, note } from "../core/capabilities.js";
import { pageHeader } from "./common.js";

export default {
  id: "settings",
  name: "Settings",
  group: "system",
  order: 0,
  icon: ICONS.settings,
  status: "ready",
  summary: "Hub preferences, what works on each platform, and app information.",
  mount(el, ctx) {
    const { store, registry, info } = ctx;
    const s = store.get();

    const startSel = h("select", { id: "set-start", "data-test": "start-page" },
      registry.all().filter((m) => m.group !== "system").map((m) => h("option", { value: m.id, selected: m.id === s.startPage }, m.name)));
    startSel.addEventListener("change", () => { store.set({ startPage: startSel.value }); ctx.toast("Start page saved."); });

    const toggle = (key, label, help) => {
      const box = h("input", { type: "checkbox", id: `set-${key}`, "data-test": key, checked: s[key] });
      box.addEventListener("change", () => { store.set({ [key]: box.checked }); ctx.toast("Saved."); });
      return h("label", { class: "toggle", for: `set-${key}` }, box, h("span", { class: "toggle-ui", "aria-hidden": "true" }),
        h("span", {}, h("strong", { text: label }), h("span", { class: "small muted block", text: help })));
    };

    const table = h("table", { class: "support-table", "data-test": "support-table" },
      h("thead", {}, h("tr", {}, h("th", { scope: "col", text: "Feature" }), PLATFORMS.map((p) => h("th", { scope: "col", class: p === info.os ? "current" : "", text: PLATFORM_NAMES[p] })))),
      h("tbody", {}, Object.keys(FEATURES).map((f) => h("tr", {},
        h("th", { scope: "row", text: FEATURES[f].label }),
        PLATFORMS.map((p) => h("td", { class: p === info.os ? "current" : "", title: note(f, p) }, levelBadge(support(f, p)),
          note(f, p) && h("span", { class: "support-note", text: note(f, p) })))))),
    );

    el.append(
      pageHeader(this),
      h("div", { class: "two-col" },
        h("div", { class: "card" },
          h("h2", { class: "card-title", text: "General" }),
          h("div", { class: "field" }, h("label", { for: "set-start", text: "Open Lio Hub on" }), startSel),
          toggle("reduceMotion", "Reduce motion", "Turns off animations."),
          toggle("compactSidebar", "Compact sidebar", "Shows icons only, for smaller screens."),
          h("div", { class: "btn-row" }, h("button", { class: "btn ghost", type: "button", "data-test": "reset", onclick: () => { store.reset(); ctx.toast("Settings reset."); ctx.navigate("settings", true); } }, "Reset settings")),
          h("p", { class: "small muted", text: "Preferences are saved on this computer only." }),
        ),
        h("div", { class: "card" },
          h("h2", { class: "card-title", text: "About" }),
          h("dl", { class: "facts", "data-test": "about" },
            h("dt", { text: "App" }), h("dd", { text: `${info.name} ${info.version}` }),
            h("dt", { text: "Platform" }), h("dd", { text: `${PLATFORM_NAMES[info.os] || info.os}${info.arch ? ` (${info.arch})` : ""}` }),
            h("dt", { text: "Build" }), h("dd", { text: info.preview ? "Design preview (web browser)" : info.debug ? "Developer build" : "Release build" }),
          ),
        ),
      ),
      h("div", { class: "card" },
        h("h2", { class: "card-title", text: "What works on each platform" }),
        h("p", { class: "small muted", text: "Lio Hub only offers what each system really allows." }),
        h("div", { class: "table-wrap" }, table),
      ),
    );
  },
};
