import { h } from "../../../core/dom.js";
import { act, windowsOnlyBadge, levelIcon } from "../../../core/ui.js";
import { basicRecommendations, fullRecommendations, sortRecommendations } from "../rules.js";

function list(items, ctx) {
  return h("ul", { class: "recs", "data-test": "recs" }, items.map((r) => h("li", { class: `rec rec-${r.level}`, "data-rec": r.id, "data-level": r.level },
    levelIcon(r.level),
    h("div", {},
      h("div", { class: "rec-title" }, h("strong", { text: r.title }), r.windowsOnly ? windowsOnlyBadge() : null),
      r.text && h("p", { text: r.text }),
      r.action?.kind === "tab" && h("button", { class: "btn small ghost", type: "button", "data-rec-action": r.id, onclick: () => ctx.show(r.action.target) }, r.action.label)))));
}

export default {
  id: "recommendations",
  label: "FPS recommendations",
  render(el, ctx) {
    const out = h("div", {});
    const note = h("p", { class: "msg", role: "alert", "data-test": "recs-msg" });
    const btn = h("button", { class: "btn", type: "button", "data-test": "recs-analyze" }, ctx.state.analysis ? "Analyze again" : "Analyze my PC");
    const draw = () => {
      if (!ctx.state.analysis) { out.replaceChildren(h("p", { class: "muted", text: "Analyze your PC to get recommendations for smoother games." })); return; }
      const basic = sortRecommendations(basicRecommendations(ctx.state.analysis, ctx.info.os));
      const full = ctx.state.full ? sortRecommendations(fullRecommendations(ctx.state.full)) : [];
      out.replaceChildren(
        list(basic, ctx),
        full.length ? h("h3", { class: "sub", text: "From the full Windows check" }) : null,
        full.length ? list(full, ctx) : null,
        !ctx.state.full && ctx.info.os === "windows" ? h("p", { class: "small muted", text: "For Windows game settings (refresh rate, power mode, Fortnite's own settings), run the full Windows check on the PC analysis tab." }) : null,
        h("p", { class: "disclaimer", text: "These are recommendations, not promises: how much FPS you gain depends on your PC and the game." }));
    };
    btn.addEventListener("click", () => act(btn, "Analyzing…", note, async () => { ctx.state.analysis = await ctx.bridge.pcAnalysis(); draw(); btn.dataset.next = "Analyze again"; }));
    draw();
    el.append(h("div", { class: "card" }, h("h2", { class: "card-title", text: "FPS recommendations" }), out, h("div", { class: "btn-row" }, btn), note));
  },
};
