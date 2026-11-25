// Lio Macro Studio — FULL VERSION (served only by /api/tool-full?tool=macro to owners and Pro).
// Adds: profile import and export (and unlimited macros).
(function (LT) {
  const M = LT.macros;
  M.registerFull({
    version: 1,
    exportText(d) { return JSON.stringify({ format: "lio-macro-studio", version: 1, profile: d }, null, 1); },
    importText(text) {
      let d; try { d = JSON.parse(text); } catch (e) { return { ok: false, error: "That file isn't a Lio Macro Studio export." }; }
      if (!d || d.format !== "lio-macro-studio") return { ok: false, error: "That file isn't a Lio Macro Studio export." };
      const c = M.clean(d.profile);
      const bad = c.macros.filter(m => M.validate(m, c.macros).length).length;
      return { ok: true, profile: c, disabled: bad };
    }
  });
})(LT);
