// Lio Aim Optimizer — FULL VERSION (served only by /api/tool-full?tool=aim to owners and Pro).
// Adds: profile import and export (and unlimited saved profiles).
(function (LT) {
  const A = LT.aim;
  A.registerFull({
    version: 1,
    exportText(list) { return JSON.stringify({ format: "lio-aim-profiles", version: 1, profiles: list }, null, 1); },
    importText(text) {
      let data; try { data = JSON.parse(text); } catch (e) { return { ok: false, error: "That file isn't a Lio Aim Optimizer export." }; }
      const arr = Array.isArray(data) ? data : data && data.profiles;
      if (!Array.isArray(arr) || (data && data.format && data.format !== "lio-aim-profiles")) return { ok: false, error: "That file isn't a Lio Aim Optimizer export." };
      const good = arr.filter(A.valid).slice(0, 100).map(x => A.clean(x));
      if (!good.length) return { ok: false, error: "No valid profiles in that file." };
      const list = A.load(), ids = new Set(list.map(x => x.id));
      for (const g of good) { if (ids.has(g.id)) g.id = g.id + "-" + Math.random().toString(36).slice(2, 5); list.push(g); }
      return A.saveAll(list) ? { ok: true, count: good.length } : { ok: false, error: "This browser blocked saving." };
    }
  });
})(LT);
