import { h, trustedSvg, statusBadge } from "../core/dom.js";
import { ICONS } from "../core/icons.js";
import { PLATFORM_NAMES } from "../core/capabilities.js";
import { routeHref } from "../core/router.js";

const accountText = (a) => a.status === "signed-in" ? `${a.email} (${a.pro ? "Pro" : "Free"})` : a.status === "loading" ? "Checking…" : "Not signed in. Sign in on the Lio Tweaks page.";

export default {
  id: "home",
  name: "Home",
  group: "main",
  order: 0,
  icon: ICONS.home,
  status: "ready",
  summary: "Everything in Lio Hub at a glance.",
  mount(el, ctx) {
    const { info, registry } = ctx;
    const off = ctx.account.subscribe((a) => { const dd = el.querySelector("[data-test=home-account]"); if (dd) dd.textContent = accountText(a); });
    const platform = PLATFORM_NAMES[info.os] || PLATFORM_NAMES.other;
    const sections = registry.all().filter((m) => m.id !== "home");

    el.append(
      h("section", { class: "hero" },
        h("div", { class: "hero-text" },
          h("p", { class: "eyebrow", text: "Lio Hub" }),
          h("h1", {}, "One home for ", h("span", { class: "accent", text: "Lio Tweaks" }), " and your Lio gear."),
          h("p", { class: "lead", text: "Optimize your PC, build macros and manage Lio devices from one place. Sections light up as they're finished and tested." }),
          h("div", { class: "btn-row" }, h("a", { class: "btn", href: routeHref("lio-tweaks"), "data-test": "home-cta" }, "Open Lio Tweaks")),
        ),
        h("div", { class: "card hero-card" },
          h("h2", { class: "card-title", text: "This device" }),
          h("dl", { class: "facts" },
            h("dt", { text: "Platform" }), h("dd", { "data-test": "platform", text: platform }),
            h("dt", { text: "Lio Hub" }), h("dd", { text: `Version ${info.version}` }),
            h("dt", { text: "Account" }), h("dd", { "data-test": "home-account", text: accountText(ctx.account.snapshot()) }),
          ),
          !info.supported && h("p", { class: "note warn", "data-test": "unsupported-note", text: info.preview
            ? "Design preview in a web browser: native features are off."
            : `${platform} is a developer build. Lio Hub supports Windows, macOS, iOS and Android.` }),
        ),
      ),
      h("h2", { class: "section-title", text: "Sections" }),
      h("div", { class: "grid" },
        sections.map((m) => h("a", { class: "card module-card", href: routeHref(m.id), "data-module": m.id },
          h("div", { class: "module-card-top" }, h("span", { class: "module-icon" }, trustedSvg(m.icon)), statusBadge(m)),
          h("h3", { text: m.name }),
          h("p", { text: m.summary }),
        )),
      ),
    );
    return off;
  },
};
