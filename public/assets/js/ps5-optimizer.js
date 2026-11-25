/* =========================================================
   LIO TWEAKS — Lio PS5 Optimizer (page, tabs, free preview)

   What this page can and can't do:
   - It CAN'T change PS5 settings. No app outside the PlayStation
     Store can. Players follow the steps on their own PS5.
   - MEASURED results come from real tests run in this browser:
     the controller test (Gamepad API) and the network lag test.
   - Everything else is GUIDED: steps and recommendations built from
     what the player reads off their PS5 or TV ("your reading").

   The full version (Performance Checker, Fortnite Settings, Maintenance,
   lag-under-load test, VRR troubleshooter, saved history) is sent by the
   server (/api/ps5-full) only to buyers of PlayStation Optimization or an Ultimate Bundle, and Pro members.
   ========================================================= */
(function (LT) {
  const { $, $$, esc } = LT;

  const P = LT.ps5 = {
    tab: "overview",
    full: null,                 // full-version modules once loaded
    fullState: "guest",         // guest | locked | checking | loading | ready | error
    fullError: "",
    hooks: {},                  // extra render hooks the full version adds
    sources: {
      sony120: "https://playstation.com/support/hardware/ps5-4k-resolution-guide",
      epic120: "https://www.epicgames.com/help/c-34254770/c-37371353/a12710223?lang=en-US",
      safeMode: "https://www.playstation.com/support/hardware/safe-mode-playstation/"
    },
    lastChecked: "November 2026"
  };

  const TABS = [
    { id: "overview", label: "Overview", icon: "🏠", tier: "free" },
    { id: "performance", label: "Performance Checker", icon: "📊", tier: "full" },
    { id: "controller", label: "Controller Drift Test", icon: "🎮", tier: "free" },
    { id: "network", label: "Network Lag Checker", icon: "📶", tier: "mixed" },
    { id: "storage", label: "Storage Optimizer", icon: "💾", tier: "mixed" },
    { id: "display", label: "120Hz & VRR Setup", icon: "📺", tier: "mixed" },
    { id: "fortnite", label: "Fortnite Settings", icon: "🏆", tier: "full" },
    { id: "maintenance", label: "Maintenance Guide", icon: "🧰", tier: "full" },
    { id: "checklist", label: "Quick Checklist", icon: "✅", tier: "free" },
    { id: "history", label: "Saved Results", icon: "🗂️", tier: "full" }
  ];
  P.TABS = TABS;

  const FULL_FEATURES = {
    performance: ["Answer a few questions about your PS5, TV and cable", "Get a ranked “most likely limit” list with what to do", "Uses your measured controller and network results", "Save it and compare after you change things"],
    fortnite: ["Fortnite video, controller and audio settings for your TV and play style", "Deadzones set from your measured controller drift", "A settings card to open on your phone at the PS5"],
    maintenance: ["Safe cleanup steps from Sony's own support pages", "Which Safe Mode options are safe and which erase data", "A checklist that remembers when you last did each job"],
    history: ["Every saved controller, network and PS5 check in one place", "Saved to your account when the PS5 results table is set up", "Copy or delete results any time"],
    storageExtra: ["List your games with size, PS4 or PS5, and when you last played", "Get a ranked plan to reach your target: what to move to USB, archive or delete", "Shows what you keep and why", "Save your storage checks and plans and compare over time"],
    networkExtra: ["Lag-under-load test (finds Wi-Fi “bufferbloat” lag spikes)", "Reads your PS5's own Test Internet Connection results", "Compare Wi-Fi vs wired runs"],
    displayExtra: ["“Something's wrong” troubleshooter for 120Hz and VRR", "Common TV menu names for HDMI 2.1 mode and Game Mode"]
  };

  /* ---------- small helpers ---------- */
  P.tag = (kind) => ({
    measured: '<span class="ps5-tag measured">Measured</span>',
    reading: '<span class="ps5-tag reading">Your reading</span>',
    guided: '<span class="ps5-tag guided">Guided</span>'
  })[kind] || "";
  P.tierBadge = (tier) => tier === "full" ? '<span class="badge">Full</span>'
    : tier === "mixed" ? '<span class="badge free">Free preview</span>' : '<span class="badge free">Free</span>';
  const LEVEL = { bad: ["!", "Likely limit"], check: ["?", "Check this"], good: ["✔", "Fine"] };
  // One result line: what was found, what it means, what to do
  P.item = (level, area, found, means, fix, kind) => {
    if (!Object.prototype.hasOwnProperty.call(LEVEL, level)) level = "check";   // only known class names reach the page
    const [sym, word] = LEVEL[level];
    return `<li class="ps5-item ${level}"><span class="ps5-sym" aria-label="${word}">[${sym}]</span>
      <div><b>${esc(area)}:</b> ${esc(found)}${kind ? " " + P.tag(kind) : ""}
      ${means ? `<div class="muted">${esc(means)}</div>` : ""}
      ${fix ? `<div class="ps5-fix"><b>What to do:</b> ${esc(fix)}</div>` : ""}</div></li>`;
  };
  P.items = (html) => `<ul class="ps5-items">${html}</ul>`;
  P.source = (key, label) => `<a href="${P.sources[key]}" target="_blank" rel="noopener">${esc(label)}</a>`;
  P.copy = async (text, okMsg = "Copied.") => {
    try { await navigator.clipboard.writeText(text); LT.toast(okMsg); return true; }
    catch (e) { LT.toast("Couldn't copy on this device — select the text and copy it instead.", "err"); return false; }
  };
  P.fmtDate = (t) => new Date(t).toLocaleString(undefined, { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
  P.median = (a) => { if (!a.length) return NaN; const s = [...a].sort((x, y) => x - y); const m = s.length >> 1; return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2; };
  P.pct = (a, q) => { if (!a.length) return NaN; const s = [...a].sort((x, y) => x - y); return s[Math.min(s.length - 1, Math.floor(q * (s.length - 1) + 0.5))]; };
  P.jitter = (a) => a.length < 2 ? 0 : a.slice(1).reduce((t, v, i) => t + Math.abs(v - a[i]), 0) / (a.length - 1);
  const sleep = (ms) => new Promise(r => setTimeout(r, ms));
  P.sleep = sleep;

  /* ---------- saved results (this device; the full version can sync to the account) ---------- */
  const storeKey = () => "lt_ps5_results_" + (LT.state.user?.id || "guest");
  P.results = {
    list(kind) {
      let all = [];
      try { all = JSON.parse(localStorage.getItem(storeKey()) || "[]"); } catch (e) { all = []; }
      return kind ? all.filter(r => r.kind === kind) : all;
    },
    latest(kind) { return P.results.list(kind)[0] || null; },
    add(kind, summary, data) {
      const row = { id: "r" + Date.now().toString(36) + Math.random().toString(36).slice(2, 6), kind, summary: String(summary).slice(0, 200), data, at: Date.now() };
      const all = [row, ...P.results.list()].slice(0, 60);
      try { localStorage.setItem(storeKey(), JSON.stringify(all)); } catch (e) { LT.toast("Couldn't save on this device (storage is blocked).", "err"); return null; }
      LT.emit("ps5-result", row);
      return row;
    },
    remove(id) {
      const all = P.results.list().filter(r => r.id !== id);
      try { localStorage.setItem(storeKey(), JSON.stringify(all)); } catch (e) { /* ignore */ }
      LT.emit("ps5-result", null);
    },
    clear() { try { localStorage.removeItem(storeKey()); } catch (e) { /* ignore */ } LT.emit("ps5-result", null); }
  };

  /* ---------- full version: access + loading ---------- */
  function ownsUltimateHint() { return !!(LT.store && LT.store.has && LT.store.has("ps5")); }   // PlayStation Optimization, Ultimate Bundle (new or previous) or Pro

  P.loadFull = async (force = false) => {
    if (P.fullState === "ready" || P.fullState === "loading") return;
    if (!LT.state.user || !LT.sb) { P.fullState = "guest"; renderAll(); return; }
    if (!force && !ownsUltimateHint()) { P.fullState = "locked"; renderAll(); return; }
    P.fullState = "loading"; renderAll();
    try {
      const { data: { session } } = await LT.sb.auth.getSession();
      const res = await fetch("/api/ps5-full", { headers: { Authorization: `Bearer ${session?.access_token || ""}` }, cache: "no-store" });
      const type = res.headers.get("content-type") || "";
      if (res.status === 401) { P.fullState = "guest"; }
      else if (res.status === 403) { P.fullState = "locked"; if (force) LT.toast("Your account doesn't have PlayStation Optimization, the Ultimate Bundle or Pro yet.", "err"); }
      else if (!res.ok || !type.includes("javascript")) {
        const body = await res.json().catch(() => null);
        throw new Error(body?.error || "The full version isn't available on this site yet.");
      } else {
        const src = await res.text();
        new Function("LT", src)(LT);          // the full version registers itself with P.registerFull
        if (!P.full) throw new Error("The full version didn't start. Please refresh the page.");
        P.fullState = "ready";
      }
    } catch (e) {
      console.error(e);
      P.fullState = "error"; P.fullError = e.message || String(e);
    }
    renderAll();
  };
  P.registerFull = (mods) => { P.full = mods; Object.assign(P.hooks, mods.hooks || {}); };
  P.isFull = () => P.fullState === "ready" && !!P.full;

  // A card shown in place of a full-version feature
  P.lockCard = (key, title) => {
    const list = (FULL_FEATURES[key] || []).map(esc);
    let action = "";
    if (P.fullState === "guest") action = `<p class="small muted">Already have PlayStation Optimization, the Ultimate Bundle or Pro? Log in to open it.</p>
      <div class="btn-row"><a class="btn small" href="#/account" data-ps5-act="login">Log in</a><a class="btn small ghost" href="#/store/playstation-optimization">See PlayStation Optimization</a></div>`;
    else if (P.fullState === "locked") action = `<p class="small muted">The full version is PlayStation Optimization, also included with the Ultimate Bundle and Lio Tweaks Pro.</p>
      <div class="btn-row"><a class="btn small" href="#/store/playstation-optimization">See PlayStation Optimization</a><button type="button" class="btn small ghost" data-ps5-act="recheck">I already bought it — check again</button></div>`;
    else if (P.fullState === "loading" || P.fullState === "checking") action = '<div class="spinner"></div><p class="small muted">Opening the full version…</p>';
    else if (P.fullState === "error") action = `<p class="msg err">${esc(P.fullError)}</p><div class="btn-row"><button type="button" class="btn small" data-ps5-act="recheck">Try again</button></div>`;
    return `<div class="card ps5-lock"><h3>🔒 ${esc(title)} <span class="badge">Full</span></h3>
      ${list.length ? LT.list(list) : ""}${action}</div>`;
  };

  /* ---------- tabs ---------- */
  function renderTabs() {
    $("#ps5Tabs").innerHTML = TABS.map(t => {
      const locked = t.tier === "full" && !P.isFull();
      return `<button type="button" class="ps5-tab${t.id === P.tab ? " active" : ""}" data-tab="${t.id}" aria-pressed="${t.id === P.tab}">
        <span aria-hidden="true">${t.icon}</span> ${esc(t.label)}${locked ? ' <span class="lock" aria-label="Full version">🔒</span>' : ""}</button>`;
    }).join("");
  }

  function showTab(id) {
    if (!TABS.some(t => t.id === id)) id = "overview";
    if (P.tab === "controller" && id !== "controller") ctl.stop();
    P.tab = id;
    renderTabs();
    $$("#ps5Tabs ~ .ps5-panel").forEach(s => s.classList.toggle("active", s.dataset.panel === id));
    renderPanel(id);
  }
  P.showTab = (id) => LT.go("#/ps5/" + id);

  function renderPanel(id) {
    const el = $("#ps5-" + id); if (!el) return;
    try {
      if (id === "overview") renderOverview(el);
      else if (id === "controller") ctl.render(el);
      else if (id === "network") net.render(el);
      else if (id === "display") disp.render(el);
      else if (id === "storage" && P.storage) P.storage.render(el);
      else if (id === "checklist") { /* static form from tool-ps5.js */ }
      else {
        const tab = TABS.find(t => t.id === id);
        if (P.isFull() && P.full[id]) P.full[id](el);
        else el.innerHTML = panelHead(tab, id === "fortnite" ? "guided" : id === "performance" ? "reading" : "") + P.lockCard(id, tab.label);
      }
    } catch (e) {
      console.error(e);
      el.innerHTML = `<div class="card"><p class="msg err">This section hit an error: ${esc(e.message)}. Please refresh the page.</p></div>`;
    }
  }
  function renderAll() { if (LT.currentRoute() !== "ps5") return; renderTabs(); renderPanel(P.tab); accessLine(); }
  P.rerender = renderAll;

  function accessLine() {
    const m = $("#ps5AccessMsg");
    const text = {
      guest: "You're using the free preview. Log in to open the full version if you have PlayStation Optimization, the Ultimate Bundle or Pro.",
      locked: "You're using the free preview. The full version is PlayStation Optimization (also in the Ultimate Bundle and Pro).",
      loading: "Opening the full version…",
      checking: "Opening the full version…",
      ready: P.tab === "overview" ? "" : "Full version unlocked.",
      error: "Couldn't open the full version: " + P.fullError
    }[P.fullState] || "";
    LT.msg(m, text, P.fullState === "ready" ? "ok" : P.fullState === "error" ? "err" : "");
  }

  const panelHead = (tab, kind, sub = "") => `<div class="ps5-panel-head"><h2>${esc(tab.label)} ${kind ? P.tag(kind) : ""} ${P.tierBadge(tab.tier)}</h2>${sub ? `<p class="muted">${sub}</p>` : ""}</div>`;
  P.panelHead = (id, kind, sub) => panelHead(TABS.find(t => t.id === id), kind, sub);

  /* ---------- Overview ---------- */
  const BLURB = {
    performance: ["Finds the most likely thing holding your PS5 setup back (screen, cable, settings, network, controller).", "reading"],
    controller: ["Plug your DualSense into this phone or PC and measure stick drift and trigger range.", "measured"],
    network: ["Measures lag and jitter on your home network from a device next to your PS5.", "measured"],
    storage: ["Work out used and free space against a 600 GB target, with safe cleanup steps.", "reading"],
    display: ["Step-by-step 120Hz and VRR setup based on Sony's own requirements.", "guided"],
    fortnite: ["Fortnite video, controller and audio settings for your TV and play style.", "guided"],
    maintenance: ["Safe cleanup and care steps, with reminders of when you last did them.", "guided"],
    checklist: ["A quick settings checklist for display, controller, audio and network.", "guided"],
    history: ["All your saved tests and checks in one place.", ""]
  };
  function renderOverview(el) {
    const access = {
      guest: `<div class="notice"><b>Free preview.</b> The Controller Drift Test, quick Network Lag test, 120Hz &amp; VRR steps and Quick Checklist are free. The full version is <a href="#/store/playstation-optimization">PlayStation Optimization</a> (also in the Ultimate Bundle and Pro). <a href="#/account">Log in</a> if you already have it.</div>`,
      locked: `<div class="notice"><b>Free preview.</b> The full version is <a href="#/store/playstation-optimization">PlayStation Optimization</a> (also in the Ultimate Bundle and Lio Tweaks Pro). <button type="button" class="btn small ghost" data-ps5-act="recheck">I already bought it — check again</button></div>`,
      loading: '<div class="notice">Opening the full version…</div>', checking: '<div class="notice">Opening the full version…</div>',
      ready: '<div class="notice"><b>Full version unlocked.</b> Start with the Performance Checker — it uses your controller and network results too.</div>',
      error: `<div class="notice red">Couldn't open the full version: ${esc(P.fullError)} <button type="button" class="btn small ghost" data-ps5-act="recheck">Try again</button></div>`
    }[P.fullState] || "";
    const cards = TABS.filter(t => t.id !== "overview").map(t => {
      const [text, kind] = BLURB[t.id];
      const locked = t.tier === "full" && !P.isFull();
      return `<button type="button" class="card link ps5-card" data-tab="${t.id}">
        <span class="icon" aria-hidden="true">${t.icon}</span><h3>${esc(t.label)}${locked ? ' <span class="lock">🔒</span>' : ""}</h3>
        <p>${esc(text)}</p><div class="ps5-card-tags">${kind ? P.tag(kind) : ""} ${P.tierBadge(t.tier)}</div></button>`;
    }).join("");
    const start = `<div class="card ps5-start"><h3>Where to start</h3><ol>
      <li><a href="#/ps5/controller">Test your controller</a> (2 minutes, needs a USB-C cable or Bluetooth).</li>
      <li><a href="#/ps5/network">Run the lag test</a> on your phone, standing next to your PS5.</li>
      <li><a href="#/ps5/display">Follow the 120Hz &amp; VRR steps</a> if you have a 120Hz TV or monitor.</li>
      <li>${P.isFull() ? '<a href="#/ps5/performance">Run the Performance Checker</a>' : "Full version: run the Performance Checker"} to see what's most likely holding you back.</li></ol></div>`;
    el.innerHTML = access + start + `<div class="grid ps5-grid">${cards}</div>` + (P.hooks.overview ? P.hooks.overview() : "");
  }

  /* =========================================================
     CONTROLLER DRIFT TEST  (free, MEASURED)
     Uses the browser Gamepad API. Read-only: the page never sends
     inputs anywhere and only rumbles when the player presses the button.
     ========================================================= */
  const BTN_NAMES = ["Cross", "Circle", "Square", "Triangle", "L1", "R1", "L2", "R2", "Create", "Options", "L3", "R3", "Up", "Down", "Left", "Right", "PS", "Touchpad"];
  const ctl = P.controller = {
    raf: 0, index: null, test: null, last: null, el: null,
    supported: () => typeof navigator.getGamepads === "function",
    pad() {
      const pads = ctl.supported() ? Array.from(navigator.getGamepads() || []) : [];
      if (ctl.index != null && pads[ctl.index]) return pads[ctl.index];
      const p = pads.find(Boolean) || null;
      ctl.index = p ? p.index : null;
      return p;
    },
    grade(maxR) {
      if (maxR < 0.06) return { level: "good", word: "No drift detected" };
      if (maxR < 0.12) return { level: "check", word: "Slight drift" };
      if (maxR < 0.25) return { level: "bad", word: "Noticeable drift" };
      return { level: "bad", word: "Severe drift" };
    },
    // Smallest deadzone that hides the measured resting movement, as a starting point
    deadzoneFor(maxR) { return maxR < 0.06 ? null : Math.min(30, Math.max(3, Math.ceil(maxR * 100) + 2)); },
    analyze(samples) {        // samples: [[lx, ly, rx, ry], ...]
      const stick = (ix, iy) => {
        let maxR = 0, sx = 0, sy = 0;
        samples.forEach(s => { const r = Math.hypot(s[ix], s[iy]); if (r > maxR) maxR = r; sx += s[ix]; sy += s[iy]; });
        const n = samples.length || 1;
        const g = ctl.grade(maxR);
        return { maxR: +maxR.toFixed(3), avgX: +(sx / n).toFixed(3), avgY: +(sy / n).toFixed(3), level: g.level, word: g.word, deadzone: ctl.deadzoneFor(maxR) };
      };
      const left = stick(0, 1), right = stick(2, 3);
      return { left, right, moved: left.maxR > 0.6 || right.maxR > 0.6, samples: samples.length };
    },
    render(el) {
      ctl.el = el;
      const supported = ctl.supported();
      const secure = window.isSecureContext !== false;
      el.innerHTML = P.panelHead("controller", "measured", "Measures your DualSense's sticks and triggers with this device. It's read-only — nothing is sent to your PS5 or changed on the controller.") + `
      <div class="ps5-two">
        <div class="card">
          <h3>1. Connect your controller</h3>
          ${!supported || !secure ? '<p class="msg err">This browser can\'t read controllers. Use Chrome or Edge on a PC, or Chrome on Android.</p>' : ""}
          <p id="ctlStatus" class="ps5-status">Waiting for a controller… plug it in with a USB-C cable (or pair it by Bluetooth), then press any button.</p>
          <details class="ps5-details"><summary>How to connect a DualSense</summary>
            <ul><li><b>USB-C cable (best):</b> plug the controller into this PC or Android phone, then press any button.</li>
            <li><b>Bluetooth:</b> hold <b>Create</b> + <b>PS</b> until the light bar flashes, then pair it in this device's Bluetooth settings.</li>
            <li><b>Back to your PS5 afterwards:</b> plug it into the PS5 with the USB cable and press the PS button.</li>
            <li>Best in Chrome or Edge on a PC, or Chrome on Android. iPhone and iPad support is limited.</li></ul></details>
          <h3 style="margin-top:16px">2. Live view</h3>
          <div class="ps5-sticks">
            <div class="ps5-stick-wrap"><div class="ps5-stick" id="ctlStickL"><span class="ps5-dz"></span><span class="ps5-dot"></span></div><div class="small muted" id="ctlValL">Left stick —</div></div>
            <div class="ps5-stick-wrap"><div class="ps5-stick" id="ctlStickR"><span class="ps5-dz"></span><span class="ps5-dot"></span></div><div class="small muted" id="ctlValR">Right stick —</div></div>
          </div>
          <div class="ps5-trig"><span>L2</span><div class="ps5-meter"><i id="ctlL2"></i></div><span id="ctlL2v">0%</span></div>
          <div class="ps5-trig"><span>R2</span><div class="ps5-meter"><i id="ctlR2"></i></div><span id="ctlR2v">0%</span></div>
          <div class="ps5-btns" id="ctlBtns">${BTN_NAMES.map((n, i) => `<span data-b="${i}">${n}</span>`).join("")}</div>
        </div>
        <div class="card">
          <h3>3. Run the tests</h3>
          <div class="btn-row ps5-actions">
            <button type="button" class="btn" id="ctlDrift">Start drift test</button>
            <button type="button" class="btn ghost" id="ctlTrig">Test triggers</button>
            <button type="button" class="btn ghost" id="ctlRumble">Test rumble</button>
          </div>
          <p class="msg" id="ctlMsg"></p>
          <div id="ctlResult" class="results"><div class="empty">Your results will appear here. The drift test takes about 7 seconds — put the controller down and don't touch the sticks.</div></div>
          <div class="btn-row"><button type="button" class="btn small ghost" id="ctlSave" disabled>Save result</button><button type="button" class="btn small ghost" id="ctlCopy" disabled>Copy result</button></div>
          <p class="disclaimer">Browsers read the raw stick position, which can differ slightly from what the PS5 and Fortnite use. Treat the deadzone as a starting point and test it in a Creative map. Adaptive triggers and haptics can't be tested in a browser.</p>
        </div>
      </div>`;
      $("#ctlDrift", el).onclick = ctl.runDrift;
      $("#ctlTrig", el).onclick = ctl.runTriggers;
      $("#ctlRumble", el).onclick = ctl.rumble;
      $("#ctlSave", el).onclick = ctl.save;
      $("#ctlCopy", el).onclick = () => ctl.last && P.copy(ctl.text(ctl.last), "Result copied.");
      if (ctl.last) ctl.showResult(ctl.last);
      ctl.start();
    },
    start() { cancelAnimationFrame(ctl.raf); const loop = () => { ctl.frame(); ctl.raf = requestAnimationFrame(loop); }; ctl.raf = requestAnimationFrame(loop); },
    stop() { cancelAnimationFrame(ctl.raf); ctl.raf = 0; },
    frame() {
      const el = ctl.el; if (!el || !el.isConnected) return;
      const p = ctl.pad();
      const status = $("#ctlStatus", el);
      if (!p) { status.textContent = "Waiting for a controller… plug it in with a USB-C cable (or pair it by Bluetooth), then press any button."; status.classList.remove("ok"); return; }
      status.innerHTML = `Connected: <b>${esc(p.id)}</b>${p.mapping !== "standard" ? ' <span class="msg err" style="display:inline">(non-standard layout — stick readings may be mixed up)</span>' : ""}`;
      status.classList.add("ok");
      const ax = p.axes || [];
      const put = (id, x = 0, y = 0, label, valId) => {
        const dot = $(`#${id} .ps5-dot`, el);
        const cx = Math.max(-1, Math.min(1, +x || 0)), cy = Math.max(-1, Math.min(1, +y || 0));
        dot.style.left = (50 + cx * 40).toFixed(1) + "%"; dot.style.top = (50 + cy * 40).toFixed(1) + "%";
        $("#" + valId, el).textContent = `${label} x ${(+x).toFixed(2)}, y ${(+y).toFixed(2)}`;
      };
      put("ctlStickL", ax[0], ax[1], "Left stick", "ctlValL");
      put("ctlStickR", ax[2], ax[3], "Right stick", "ctlValR");
      const b = p.buttons || [];
      const tv = (i) => b[i] ? (typeof b[i].value === "number" ? b[i].value : (b[i].pressed ? 1 : 0)) : 0;
      [["ctlL2", 6], ["ctlR2", 7]].forEach(([id, i]) => { $("#" + id, el).style.width = Math.round(tv(i) * 100) + "%"; $("#" + id + "v", el).textContent = Math.round(tv(i) * 100) + "%"; });
      $$("#ctlBtns span", el).forEach(s => s.classList.toggle("on", !!(b[+s.dataset.b] && (b[+s.dataset.b].pressed || b[+s.dataset.b].value > 0.5))));
      if (ctl.test) ctl.test.tick(p);
    },
    needPad() {
      if (ctl.pad()) return true;
      LT.msg($("#ctlMsg", ctl.el), "Connect your controller first: plug it in (or pair it), then press any button on it.", "err");
      return false;
    },
    runDrift() {
      if (ctl.test || !ctl.needPad()) return;
      const msg = $("#ctlMsg", ctl.el), btn = $("#ctlDrift", ctl.el);
      const samples = [], t0 = performance.now();
      LT.busy(btn, true, "Testing…");
      ctl.test = {
        tick(p) {
          const t = performance.now() - t0, ax = p.axes || [];
          if (t < 2000) { LT.msg(msg, `Put the controller down and let go of both sticks… starting in ${Math.ceil((2000 - t) / 1000)}`, ""); return; }
          if (t < 7000) { samples.push([+ax[0] || 0, +ax[1] || 0, +ax[2] || 0, +ax[3] || 0]); LT.msg(msg, `Measuring… ${Math.ceil((7000 - t) / 1000)}s — don't touch the sticks`, ""); return; }
          ctl.test = null; LT.busy(btn, false);
          if (samples.length < 20) { LT.msg(msg, "Not enough readings came through. Keep this tab open and in front, then try again.", "err"); return; }
          const r = ctl.analyze(samples);
          if (r.moved) { LT.msg(msg, "A stick moved a lot during the test — it looks like it was touched. Put the controller down and try again.", "err"); return; }
          ctl.last = { ...ctl.last, drift: r, device: p.id, at: Date.now() };
          LT.msg(msg, "Drift test done.", "ok");
          ctl.showResult(ctl.last);
        }
      };
    },
    runTriggers() {
      if (ctl.test || !ctl.needPad()) return;
      const msg = $("#ctlMsg", ctl.el), btn = $("#ctlTrig", ctl.el), t0 = performance.now();
      let l2 = 0, r2 = 0;
      LT.busy(btn, true, "Press L2 + R2…");
      ctl.test = {
        tick(p) {
          const b = p.buttons || [], v = (i) => b[i] ? (+b[i].value || (b[i].pressed ? 1 : 0)) : 0;
          l2 = Math.max(l2, v(6)); r2 = Math.max(r2, v(7));
          const left = 5000 - (performance.now() - t0);
          if (left > 0) { LT.msg(msg, `Squeeze L2 and R2 all the way down, then let go… ${Math.ceil(left / 1000)}s`, ""); return; }
          ctl.test = null; LT.busy(btn, false);
          ctl.last = { ...ctl.last, triggers: { l2: +l2.toFixed(2), r2: +r2.toFixed(2) }, device: p.id, at: Date.now() };
          LT.msg(msg, "Trigger test done.", "ok");
          ctl.showResult(ctl.last);
        }
      };
    },
    async rumble() {
      if (!ctl.needPad()) return;
      const p = ctl.pad(), act = p.vibrationActuator;
      if (!act || typeof act.playEffect !== "function") { LT.msg($("#ctlMsg", ctl.el), "This browser can't make controllers rumble. Rumble works in Chrome or Edge on a PC. (This doesn't mean your controller is faulty.)", "err"); return; }
      try { await act.playEffect("dual-rumble", { duration: 700, strongMagnitude: 1, weakMagnitude: 1 }); LT.msg($("#ctlMsg", ctl.el), "Did you feel it rumble? If not, the motors may need a check — try again over USB first.", "ok"); }
      catch (e) { LT.msg($("#ctlMsg", ctl.el), "Rumble didn't start on this device: " + e.message, "err"); }
    },
    showResult(r) {
      const el = ctl.el, box = $("#ctlResult", el);
      let html = "";
      if (r.drift) {
        const s = (name, d) => P.item(d.level, name, `${d.word} (moved up to ${Math.round(d.maxR * 100)}% at rest)`,
          d.level === "good" ? "The stick stays centred when you let go." : "The stick reports movement when nobody is touching it, which can make your view or character move on its own.",
          d.deadzone ? `Set the ${name.toLowerCase()} deadzone to about ${d.deadzone}% in Fortnite, then raise it by 1% if your view still moves on its own.${d.level === "bad" && d.maxR >= 0.25 ? " Drift this strong usually needs a repair or replacement, not just a setting." : ""}` : "No change needed. Keep your current deadzone.", "measured");
        html += LT.block("Stick drift", P.items(s("Left stick", r.drift.left) + s("Right stick", r.drift.right)) + `<p class="small muted">${r.drift.samples} readings over 5 seconds.</p>`, r.drift.left.level === "bad" || r.drift.right.level === "bad");
      }
      if (r.triggers) {
        const t = (name, v) => P.item(v >= 0.95 ? "good" : "check", name, `reached ${Math.round(v * 100)}%`,
          v >= 0.95 ? "Full press is detected." : "A full press wasn't detected.", v >= 0.95 ? "" : "Run it again and squeeze all the way. If it still stops short, the PS5's Trigger Effect setting doesn't affect this — the trigger may need cleaning or repair.", "measured");
        html += LT.block("Triggers", P.items(t("L2", r.triggers.l2) + t("R2", r.triggers.r2)));
      }
      box.innerHTML = html || '<div class="empty">Your results will appear here.</div>';
      $("#ctlSave", el).disabled = !html; $("#ctlCopy", el).disabled = !html;
    },
    text(r) {
      const lines = ["LIO PS5 OPTIMIZER — CONTROLLER TEST (measured)", "Controller: " + (r.device || "unknown"), "Date: " + new Date(r.at).toLocaleString()];
      if (r.drift) ["left", "right"].forEach(k => { const d = r.drift[k]; lines.push(`${k === "left" ? "Left" : "Right"} stick: ${d.word}, up to ${Math.round(d.maxR * 100)}% at rest${d.deadzone ? `, try deadzone ~${d.deadzone}%` : ""}`); });
      if (r.triggers) lines.push(`Triggers: L2 ${Math.round(r.triggers.l2 * 100)}%, R2 ${Math.round(r.triggers.r2 * 100)}%`);
      return lines.join("\n");
    },
    save() {
      const r = ctl.last; if (!r) return;
      const parts = [];
      if (r.drift) parts.push(`Left ${r.drift.left.word.toLowerCase()}, right ${r.drift.right.word.toLowerCase()}`);
      if (r.triggers) parts.push(`L2 ${Math.round(r.triggers.l2 * 100)}% / R2 ${Math.round(r.triggers.r2 * 100)}%`);
      if (P.results.add("controller", parts.join(" · "), r)) LT.toast(P.isFull() ? "Saved. The Performance Checker and Fortnite Settings will use it." : "Saved on this device.");
    }
  };

  /* =========================================================
     NETWORK LAG CHECKER  (quick test free, MEASURED)
     Times small requests from THIS device to a nearby server.
     It measures your home network + internet, not the PS5 itself.
     ========================================================= */
  const net = P.network = {
    running: false, stopFlag: false, last: null, el: null,
    targets: [
      { name: "Cloudflare (nearby server)", url: () => `https://speed.cloudflare.com/__down?bytes=0&r=${Math.random().toString(36).slice(2)}` },
      { name: "Lio Tweaks server", url: () => `assets/ping.txt?r=${Math.random().toString(36).slice(2)}` }
    ],
    async once(url, timeout = 2000) {
      const ctrl = new AbortController(), timer = setTimeout(() => ctrl.abort(), timeout);
      const t0 = performance.now();
      try {
        const res = await fetch(url, { cache: "no-store", mode: "cors", credentials: "omit", signal: ctrl.signal });
        await res.arrayBuffer();
        if (!res.ok) throw new Error("HTTP " + res.status);
        return performance.now() - t0;
      } finally { clearTimeout(timer); }
    },
    async pickTarget() {
      for (const t of net.targets) { try { await net.once(t.url(), 3000); return t; } catch (e) { /* try next */ } }
      return null;
    },
    // Returns { target, rtts:[], lost, sent } — `count` timed pings after warm-up
    async ping(count = 20, gap = 150, onProgress) {
      const target = await net.pickTarget();
      if (!target) throw new Error("Couldn't reach any test server. Check this device is online, then try again.");
      for (let i = 0; i < 3; i++) { try { await net.once(target.url()); } catch (e) { /* warm-up */ } }
      const rtts = []; let lost = 0, sent = 0;
      for (let i = 0; i < count && !net.stopFlag; i++) {
        sent++;
        try { rtts.push(await net.once(target.url())); } catch (e) { lost++; }
        if (onProgress) onProgress(i + 1, count);
        await sleep(gap);
      }
      return { target: target.name, rtts, lost, sent };
    },
    summarize(r) {
      const ok = r.rtts;
      return {
        target: r.target, sent: r.sent, lost: r.lost,
        loss: r.sent ? +(r.lost / r.sent * 100).toFixed(1) : 0,
        median: Math.round(P.median(ok)), low: Math.round(Math.min(...ok)), high: Math.round(Math.max(...ok)),
        p90: Math.round(P.pct(ok, 0.9)), jitter: +P.jitter(ok).toFixed(1)
      };
    },
    judge(s) {
      const items = [];
      items.push(P.item(s.median < 40 ? "good" : s.median < 80 ? "check" : "bad", "Lag (median)", `${s.median} ms`,
        s.median < 40 ? "Low — your home connection isn't adding much delay." : s.median < 80 ? "Okay. Fortnite will feel fine on most servers." : "High. Your home network or internet provider is adding a lot of delay before traffic even reaches a game server.",
        s.median < 40 ? "" : "Test again with fewer devices streaming. If it stays high, try a wired connection to the PS5 and restart your router.", "measured"));
      items.push(P.item(s.jitter < 5 ? "good" : s.jitter < 15 ? "check" : "bad", "Jitter (how much lag jumps around)", `${s.jitter} ms`,
        s.jitter < 5 ? "Steady." : s.jitter < 15 ? "Some variation — you may notice the odd stutter." : "Unsteady. This often shows up as rubber-banding or shots not registering.",
        s.jitter < 5 ? "" : "Wi-Fi is the most common cause. An Ethernet cable to the PS5 usually steadies it.", "measured"));
      items.push(P.item(s.loss === 0 ? "good" : s.loss < 5 ? "check" : "bad", "Lost requests", `${s.lost} of ${s.sent} (${s.loss}%)`,
        s.loss === 0 ? "Nothing was lost." : "Some test requests didn't come back in time.",
        s.loss === 0 ? "" : "Move closer to the router or use a cable, then test again. If it keeps happening on a cable, contact your internet provider.", "measured"));
      return items.join("");
    },
    render(el) {
      net.el = el;
      el.innerHTML = P.panelHead("network", "measured", "Run this on your phone or PC, on the <b>same Wi-Fi or router as your PS5</b>, ideally standing next to it. It measures your home network and internet — not the PS5's own ping to Fortnite servers, which mostly depends on how far away the server is.") + `
      <div class="ps5-two">
        <div class="card">
          <h3>Quick lag test <span class="badge free">Free</span></h3>
          <label for="netWhere">Where is this device?</label>
          <select id="netWhere"><option value="wifi-near">On Wi-Fi, next to my PS5</option><option value="wired">Plugged into the router with a cable</option><option value="wifi-far">On Wi-Fi, somewhere else</option></select>
          <div class="btn-row"><button type="button" class="btn" id="netRun">Run quick lag test</button><button type="button" class="btn ghost" id="netStop" disabled>Stop</button></div>
          <div class="ps-progress"><div class="ps-bar" id="netBar"></div></div>
          <p class="msg" id="netMsg"></p>
          <p class="small muted">Sends 20 tiny requests (about 1 KB in total) to Cloudflare's public speed-test server, or to the Lio Tweaks site if Cloudflare can't be reached.</p>
        </div>
        <div class="results" id="netResult"><div class="empty">Your lag test results will appear here.</div></div>
      </div>
      <div id="netExtra">${P.isFull() && P.hooks.network ? "" : P.lockCard("networkExtra", "More network tests")}</div>`;
      $("#netRun", el).onclick = net.runQuick;
      $("#netStop", el).onclick = () => { net.stopFlag = true; };
      if (net.last) net.show(net.last);
      if (P.isFull() && P.hooks.network) P.hooks.network($("#netExtra", el));
    },
    async runQuick() {
      if (net.running) return;
      const el = net.el, btn = $("#netRun", el), msg = $("#netMsg", el);
      net.running = true; net.stopFlag = false;
      LT.busy(btn, true, "Testing…"); $("#netStop", el).disabled = false; $("#netBar", el).style.width = "0%";
      LT.msg(msg, "Testing… keep this page open.", "");
      try {
        const r = await net.ping(20, 150, (i, n) => { $("#netBar", el).style.width = Math.round(i / n * 100) + "%"; });
        if (r.rtts.length < 3) throw new Error(net.stopFlag ? "Test stopped before enough results came in." : "Almost every request failed. Check this device is online.");
        const s = net.summarize(r);
        net.last = { ...s, where: $("#netWhere", el).value, at: Date.now(), stopped: net.stopFlag };
        net.show(net.last);
        P.results.add("network", `${s.median} ms lag, ${s.jitter} ms jitter, ${s.loss}% lost (${$("#netWhere", el).selectedOptions[0].text})`, net.last);
        LT.msg(msg, net.stopFlag ? "Stopped early — results are from the requests that finished." : "Done. Result saved on this device.", "ok");
      } catch (e) { LT.msg(msg, e.message, "err"); }
      net.running = false; LT.busy(btn, false); $("#netStop", el).disabled = true;
    },
    show(s) {
      const box = $("#netResult", net.el); if (!box) return;
      const whereText = { "wifi-near": "on Wi-Fi next to the PS5", wired: "wired to the router", "wifi-far": "on Wi-Fi away from the PS5" }[s.where] || "";
      box.innerHTML = LT.block("Quick lag test", `<p class="small muted" style="margin-top:0">${P.tag("measured")} From this device ${esc(whereText)} to ${esc(s.target)}, ${P.fmtDate(s.at)}.</p>` +
        P.items(net.judge(s)) + `<p class="small muted">Fastest ${s.low} ms · slowest ${s.high} ms · 90% of requests under ${s.p90} ms.</p>`) +
        LT.block("What this can't tell you", LT.list([
          "Your PS5's ping to a Fortnite server. That depends mostly on distance, and Lio Tweaks can't lower it.",
          "How your PS5's own Wi-Fi performs. For that, run Settings › Network › Connection Status › Test Internet Connection on the PS5."
        ].map(esc)));
    }
  };

  /* =========================================================
     120Hz & VRR SETUP ASSISTANT  (free steps, GUIDED)
     Based on Sony's PS5 4K/120Hz/VRR guide and Epic's 120 FPS steps.
     ========================================================= */
  const DISP_KEY = "lt_ps5_display_steps";
  const disp = P.display = {
    steps: [
      { id: "tv", title: "Check your screen supports 120Hz", how: "Look up your TV or monitor model. You need “4K 120Hz” or “HDMI 2.1” (or at least 1080p/1440p 120Hz on a monitor).", note: "If it's 60Hz only, 120 FPS modes can't show on it — the rest of these steps won't change that." },
      { id: "port", title: "Plug straight into an HDMI 2.1 port", how: "Connect the PS5 directly to the TV's HDMI 2.1 / 4K 120Hz port, not through a soundbar or receiver.", src: "sony120" },
      { id: "cable", title: "Use the right HDMI cable", how: "Use the cable that came with your PS5, or an Ultra High Speed HDMI cable rated for 4K 120Hz.", src: "sony120" },
      { id: "tvset", title: "Turn on your TV's HDMI 2.1 mode and Game Mode", how: "In the TV's settings, turn on the enhanced HDMI / 4K 120Hz mode for that HDMI port, and turn on Game Mode. Names differ by brand — check your TV's manual." },
      { id: "res", title: "PS5: Resolution and Video Transfer Rate on Automatic", how: "Settings › Screen and Video › Video Output › Resolution: Automatic, and 4K Video Transfer Rate: Automatic.", src: "sony120" },
      { id: "hz", title: "PS5: 120 Hz Output on Automatic", how: "Settings › Screen and Video › Video Output › 120 Hz Output: Automatic.", src: "sony120" },
      { id: "vrr", title: "PS5: VRR on Automatic (if your screen has VRR)", how: "Settings › Screen and Video › Video Output › VRR: Automatic. “Apply to Unsupported Games” is optional — turn it off if a game behaves oddly.", note: "VRR makes frame-rate dips look smoother and stops tearing. It doesn't raise FPS.", src: "sony120" },
      { id: "preset", title: "PS5: Game Presets on Performance Mode", how: "Settings › Saved Data and Game/App Settings › Game Presets › Performance Mode or Resolution Mode: Performance Mode.", note: "Epic says Save the World isn't available while Performance Mode is on.", src: "epic120" },
      { id: "fn", title: "Fortnite: turn on 120 FPS Mode", how: "In Fortnite: menu › Settings › Video › 120 FPS Mode: On › Apply. If the option isn't there, it isn't available on your setup.", src: "epic120" },
      { id: "confirm", title: "Confirm it's really running at 120Hz", how: "Start a Fortnite match, then press the PS button › Settings › Screen and Video › Video Output › Video Output Information. Check the refresh rate and whether VRR is on.", src: "sony120" }
    ],
    load() { try { return JSON.parse(localStorage.getItem(DISP_KEY) || "{}"); } catch (e) { return {}; } },
    save(v) { try { localStorage.setItem(DISP_KEY, JSON.stringify(v)); } catch (e) { /* ignore */ } },
    render(el) {
      const done = disp.load();
      el.innerHTML = P.panelHead("display", "guided", "Follow these on your TV and PS5, in order. Lio Tweaks can't change these settings for you — tick each one off as you go.") + `
      <div class="ps5-two">
        <div class="card">
          <div class="ps-progress"><div class="ps-bar" id="dispBar"></div></div><p class="small muted" id="dispCount"></p>
          <ol class="ps5-steps">${disp.steps.map((s, i) => `<li class="${done[s.id] ? "done" : ""}">
            <label class="ps-item"><input type="checkbox" data-step="${s.id}" ${done[s.id] ? "checked" : ""}>
            <span><b>${i + 1}. ${esc(s.title)}</b><br><span class="muted">${esc(s.how)}</span>${s.note ? `<br><span class="small y">${esc(s.note)}</span>` : ""}
            ${s.src ? `<br><span class="small">Source: ${P.source(s.src, s.src === "epic120" ? "Epic Games help" : "PlayStation support")}</span>` : ""}</span></label>
            <button type="button" class="btn small ghost ps5-stuck" data-stuck="${s.id}">I'm stuck</button></li>`).join("")}</ol>
          <div class="btn-row"><button type="button" class="btn small ghost" id="dispReset">Clear ticks</button><button type="button" class="btn small ghost" id="dispCopy">Copy steps</button></div>
        </div>
        <div>
          <div class="card">
            <h3>What does Video Output Information show? ${P.tag("reading")}</h3>
            <p class="small muted">Check it with Fortnite running in 120 FPS Mode (step 10).</p>
            <label for="dispHz">Refresh rate shown</label>
            <select id="dispHz"><option value="">Haven't checked yet</option><option value="120">120Hz</option><option value="60">60Hz</option><option value="other">Something else</option></select>
            <label for="dispVrr">VRR shown</label>
            <select id="dispVrr"><option value="">Haven't checked yet</option><option value="on">On</option><option value="off">Off</option><option value="none">Not listed</option></select>
            <div class="btn-row"><button type="button" class="btn" id="dispCheck">Check my reading</button></div>
            <div id="dispVerdict"></div>
          </div>
          <div id="dispExtra"></div>
        </div>
      </div>`;
      const update = () => {
        const v = {}; $$("[data-step]", el).forEach(c => { if (c.checked) v[c.dataset.step] = 1; c.closest("li").classList.toggle("done", c.checked); });
        disp.save(v);
        const n = Object.keys(v).length;
        $("#dispBar", el).style.width = Math.round(n / disp.steps.length * 100) + "%";
        $("#dispCount", el).textContent = `${n} of ${disp.steps.length} steps done`;
      };
      $$("[data-step]", el).forEach(c => c.addEventListener("change", update));
      $("#dispReset", el).onclick = () => { $$("[data-step]", el).forEach(c => c.checked = false); update(); };
      $("#dispCopy", el).onclick = () => P.copy("LIO PS5 OPTIMIZER — 120Hz & VRR STEPS\n\n" + disp.steps.map((s, i) => `[ ] ${i + 1}. ${s.title}\n    ${s.how}`).join("\n"), "Steps copied.");
      $("#dispCheck", el).onclick = () => disp.verdict(el);
      $$("[data-stuck]", el).forEach(b => b.onclick = () => disp.stuck(el, b.dataset.stuck));
      update();
      if (P.isFull() && P.hooks.display) P.hooks.display($("#dispExtra", el));
      else $("#dispExtra", el).innerHTML = P.lockCard("displayExtra", "120Hz & VRR troubleshooter");
    },
    verdict(el) {
      const hz = $("#dispHz", el).value, vrr = $("#dispVrr", el).value, box = $("#dispVerdict", el);
      if (!hz && !vrr) { box.innerHTML = '<p class="msg err">Pick what Video Output Information shows first (step 10).</p>'; return; }
      let html = "";
      if (hz === "120") html += P.item("good", "Refresh rate", "120Hz", "Your PS5 is sending 120Hz to the screen.", "", "reading");
      else if (hz === "60") html += P.item("bad", "Refresh rate", "60Hz", "The PS5 is only sending 60Hz, so 120 FPS Mode can't show at 120.", "Re-check steps 2, 3, 4, 6, 8 and 9. The most common causes are the wrong HDMI port, the TV's HDMI 2.1 mode being off, or Performance Mode being off.", "reading");
      else if (hz === "other") html += P.item("check", "Refresh rate", "not 120Hz or 60Hz", "Some screens show 100Hz or other rates.", "Make sure Fortnite is running in 120 FPS Mode when you check.", "reading");
      if (vrr === "on") html += P.item("good", "VRR", "On", "Dips in frame rate will look smoother on this screen.", "", "reading");
      else if (vrr === "off") html += P.item("check", "VRR", "Off", "VRR isn't active. It's optional — it smooths dips but doesn't raise FPS.", "If your screen supports VRR, set PS5 VRR to Automatic (step 7) and check the TV's VRR / FreeSync setting.", "reading");
      else if (vrr === "none") html += P.item("check", "VRR", "not listed", "The PS5 doesn't see VRR support on this screen or port.", "Many 120Hz screens don't support VRR on PS5. Check your TV's manual for VRR on HDMI 2.1.", "reading");
      box.innerHTML = P.items(html);
      P.results.add("display", `Video Output Information: ${hz ? hz + (hz === "other" ? "" : "Hz") : "not checked"}, VRR ${vrr || "not checked"}`, { hz, vrr, at: Date.now() });
    },
    stuck(el, id) {
      if (P.isFull() && P.hooks.displayStuck) { P.hooks.displayStuck(id); return; }
      const step = disp.steps.find(s => s.id === id);
      $("#dispExtra", el).innerHTML = `<div class="card ps5-lock"><h3>Stuck on: ${esc(step.title)}</h3>
        <p class="small">Double-check you're in the exact menu shown, and that the PS5 system software is up to date (Settings › System › System Software).</p>
        <p class="small muted">The full version has a step-by-step troubleshooter for this.</p></div>` + P.lockCard("displayExtra", "120Hz & VRR troubleshooter");
    }
  };

  /* ---------- clicks shared across the page ---------- */
  document.addEventListener("click", (e) => {
    const tabBtn = e.target.closest("#ps5Tabs [data-tab], .ps5-card[data-tab]");
    if (tabBtn) { e.preventDefault(); P.showTab(tabBtn.dataset.tab); return; }
    const act = e.target.closest("[data-ps5-act]");
    if (act && act.dataset.ps5Act === "recheck") { e.preventDefault(); P.fullState = "checking"; renderAll(); P.loadFull(true); }
  });

  LT.on("auth", async () => {
    const uid = LT.state.user?.id || null;
    if (uid !== P.fullUser) { P.full = null; P.hooks = {}; if (P.fullState === "ready") P.fullState = "guest"; }
    P.fullUser = uid;
    if (!uid) { P.fullState = "guest"; renderAll(); return; }
    if (P.isFull()) { renderAll(); return; }
    P.fullState = "checking"; renderAll();
    if (LT.store && LT.store.fetchOwned) { try { await LT.store.load(); await LT.store.fetchOwned(); } catch (e) { /* the server still decides */ } }
    P.fullState = "unknown";
    P.loadFull(false);
  });
  LT.on("ps5-result", () => { if (LT.currentRoute() === "ps5" && (P.tab === "history" || P.tab === "overview")) renderPanel(P.tab); });

  LT.routes.ps5 = {
    onEnter(param) {
      LT.markRecent("#/ps5", "Lio PS5 Optimizer");
      showTab((param || "overview").split("/")[0]);
      accessLine();
    }
  };
  // Stop reading the controller when the player leaves the page
  window.addEventListener("hashchange", () => { if (LT.currentRoute() !== "ps5") ctl.stop(); });
})(window.LT);
