import { h } from "../../../core/dom.js";
import { act, windowsOnlyBadge, levelIcon } from "../../../core/ui.js";
import { engineState, gateView } from "./engine-gate.js";

export function analysisFacts(a) {
  return h("dl", { class: "facts", "data-test": "analysis-facts" },
    h("dt", { text: "System" }), h("dd", { text: `${a.os_name} ${a.os_version}`.trim() }),
    h("dt", { text: "Processor" }), h("dd", { text: `${a.cpu_brand} (${a.cores_physical ? `${a.cores_physical} cores, ` : ""}${a.cores_logical} threads)` }),
    h("dt", { text: "Processor use" }), h("dd", { "data-test": "cpu-use", text: `${Math.round(a.cpu_usage)}%` }),
    h("dt", { text: "Memory" }), h("dd", { "data-test": "memory", text: `${a.memory_used_gb} of ${a.memory_total_gb} GB in use` }),
    h("dt", { text: "Storage" }), h("dd", { text: (a.disks || []).map((d) => `${d.mount} ${d.free_gb} GB free of ${d.total_gb} GB`).join(" · ") || "Not readable" }),
    h("dt", { text: "Running for" }), h("dd", { text: a.uptime_hours >= 48 ? `${Math.round(a.uptime_hours / 24)} days` : `${a.uptime_hours} hours` }),
    h("dt", { text: "Busiest apps" }), h("dd", { "data-test": "top-apps", text: (a.top_processes || []).map((p) => `${p.name} ${Math.round(p.cpu)}% · ${p.memory_mb} MB`).join(", ") || "None" }),
  );
}

export function fullCheckView(r) {
  const st = { ok: "ok", warn: "warn", unavailable: "info" };
  return h("div", { "data-test": "full-check" },
    h("ul", { class: "readings" }, (r.health || []).map((x) => h("li", {}, levelIcon(st[x.status] || "info"),
      h("div", {}, h("strong", { text: `${x.label}: ` }), x.value, x.note && h("span", { class: "small muted block", text: x.note }))))),
    (r.bottlenecks || []).length ? h("div", { class: "notice" }, h("strong", { text: "Most likely holding your PC back: " }), r.bottlenecks.join(" ")) : h("p", { class: "muted", text: "No bottlenecks found." }),
  );
}

export default {
  id: "analysis",
  label: "PC analysis",
  render(el, ctx) {
    const basicOut = h("div", {});
    const basicNote = h("p", { class: "msg", role: "alert", "data-test": "analysis-msg" });
    const run = h("button", { class: "btn", type: "button", "data-test": "run-analysis" }, ctx.state.analysis ? "Analyze again" : "Analyze my PC");
    const draw = () => basicOut.replaceChildren(ctx.state.analysis ? analysisFacts(ctx.state.analysis) : h("p", { class: "muted", text: "Reads your processor, memory, storage and busiest apps. Nothing is changed or sent anywhere." }));
    run.addEventListener("click", () => act(run, "Analyzing…", basicNote, async () => { ctx.state.analysis = await ctx.bridge.pcAnalysis(); draw(); run.dataset.next = "Analyze again"; }));
    draw();

    const full = h("div", { class: "card" }, h("h2", { class: "card-title" }, "Full Windows check ", windowsOnlyBadge()), h("p", { class: "muted", text: "Checking…" }));
    el.append(
      h("div", { class: "card" }, h("h2", { class: "card-title", text: "Basic PC check" }),
        h("p", { class: "small muted", text: "Works on Windows and macOS, with or without an account." }), basicOut, h("div", { class: "btn-row" }, run), basicNote),
      full);

    const drawFull = async () => {
      const s = await engineState(ctx);
      const body = [h("h2", { class: "card-title" }, "Full Windows check ", windowsOnlyBadge()),
        h("p", { class: "small muted", text: "Windows version, graphics driver, display refresh rate, temperatures and more, read by the Lio Tweaks engine. Read only - nothing is changed." })];
      if (s.state !== "ready") { full.replaceChildren(...body, gateView(ctx, s, drawFull)); return; }
      const out = h("div", {}, ctx.state.full ? fullCheckView(ctx.state.full) : null);
      const note = h("p", { class: "msg", role: "alert", "data-test": "full-msg" });
      const btn = h("button", { class: "btn", type: "button", "data-test": "run-full" }, ctx.state.full ? "Check again" : "Run full Windows check");
      btn.addEventListener("click", () => act(btn, "Checking Windows (about 10 seconds)…", note, async () => {
        ctx.state.full = await ctx.bridge.engineRun("health");
        out.replaceChildren(fullCheckView(ctx.state.full));
        btn.dataset.next = "Check again";
      }));
      full.replaceChildren(...body, out, h("div", { class: "btn-row" }, btn), note);
    };
    drawFull().catch((e) => full.append(h("p", { class: "msg err", text: e.message })));
  },
};
