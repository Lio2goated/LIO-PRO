import { h } from "../../../core/dom.js";
import { act, confirmDialog, msg } from "../../../core/ui.js";
import { PACK_NAMES } from "../../../core/account.js";
import { engineState, gateView } from "./engine-gate.js";

export const STATE_TEXT = { Optimal: ["Already optimal", "ok"], Unsupported: ["Not available", "no"], Unknown: ["Couldn't check", "partial"] };
export const stateOf = (t) => STATE_TEXT[t.state] || ["Not optimized", "warn"];
export const RESULT_TEXT = { Applied: "Applied", Optimal: "Already optimal", Failed: "Failed", Skipped: "Skipped" };
const FORTNITE = [["smooth", "Smooth (lower heavy effects)"], ["maxfps", "Max FPS (lowest graphics)"], ["keep", "Keep my graphics (only fix frame cap, V-Sync, blur)"]];

export default {
  id: "optimizer",
  label: "Optimizer",
  windowsOnly: true,
  render(el, ctx) {
    const root = h("div", {});
    el.append(root);
    let alive = true;

    const draw = async () => {
      const s = await engineState(ctx);
      if (!alive) return;
      const head = h("div", { class: "card" },
        h("h2", { class: "card-title", text: "Lio Tweaks Optimizer" }),
        h("p", { class: "small muted", text: "The same tested engine as the Lio Tweaks app. You choose every change; nothing changes without your confirmation and Windows' permission, and every change can be undone." }));
      if (s.state !== "ready") { head.append(gateView(ctx, s, draw)); root.replaceChildren(head); return; }

      head.append(h("p", { "data-test": "owned-packs" }, h("strong", { text: "Your packs: " }), s.packs.map((p) => PACK_NAMES[p]).join(", ")));
      const note = h("p", { class: "msg", role: "alert", "data-test": "opt-msg" });
      const scanBtn = h("button", { class: "btn", type: "button", "data-test": "scan" }, ctx.state.scan ? "Scan again" : "Scan my PC");
      const undoBtn = h("button", { class: "btn ghost", type: "button", "data-test": "undo-all" }, "Undo all Lio Tweaks changes");
      const removeBtn = h("button", { class: "btn ghost", type: "button", "data-test": "remove-engine" }, "Remove the Optimizer");
      head.append(h("div", { class: "btn-row" }, scanBtn, undoBtn, removeBtn), note);
      const listBox = h("div", {});
      const results = h("div", {});
      root.replaceChildren(head, listBox, results);

      const scan = () => act(scanBtn, "Scanning your PC…", note, async () => {
        ctx.state.scan = await ctx.bridge.engineRun("scan", { packs: s.packs });
        scanBtn.dataset.next = "Scan again";
        drawList();
      });
      scanBtn.addEventListener("click", scan);

      undoBtn.addEventListener("click", async () => {
        const ok = await confirmDialog({ title: "Undo all Lio Tweaks changes?", confirm: "Undo all", body: [
          h("p", { text: "Every Windows setting Lio Tweaks changed on this account goes back to how it was before." }),
          h("p", { class: "small muted", text: "Windows will ask for administrator permission." })] });
        if (!ok) { msg(note, "Nothing was changed."); return; }
        await act(undoBtn, "Undoing…", note, async () => {
          const r = await ctx.bridge.engineRun("undo");
          results.replaceChildren(resultsView("Undo finished", r.results, `${r.summary.restored} restored, ${r.summary.failed} failed.`, r.summary.restart));
          ctx.state.scan = null; listBox.replaceChildren();
        });
      });

      removeBtn.addEventListener("click", async () => {
        const ok = await confirmDialog({ title: "Remove the Optimizer from Lio Hub?", confirm: "Remove", body: [
          h("p", { text: "This deletes the downloaded engine from Lio Hub. Your Windows settings stay as they are - use Undo first if you want them back." })] });
        if (!ok) return;
        await act(removeBtn, "Removing…", note, async () => { await ctx.bridge.engineRemove(); ctx.state.scan = null; ctx.toast("Optimizer removed."); draw(); });
      });

      function drawList() {
        const scanR = ctx.state.scan;
        if (!scanR) { listBox.replaceChildren(); return; }
        const tweaks = scanR.tweaks || [];
        const pre = ctx.state.preselect; ctx.state.preselect = null;
        const boxes = new Map();
        const count = h("span", {});
        const applyBtn = h("button", { class: "btn", type: "button", "data-test": "apply" });
        const update = () => { const n = [...boxes.values()].filter((b) => b.checked).length; applyBtn.textContent = `Apply selected (${n})`; applyBtn.disabled = n === 0; count.textContent = `${n} selected`; };

        const rows = tweaks.map((t) => {
          const [label, lvl] = stateOf(t);
          const cb = h("input", { type: "checkbox", id: `tw-${t.id}`, "data-tweak": t.id, disabled: t.state === "Unsupported" });
          cb.checked = t.state !== "Unsupported" && (pre ? pre.includes(t.id) : (t.recommended && t.state !== "Optimal"));
          cb.addEventListener("change", update);
          boxes.set(t.id, cb);
          return h("li", { class: "tweak", "data-row": t.id },
            cb,
            h("div", {},
              h("label", { for: `tw-${t.id}`, class: "tweak-name" }, t.name, " ", h("span", { class: `badge level-${lvl === "warn" ? "partial" : lvl === "ok" ? "yes" : "no"}`, "data-state": t.state, text: label })),
              t.detail && h("p", { class: "small muted", text: t.detail }),
              t.explain && h("details", {}, h("summary", { text: "What this changes" }), h("p", { class: "explain", text: t.explain }))));
        });

        const presets = h("div", { class: "btn-row", "data-test": "presets" }, (scanR.presets || []).map((p) => h("button", {
          class: "btn small ghost", type: "button", "data-preset": p.id, title: p.text,
          onclick: () => { for (const [id, cb] of boxes) cb.checked = !cb.disabled && p.ids.includes(id); if (fnSel) fnSel.value = p.fortnite; update(); },
        }, p.name)));
        const hasFn = tweaks.some((t) => t.id === "fortnite-settings");
        const fnSel = hasFn ? h("select", { id: "fn-preset", "data-test": "fortnite-preset" }, FORTNITE.map(([v, t]) => h("option", { value: v }, t))) : null;

        applyBtn.addEventListener("click", async () => {
          const ids = [...boxes].filter(([, b]) => b.checked).map(([id]) => id);
          if (!ids.length) return;
          if (ids.includes("fortnite-settings") && scanR.fortniteRunning) { msg(note, "Close Fortnite first - its settings can only be changed while it is closed.", "err"); return; }
          const names = tweaks.filter((t) => ids.includes(t.id)).map((t) => t.name);
          const ok = await confirmDialog({ title: `Apply ${ids.length} change${ids.length > 1 ? "s" : ""}?`, confirm: "Apply", body: [
            h("ul", { class: "check-list", "data-test": "confirm-list" }, names.map((n) => h("li", { text: n }))),
            fnSel && ids.includes("fortnite-settings") ? h("p", { text: `Fortnite graphics: ${FORTNITE.find(([v]) => v === fnSel.value)[1]}` }) : null,
            h("p", { class: "small muted", text: "Windows will ask for administrator permission. A Windows restore point is created first, and every change can be undone." })] });
          if (!ok) { msg(note, "Nothing was changed."); return; }
          await act(applyBtn, "Applying…", note, async () => {
            const r = await ctx.bridge.engineRun("apply", { packs: s.packs, ids, fortnite: fnSel && ids.includes("fortnite-settings") ? fnSel.value : "" });
            const sm = r.summary;
            results.replaceChildren(resultsView("Changes applied", r.results, `${sm.applied} applied, ${sm.optimal} already optimal, ${sm.skipped} skipped, ${sm.failed} failed.`, sm.restart || (r.restartPending || []).length));
            ctx.state.scan = null; listBox.replaceChildren();
          });
          update();
        });

        listBox.replaceChildren(h("div", { class: "card" },
          h("h2", { class: "card-title", text: "Changes for this PC" }),
          h("p", { class: "small muted", text: "Start from a preset or pick changes yourself. Recommended changes that this PC still needs are ticked." }),
          presets,
          fnSel ? h("div", { class: "field" }, h("label", { for: "fn-preset", text: "Fortnite graphics" }), fnSel) : null,
          scanR.fortniteRunning ? h("p", { class: "note warn", text: "Fortnite is running. Close it before changing Fortnite settings." }) : null,
          h("ul", { class: "tweaks", "data-test": "tweaks" }, rows),
          h("div", { class: "btn-row" }, applyBtn, h("span", { class: "small muted" }, count))));
        update();
      }
      drawList();
      if (ctx.state.preselect && !ctx.state.scan) scan();
    };

    function resultsView(title, items, summary, restart) {
      return h("div", { class: "card", "data-test": "results" },
        h("h2", { class: "card-title", text: title }),
        h("p", { "data-test": "results-summary", text: summary }),
        h("ul", { class: "readings" }, (items || []).map((t) => h("li", { "data-result": t.id },
          h("strong", { text: `${t.name}: ` }), RESULT_TEXT[t.result] || t.result || (t.hasBackup ? "Changed" : "Restored"), t.detail && h("span", { class: "small muted block", text: t.detail })))),
        restart ? h("p", { class: "note warn", "data-test": "restart-note", text: "Restart your PC to finish some of these changes." }) : null);
    }

    draw().catch((e) => root.replaceChildren(h("p", { class: "msg err", text: e.message })));
    return () => { alive = false; };
  },
};
