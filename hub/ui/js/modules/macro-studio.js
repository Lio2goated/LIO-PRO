import { h, trustedSvg } from "../core/dom.js";
import { ICONS } from "../core/icons.js";
import { pageHeader, platformSupport, comingList } from "./common.js";

export const MACRO_RULES = [
  "Recording only starts when you press Record, shows a clear indicator, and stops when you press Stop.",
  "Macros are saved on this computer only. They are never uploaded.",
  "Playback is blocked while a game is running.",
  "No turbo, rapid-fire, recoil control or anything that plays a game for you.",
  "Nothing is hidden: every step is visible and editable on the timeline.",
];

export default {
  id: "macro-studio",
  name: "Macro Studio",
  group: "main",
  order: 20,
  icon: ICONS.macro,
  status: "in-development",
  phase: 2,
  summary: "Record, build and edit productivity and accessibility macros on a visual timeline.",
  features: ["macros", "macroKeys", "macroController"],
  mount(el, ctx) {
    el.append(
      pageHeader(this),
      h("div", { class: "notice", role: "status" }, h("strong", { text: "Not built yet. " }), "Macro Studio arrives in Phase 2."),
      h("div", { class: "two-col" },
        comingList("Coming in Phase 2", [
          "Record keyboard and mouse input",
          "Build macros by hand, step by step, with adjustable delays",
          "Visual timeline: see, drag to reorder and edit every action",
          "Assign macros to keyboard and mouse buttons (controller buttons later)",
          "Save, edit, duplicate, import and export (works with website Macro Studio files)",
          "A Stop button that always halts playback immediately",
        ]),
        platformSupport(this.features, ctx.info.os),
      ),
      h("div", { class: "card" },
        h("h2", { class: "card-title" }, trustedSvg(ICONS.shield), " Safety rules"),
        h("ul", { class: "check-list", "data-test": "macro-rules" }, MACRO_RULES.map((t) => h("li", { text: t }))),
      ),
    );
  },
};
