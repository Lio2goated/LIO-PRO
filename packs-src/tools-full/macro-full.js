// Lio Macro Studio — FULL VERSION (served only by /api/tool-full?tool=macro to owners and Pro).
// Adds: profile import and export (and unlimited macros).
(function (LT) {
  const M = LT.macros;
  M.registerFull({
    version: 1,
    exportText(d) { return JSON.stringify({ format: "lio-macro-studio", version: 1, profile: d }, null, 1); },
    importText(text) {
      if (typeof text !== "string" || text.length > 1000000) return { ok: false, error: "That file is too large to be a Lio Macro Studio export." };
      let d; try { d = JSON.parse(text.replace(/^\uFEFF/, "")); } catch (e) { return { ok: false, error: "That file isn't a Lio Macro Studio export." }; }
      if (!d || d.format !== "lio-macro-studio") return { ok: false, error: "That file isn't a Lio Macro Studio export." };
      if (Object.prototype.hasOwnProperty.call(d, "version")) {
        if (!Number.isInteger(d.version) || d.version < 1) return { ok: false, error: "That file has an unsupported version." };
        if (d.version > 1) return { ok: false, error: "That file was made by a newer version of Lio Macro Studio. Update Lio Tweaks to open it." };
      }
      const c = M.clean(d.profile);
      const bad = c.macros.filter(m => M.validate(m, c.macros).length).length;
      return { ok: true, profile: c, disabled: bad };
    }
  });
})(LT);
