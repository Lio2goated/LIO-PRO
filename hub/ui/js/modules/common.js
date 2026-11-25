// Shared building blocks for module pages.
import { h, trustedSvg, statusBadge, levelBadge } from "../core/dom.js";
import { FEATURES, support, note, PLATFORM_NAMES } from "../core/capabilities.js";

export function pageHeader(m, extra) {
  return h("header", { class: "page-header" },
    h("span", { class: "page-icon" }, trustedSvg(m.icon)),
    h("div", {},
      h("div", { class: "page-title-row" }, h("h1", { text: m.name }), statusBadge(m)),
      h("p", { class: "lead", text: m.summary }),
    ),
    extra || null,
  );
}

/** "What works on <this platform>" for the given feature keys. */
export function platformSupport(features, os) {
  const name = PLATFORM_NAMES[os] || PLATFORM_NAMES.other;
  return h("div", { class: "card" },
    h("h2", { class: "card-title", text: `On ${name}` }),
    h("ul", { class: "support-list" },
      features.map((f) => {
        const level = support(f, os);
        const n = note(f, os);
        return h("li", { "data-feature": f, "data-level": level },
          h("span", { class: "support-label", text: FEATURES[f].label }),
          levelBadge(level),
          n && h("span", { class: "support-note", text: n }),
        );
      }),
    ),
  );
}

export function comingList(title, items) {
  return h("div", { class: "card" },
    h("h2", { class: "card-title", text: title }),
    h("ul", { class: "check-list" }, items.map((t) => h("li", { text: t }))),
  );
}
