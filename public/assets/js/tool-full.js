/* =========================================================
   LIO TWEAKS — full versions of the browser tools
   The full-version code of Lio Aim Optimizer, Lio Controller Optimizer and
   Lio Macro Studio is NOT on the public site. It's sent by /api/tool-full
   only after the server checks the logged-in account owns the product
   (or the Ultimate Bundle, or Pro). Free previews work without it.
   ========================================================= */
(function (LT) {
  const T = LT.toolFull = { state: {}, error: {} };
  const MOD = { aim: () => LT.aim, controller: () => LT.ctrlopt, macro: () => LT.macros };
  const INFO = {
    aim: { key: "aim", slug: "lio-aim-optimizer", name: "Lio Aim Optimizer" },
    controller: { key: "controller", slug: "lio-controller-optimizer", name: "Lio Controller Optimizer" },
    macro: { key: "macro", slug: "lio-macro-studio", name: "Lio Macro Studio" }
  };
  T.isFull = (tool) => !!(MOD[tool]() && MOD[tool]().fullApi);

  // Ask the server for the full version. `force` skips the "do they own it?" hint (used by "Check again").
  T.load = async (tool, force = false) => {
    const mod = MOD[tool](), info = INFO[tool];
    if (!mod) return;
    if (mod.fullApi) { T.state[tool] = "ready"; return; }
    if (T.state[tool] === "loading") return;
    if (!LT.state.user || !LT.sb) { T.state[tool] = "guest"; return; }
    if (!force && !(LT.store && LT.store.loaded && LT.store.has && LT.store.has(info.key))) { T.state[tool] = "locked"; return; }
    T.state[tool] = "loading";
    try {
      const { data: { session } } = await LT.sb.auth.getSession();
      const res = await fetch(`/api/tool-full?tool=${tool}`, { headers: { Authorization: `Bearer ${session?.access_token || ""}` }, cache: "no-store" });
      const type = res.headers.get("content-type") || "";
      if (res.status === 401) T.state[tool] = "guest";
      else if (res.status === 403) { T.state[tool] = "locked"; if (force) LT.toast(`Your account doesn't include ${info.name} yet.`, "err"); }
      else if (!res.ok || !type.includes("javascript")) { const b = await res.json().catch(() => null); throw new Error(b?.error || "The full version isn't available on this site yet."); }
      else {
        new Function("LT", await res.text())(LT);   // registers itself with <tool>.registerFull
        if (!mod.fullApi) throw new Error("The full version didn't start. Please refresh the page.");
        T.state[tool] = "ready";
      }
    } catch (e) { console.error(e); T.state[tool] = "error"; T.error[tool] = e.message || String(e); }
  };

  // The notice at the top of each tool
  T.notice = (tool, fullText, freeText) => {
    const s = T.state[tool], info = INFO[tool];
    if (T.isFull(tool)) return `<b>Full version.</b> ${fullText}`;
    const buy = `<a href="#/store/${info.slug}">${info.name}</a> (also in the Ultimate Bundle and Pro)`;
    if (s === "loading") return `<b>Checking your purchase…</b> ${freeText}`;
    if (s === "error") return `<b>Free preview.</b> ${freeText} <span class="y">The full version couldn't be opened: ${LT.esc(T.error[tool] || "")}</span> <button type="button" class="btn small ghost" data-tf="recheck">Try again</button>`;
    if (s === "guest" || !LT.state.user) return `<b>Free preview.</b> ${freeText} The full version is ${buy}. <a href="#/account">Log in</a> if you already have it.`;
    return `<b>Free preview.</b> ${freeText} The full version is ${buy}. <button type="button" class="btn small ghost" data-tf="recheck">I already bought it — check again</button>`;
  };
  // Wire the "check again" button inside a tool's root element
  T.bind = (root, tool, rerender) => {
    root.querySelectorAll('[data-tf="recheck"]').forEach(b => b.addEventListener("click", async () => {
      LT.busy(b, true, "Checking…"); await T.load(tool, true); rerender();
    }));
  };
  // Logging out removes the full versions from this page
  LT.on("auth", () => {
    if (LT.state.user) return;
    for (const t of Object.keys(MOD)) { const m = MOD[t](); if (m) m.fullApi = null; T.state[t] = "guest"; }
  });
})(window.LT);
