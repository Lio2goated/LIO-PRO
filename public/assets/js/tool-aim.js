/* =========================================================
   LIO TWEAKS — Lio Aim Optimizer (#/aim)
   Reads the controller live in the browser: calibration, deadzones,
   response curves and sensitivity profiles. The website can't change
   settings inside games or consoles — each profile lists the values to
   enter in the game. Free preview: 1 saved profile. Full version
   (Lio Aim Optimizer, Ultimate Bundle or Pro): unlimited profiles,
   import and export.
   ========================================================= */
(function (LT) {
  const { $, esc } = LT;
  const KEY = "lt_aim_profiles";
  const A = LT.aim = { stop: null, tab: "device", cal: null };
  const pct = (v) => Math.round(v * 100);
  const full = () => !!(LT.store && LT.store.loaded && LT.store.has && LT.store.has("aim"));
  const FREE_LIMIT = 1;

  A.defaults = () => ({
    id: "p" + Date.now().toString(36) + Math.random().toString(36).slice(2, 6), name: "My profile", game: "fortnite",
    left: { inner: 0.08, outer: 0.95, curve: { type: "linear", exponent: 2 } },
    right: { inner: 0.08, outer: 0.95, curve: { type: "exponential", exponent: 1.6 } },
    sens: { look: 6, ads: 5, build: 1.6, edit: 1.6 }, calibration: null, updated: Date.now()
  });
  A.load = () => { try { const v = JSON.parse(localStorage.getItem(KEY) || "[]"); return Array.isArray(v) ? v.filter(A.valid) : []; } catch (e) { return []; } };
  A.saveAll = (list) => { try { localStorage.setItem(KEY, JSON.stringify(list)); return true; } catch (e) { return false; } };
  // Validates and clamps a profile (used for imports too)
  A.valid = (p) => !!(p && typeof p.name === "string" && p.left && p.right && p.sens);
  A.clean = (p) => {
    const n = (v, a, b, d) => { v = Number(v); return Number.isFinite(v) ? Math.min(b, Math.max(a, v)) : d; };
    const stick = (s, d) => ({ inner: n(s?.inner, 0, 0.5, d.inner), outer: n(s?.outer, 0.5, 1, d.outer),
      curve: { type: ["linear", "exponential", "dynamic", "aggressive"].includes(s?.curve?.type) ? s.curve.type : d.curve.type, exponent: n(s?.curve?.exponent, 1, 3, d.curve.exponent) } });
    const d = A.defaults();
    return { id: typeof p.id === "string" && /^[\w-]{1,40}$/.test(p.id) ? p.id : d.id, name: String(p.name || "Profile").slice(0, 40), game: p.game === "generic" ? "generic" : "fortnite",
      left: stick(p.left, d.left), right: stick(p.right, d.right),
      sens: { look: n(p.sens?.look, 1, 10, 6), ads: n(p.sens?.ads, 1, 10, 5), build: n(p.sens?.build, 0.1, 2, 1.6), edit: n(p.sens?.edit, 0.1, 2, 1.6) },
      calibration: p.calibration && typeof p.calibration === "object" ? { leftDrift: n(p.calibration.leftDrift, 0, 1, null), rightDrift: n(p.calibration.rightDrift, 0, 1, null), at: n(p.calibration.at, 0, 9e15, Date.now()) } : null,
      updated: Date.now() };
  };
  A.current = A.defaults();

  // What to type into the game
  A.gameValues = (p) => {
    const curveName = (c) => c.type === "linear" ? "Linear" : "Exponential";
    if (p.game === "fortnite") return [
      ["Left Stick Deadzone", `${pct(p.left.inner)}%`], ["Right Stick Deadzone", `${pct(p.right.inner)}%`],
      ["Look Sensitivity", String(Math.round(p.sens.look))], ["Look Sensitivity (ADS)", String(Math.round(p.sens.ads))],
      ["Build Mode Sensitivity Multiplier", `${p.sens.build.toFixed(1)}x`], ["Edit Mode Sensitivity Multiplier", `${p.sens.edit.toFixed(1)}x`],
      ["Look Input Curve", curveName(p.right.curve)]
    ];
    return [["Left stick deadzone", `${pct(p.left.inner)}%`], ["Right stick deadzone", `${pct(p.right.inner)}%`], ["Outer deadzone / max input", `${pct(p.right.outer)}%`],
      ["Aim response curve", p.right.curve.type === "linear" ? "Linear" : p.right.curve.type === "dynamic" ? "Dynamic / S-curve" : p.right.curve.type === "aggressive" ? "Aggressive / steep start" : "Exponential / standard"],
      ["Look / aim sensitivity", `${Math.round(p.sens.look)} of 10 (scale to your game's range)`]];
  };

  /* ---------- drawing ---------- */
  function drawStick(cv, raw, s) {
    const g = cv.getContext("2d"), W = cv.width, H = cv.height, r = W / 2 - 8, cx = W / 2, cy = H / 2;
    g.clearRect(0, 0, W, H);
    g.strokeStyle = "#2d2440"; g.lineWidth = 2; g.beginPath(); g.arc(cx, cy, r, 0, 7); g.stroke();
    g.fillStyle = "rgba(139,61,255,.18)"; g.beginPath(); g.arc(cx, cy, r * s.inner, 0, 7); g.fill();
    g.strokeStyle = "rgba(192,132,252,.5)"; g.setLineDash([4, 4]); g.beginPath(); g.arc(cx, cy, r * s.outer, 0, 7); g.stroke(); g.setLineDash([]);
    if (raw) {
      const out = LT.pad.process(raw[0], raw[1], s);
      g.fillStyle = "#777"; g.beginPath(); g.arc(cx + raw[0] * r, cy + raw[1] * r, 5, 0, 7); g.fill();
      g.fillStyle = "#c084fc"; g.shadowColor = "#8b3dff"; g.shadowBlur = 12; g.beginPath(); g.arc(cx + out.x * r, cy + out.y * r, 7, 0, 7); g.fill(); g.shadowBlur = 0;
    }
  }
  function drawCurve(cv, s, rawMag) {
    const g = cv.getContext("2d"), W = cv.width, H = cv.height, p = 14;
    g.clearRect(0, 0, W, H);
    g.strokeStyle = "#2a2a2a"; g.lineWidth = 1; g.strokeRect(p, p, W - 2 * p, H - 2 * p);
    g.strokeStyle = "#444"; g.setLineDash([3, 4]); g.beginPath(); g.moveTo(p, H - p); g.lineTo(W - p, p); g.stroke(); g.setLineDash([]);
    g.strokeStyle = "#c084fc"; g.lineWidth = 2.5; g.shadowColor = "#8b3dff"; g.shadowBlur = 8; g.beginPath();
    for (let i = 0; i <= 100; i++) { const m = i / 100, o = LT.pad.process(m, 0, s).mag; const X = p + m * (W - 2 * p), Y = H - p - o * (H - 2 * p); i ? g.lineTo(X, Y) : g.moveTo(X, Y); }
    g.stroke(); g.shadowBlur = 0;
    if (rawMag != null) { const o = LT.pad.process(rawMag, 0, s).mag; g.fillStyle = "#fff"; g.beginPath(); g.arc(p + rawMag * (W - 2 * p), H - p - o * (H - 2 * p), 4, 0, 7); g.fill(); }
    g.fillStyle = "#9b9b9b"; g.font = "11px Inter, Arial"; g.fillText("stick movement →", W - p - 100, H - 2); g.save(); g.translate(10, p + 70); g.rotate(-Math.PI / 2); g.fillText("output →", 0, 0); g.restore();
  }

  /* ---------- page ---------- */
  function render() {
    const root = $("#aimRoot"); if (!root) return;
    const isFull = full();
    root.innerHTML = `
      <div class="notice">${isFull ? "<b>Full version.</b> Unlimited profiles, import and export." : `<b>Free preview.</b> Everything works; you can save ${FREE_LIMIT} profile. The full version (<a href="#/store/lio-aim-optimizer">Lio Aim Optimizer</a>, also in the Ultimate Bundle and Pro) adds unlimited profiles, import and export.`}
        The website reads your controller but can't change settings inside games or consoles — copy the values from <b>Use in game</b> into your game.</div>
      <div class="aim-status" id="aimStatus" aria-live="polite"></div>
      <div class="ps5-tabs" role="tablist" id="aimTabs">${[["device", "Controller"], ["calibrate", "Calibrate"], ["sticks", "Deadzones & curves"], ["sens", "Sensitivity"], ["profiles", "Profiles"], ["use", "Use in game"]]
        .map(([k, n]) => `<button type="button" class="ps5-tab${k === A.tab ? " active" : ""}" role="tab" aria-selected="${k === A.tab}" data-aimtab="${k}">${n}</button>`).join("")}</div>
      <div id="aimPanel"></div>`;
    root.querySelectorAll("[data-aimtab]").forEach(b => b.addEventListener("click", () => { A.tab = b.dataset.aimtab; render(); }));
    panel();
  }
  function status(p) {
    const el = $("#aimStatus"); if (!el) return;
    const i = LT.pad.info(p);
    el.innerHTML = i ? `<span class="oc-tag good">Connected</span> <b>${esc(i.name)}</b> <span class="muted small">· ${esc(i.kindName)}${i.standard ? "" : " · non-standard layout"}</span>`
      : `<span class="oc-tag na">No controller</span> <span class="muted small">${LT.pad.supported() ? "Connect a controller and press any button on it." : "This browser can't read controllers. Use Chrome, Edge or Firefox on a computer."}</span>`;
  }
  function slider(id, label, val, min, max, step, fmt) {
    return `<label class="aim-slider" for="${id}"><span>${label}</span><b id="${id}V">${fmt(val)}</b><input type="range" id="${id}" min="${min}" max="${max}" step="${step}" value="${val}"></label>`;
  }
  function panel() {
    const el = $("#aimPanel"), p = A.current;
    if (A.stop) { A.stop(); A.stop = null; }
    if (A.tab === "device") {
      el.innerHTML = `<div class="oc-two"><div class="card"><h3>Your controller</h3><table class="oc-table" id="aimDev"></table>
        <p class="small muted">Only what the browser reports. Browsers show a controller after you press a button with this page open.</p></div>
        <div class="card"><h3>Compatibility</h3><ul class="feature-list compat">
          <li>Works in Chrome, Edge and Firefox on Windows, Mac and Chromebook, with Xbox, PlayStation, Switch Pro and most USB/Bluetooth controllers.</li>
          <li>Not inside PS5 or Xbox: console browsers can't read controllers. Use a phone or computer, then enter the values on your console.</li>
          <li>Changes apply where you type them: in your game's controller settings.</li></ul></div></div>`;
      A.stop = LT.pad.watch((pad) => {
        status(pad);
        const i = LT.pad.info(pad), t = $("#aimDev"); if (!t) return;
        const row = (k, v, na) => `<tr><th>${k}</th><td${na ? ' class="na"' : ""}>${v}</td></tr>`;
        t.innerHTML = i ? row("Name", esc(i.name)) + row("Type", esc(i.kindName)) + row("Layout", i.standard ? "Standard (button names below are reliable)" : "Non-standard — button names may not match", !i.standard) +
          row("Sticks / buttons", `${Math.floor(i.axes / 2)} sticks, ${i.buttons} buttons`) + row("Vibration", i.vibration ? "Supported in this browser" : "Not available in this browser", !i.vibration) +
          row("Left stick now", `${pct(pad.axes[0] || 0)}%, ${pct(pad.axes[1] || 0)}%`) + row("Right stick now", `${pct(pad.axes[2] || 0)}%, ${pct(pad.axes[3] || 0)}%`)
          : row("Status", "No controller detected yet", true);
      });
    } else if (A.tab === "calibrate") {
      const c = p.calibration;
      el.innerHTML = `<div class="oc-two"><div class="card"><h3>1. Resting drift</h3><p class="muted">Put the controller down and don't touch the sticks. Lio measures how far they move on their own for 3 seconds.</p>
          <button type="button" class="btn" id="aimDrift">Measure drift</button><p class="msg" id="aimDriftMsg"></p></div>
        <div class="card"><h3>2. Full range</h3><p class="muted">Rotate both sticks slowly around their edge for 5 seconds.</p>
          <button type="button" class="btn" id="aimRange">Measure range</button><p class="msg" id="aimRangeMsg"></p></div></div>
        <div class="card" id="aimCalRes">${c ? calText(c) : '<p class="muted">No calibration saved in this profile yet.</p>'}</div>`;
      A.stop = LT.pad.watch(status);
      $("#aimDrift").addEventListener("click", (e) => measure(e.currentTarget, 3000, "drift"));
      $("#aimRange").addEventListener("click", (e) => measure(e.currentTarget, 5000, "range"));
    } else if (A.tab === "sticks") {
      const st = (side) => `<div class="card aim-stick"><h3>${side === "left" ? "Left stick (movement)" : "Right stick (aim)"}</h3>
        <div class="aim-viz"><canvas width="180" height="180" id="aimCv_${side}" aria-label="${side} stick preview: grey dot is the raw stick, purple is after your settings"></canvas><canvas width="220" height="180" id="aimCurve_${side}" aria-label="${side} response curve"></canvas></div>
        ${slider(`aimIn_${side}`, "Inner deadzone", pct(p[side].inner), 0, 50, 1, v => v + "%")}
        ${slider(`aimOut_${side}`, "Outer deadzone (full output at)", pct(p[side].outer), 55, 100, 1, v => v + "%")}
        <label for="aimCt_${side}">Response curve</label><select id="aimCt_${side}">${[["linear", "Linear — output matches movement"], ["exponential", "Exponential — finer control near the centre"], ["dynamic", "Dynamic (S-curve) — fine at centre and edge"], ["aggressive", "Aggressive — faster start"]].map(([v, n]) => `<option value="${v}"${p[side].curve.type === v ? " selected" : ""}>${n}</option>`).join("")}</select>
        ${slider(`aimEx_${side}`, "Curve strength", p[side].curve.exponent, 1, 3, 0.1, v => Number(v).toFixed(1))}</div>`;
      el.innerHTML = `${p.calibration ? `<p class="small muted">Measured drift: left ${pct(p.calibration.leftDrift ?? 0)}%, right ${pct(p.calibration.rightDrift ?? 0)}%. Keep the inner deadzone at or above it.</p>` : '<p class="small muted">Tip: run <b>Calibrate</b> first to see the smallest deadzone your sticks need.</p>'}
        <div class="oc-two">${st("left")}${st("right")}</div>`;
      for (const side of ["left", "right"]) {
        const bind = (id, fn) => $(id).addEventListener("input", (e) => { fn(e.target.value); $(id + "V").textContent = id.includes("Ex") ? Number(e.target.value).toFixed(1) : e.target.value + "%"; dirty(); });
        bind(`#aimIn_${side}`, v => { p[side].inner = v / 100; if (p[side].outer <= p[side].inner + 0.05) p[side].outer = Math.min(1, p[side].inner + 0.05); });
        bind(`#aimOut_${side}`, v => { p[side].outer = Math.max(v / 100, p[side].inner + 0.05); });
        bind(`#aimEx_${side}`, v => { p[side].curve.exponent = Number(v); });
        $(`#aimCt_${side}`).addEventListener("change", (e) => { p[side].curve.type = e.target.value; dirty(); });
      }
      A.stop = LT.pad.watch((pad) => {
        status(pad);
        for (const side of ["left", "right"]) {
          const raw = pad ? (side === "left" ? [pad.axes[0] || 0, pad.axes[1] || 0] : [pad.axes[2] || 0, pad.axes[3] || 0]) : null;
          const a = $(`#aimCv_${side}`), b = $(`#aimCurve_${side}`); if (!a || !b) return;
          drawStick(a, raw, p[side]); drawCurve(b, p[side], raw ? Math.min(1, Math.hypot(raw[0], raw[1])) : null);
        }
      });
    } else if (A.tab === "sens") {
      el.innerHTML = `<div class="card"><h3>Sensitivity profile</h3>
        <label for="aimGame">Game</label><select id="aimGame"><option value="fortnite"${p.game === "fortnite" ? " selected" : ""}>Fortnite</option><option value="generic"${p.game === "generic" ? " selected" : ""}>Other game (general values)</option></select>
        ${slider("aimLook", "Look sensitivity", p.sens.look, 1, 10, 1, v => v)}${slider("aimAds", "Aim-down-sights (ADS) sensitivity", p.sens.ads, 1, 10, 1, v => v)}
        ${p.game === "fortnite" ? slider("aimBuild", "Build mode multiplier", p.sens.build, 0.1, 2, 0.1, v => Number(v).toFixed(1) + "x") + slider("aimEdit", "Edit mode multiplier", p.sens.edit, 0.1, 2, 0.1, v => Number(v).toFixed(1) + "x") : ""}
        <p class="small muted">Start lower than feels fast: raise look sensitivity one step at a time until you can turn 180° comfortably, then set ADS a little lower for precise aim. There's no single "best" number.</p></div>`;
      $("#aimGame").addEventListener("change", (e) => { p.game = e.target.value; dirty(); panel(); });
      const bind = (id, k, f) => { const i = $(id); if (i) i.addEventListener("input", (e) => { p.sens[k] = Number(e.target.value); $(id + "V").textContent = f(e.target.value); dirty(); }); };
      bind("#aimLook", "look", v => v); bind("#aimAds", "ads", v => v); bind("#aimBuild", "build", v => Number(v).toFixed(1) + "x"); bind("#aimEdit", "edit", v => Number(v).toFixed(1) + "x");
      A.stop = LT.pad.watch(status);
    } else if (A.tab === "profiles") {
      const list = A.load(), isFull = full();
      el.innerHTML = `<div class="oc-two"><div class="card"><h3>Current profile</h3>
          <label for="aimName">Name</label><input id="aimName" maxlength="40" value="${esc(p.name)}">
          <div class="btn-row"><button type="button" class="btn" id="aimSave">Save profile</button><button type="button" class="btn ghost" id="aimNew">New profile</button></div>
          <p class="msg" id="aimMsg"></p></div>
        <div class="card"><h3>Saved profiles <span class="muted small">(${list.length}${isFull ? "" : ` of ${FREE_LIMIT}`})</span></h3>
          <div class="profile-list" id="aimList">${list.length ? list.map(x => `<div class="profile-item" data-pid="${esc(x.id)}"><div><div class="p-name">${esc(x.name)}</div><div class="p-meta">${x.game === "fortnite" ? "Fortnite" : "Other game"} · deadzones ${pct(x.left.inner)}% / ${pct(x.right.inner)}%</div></div>
            <div class="btn-row"><button type="button" class="btn small" data-aim="load">Load</button><button type="button" class="btn small ghost" data-aim="del">Delete</button></div></div>`).join("") : '<p class="muted small">No saved profiles yet.</p>'}</div>
          <div class="btn-row"><button type="button" class="btn small ghost" id="aimExport"${isFull ? "" : " disabled"}>Export all</button><label class="btn small ghost${isFull ? "" : " disabled"}" for="aimImport">Import<input type="file" id="aimImport" accept="application/json,.json" hidden${isFull ? "" : " disabled"}></label></div>
          ${isFull ? "" : '<p class="small muted">Import and export are in the full version.</p>'}<textarea id="aimExportBox" class="hidden" readonly rows="5" aria-label="Exported profiles"></textarea></div></div>`;
      $("#aimName").addEventListener("input", (e) => { p.name = e.target.value.slice(0, 40); });
      $("#aimSave").addEventListener("click", save);
      $("#aimNew").addEventListener("click", () => { A.current = A.defaults(); LT.toast("New profile with default values."); panel(); });
      $("#aimList").addEventListener("click", (e) => {
        const b = e.target.closest("[data-aim]"); if (!b) return;
        const id = b.closest("[data-pid]").dataset.pid, all = A.load();
        if (b.dataset.aim === "load") { const x = all.find(q => q.id === id); if (x) { A.current = A.clean(x); A.current.id = x.id; LT.toast(`Loaded "${x.name}".`); panel(); } }
        if (b.dataset.aim === "del") { if (!confirmDel(all.find(q => q.id === id))) return; A.saveAll(all.filter(q => q.id !== id)); LT.toast("Profile deleted."); panel(); }
      });
      $("#aimExport").addEventListener("click", () => { if (!full()) return; const box = $("#aimExportBox"); box.value = JSON.stringify({ format: "lio-aim-profiles", version: 1, profiles: A.load() }, null, 1); box.classList.remove("hidden"); box.select(); try { navigator.clipboard.writeText(box.value); LT.toast("Copied to the clipboard."); } catch (err) { /* text is selected */ } });
      $("#aimImport").addEventListener("change", (e) => importFile(e.target.files[0]));
      A.stop = LT.pad.watch(status);
    } else if (A.tab === "use") {
      el.innerHTML = `<div class="card"><h3>Use in game: ${esc(p.name)}</h3><p class="muted">${p.game === "fortnite" ? "Fortnite › Settings › Controller (Controller Sensitivity and Controller Deadzone; turn on Advanced Options for the input curve). Menu names can change between Fortnite seasons." : "Open your game's controller settings and enter these values. Ranges differ between games."}</p>
        <table class="oc-table" id="aimUse">${A.gameValues(p).map(([k, v]) => `<tr><th>${esc(k)}</th><td>${esc(v)}</td></tr>`).join("")}</table>
        <div class="btn-row"><button type="button" class="btn" id="aimCopy">Copy values</button></div>
        <p class="small muted">Lio Tweaks can't change these for you: games and consoles don't let websites change their settings. A DualSense Edge or Xbox Elite controller also has its own stick deadzone and curve settings in its console profiles.</p></div>`;
      $("#aimCopy").addEventListener("click", () => { const t = A.gameValues(p).map(([k, v]) => `${k}: ${v}`).join("\n"); try { navigator.clipboard.writeText(t); LT.toast("Copied."); } catch (e) { LT.toast("Couldn't copy — select the table instead.", "err"); } });
      A.stop = LT.pad.watch(status);
    }
  }
  function confirmDel(x) { return !!x && window.confirm(`Delete the profile "${x.name}"?`); }
  function calText(c) {
    const rec = (d) => d == null ? "—" : `${pct(LT.pad.recommendDeadzone(d))}%`;
    return `<h3>Calibration result</h3><table class="oc-table"><tr><th>Left stick resting drift</th><td>${c.leftDrift == null ? "Not measured" : pct(c.leftDrift) + "%"}</td></tr><tr><th>Right stick resting drift</th><td>${c.rightDrift == null ? "Not measured" : pct(c.rightDrift) + "%"}</td></tr>
      <tr><th>Smallest safe inner deadzone</th><td>Left ${rec(c.leftDrift)} · Right ${rec(c.rightDrift)}</td></tr>${c.range ? `<tr><th>Range</th><td>${esc(c.range)}</td></tr>` : ""}</table>
      ${(c.leftDrift ?? 0) > 0.15 || (c.rightDrift ?? 0) > 0.15 ? '<p class="small y">That much drift usually means a worn stick. A deadzone hides it, but the stick may need repair or replacement.</p>' : ""}
      <div class="btn-row"><button type="button" class="btn small" id="aimApplyCal">Use these deadzones</button></div>`;
  }
  async function measure(btn, ms, kind) {
    const msgEl = $(kind === "drift" ? "#aimDriftMsg" : "#aimRangeMsg");
    if (!LT.pad.first()) { LT.msg(msgEl, "No controller detected. Connect one and press a button.", "err"); return; }
    LT.busy(btn, true, kind === "drift" ? "Hands off…" : "Rotate both sticks…");
    const L = [], R = [], t0 = performance.now();
    await new Promise(res => { const stop = LT.pad.watch((p) => { if (p) { L.push([p.axes[0] || 0, p.axes[1] || 0]); R.push([p.axes[2] || 0, p.axes[3] || 0]); } if (performance.now() - t0 >= ms) { stop(); res(); } }); });
    LT.busy(btn, false);
    if (!L.length) { LT.msg(msgEl, "The controller disconnected. Try again.", "err"); return; }
    const c = A.current.calibration || { leftDrift: null, rightDrift: null };
    if (kind === "drift") { c.leftDrift = LT.pad.restDrift(L); c.rightDrift = LT.pad.restDrift(R); LT.msg(msgEl, `Left ${pct(c.leftDrift)}%, right ${pct(c.rightDrift)}%.`, "ok"); }
    else {
      const l = LT.pad.range(L), r = LT.pad.range(R);
      const word = (x) => x.covered < 12 ? "not fully rotated — try again, slower" : x.min > 0.9 ? "reaches the edge all the way round" : `weakest direction reaches ${pct(x.min)}%`;
      c.range = `Left: ${word(l)}. Right: ${word(r)}.`; LT.msg(msgEl, c.range, l.covered < 12 || r.covered < 12 ? "err" : "ok");
      if (l.covered >= 12 && r.covered >= 12 && Math.min(l.min, r.min) < 0.95) { const o = Math.max(0.6, Math.floor(Math.min(l.min, r.min) * 100) / 100); A.current.left.outer = Math.max(A.current.left.inner + 0.05, Math.min(A.current.left.outer, o)); A.current.right.outer = Math.max(A.current.right.inner + 0.05, Math.min(A.current.right.outer, o)); c.range += ` Outer deadzone set to ${pct(o)}% so you still reach full output.`; }
    }
    c.at = Date.now(); A.current.calibration = c; dirty();
    $("#aimCalRes").innerHTML = calText(c);
    $("#aimApplyCal").addEventListener("click", () => {
      if (c.leftDrift != null) { A.current.left.inner = LT.pad.recommendDeadzone(c.leftDrift); A.current.left.outer = Math.max(A.current.left.outer, A.current.left.inner + 0.05); }
      if (c.rightDrift != null) { A.current.right.inner = LT.pad.recommendDeadzone(c.rightDrift); A.current.right.outer = Math.max(A.current.right.outer, A.current.right.inner + 0.05); }
      dirty(); LT.toast("Deadzones updated. Check them on the Deadzones & curves tab, then save the profile.");
    });
  }
  let unsaved = false;
  function dirty() { unsaved = true; }
  function save() {
    const list = A.load(), p = A.clean(A.current); p.id = A.current.id;
    const i = list.findIndex(x => x.id === p.id);
    if (i < 0 && !full() && list.length >= FREE_LIMIT) { LT.msg("#aimMsg", `The free preview saves ${FREE_LIMIT} profile. Replace it by loading it first, or get the full version for unlimited profiles.`, "err"); return; }
    if (i >= 0) list[i] = p; else list.push(p);
    if (!A.saveAll(list)) { LT.msg("#aimMsg", "This browser blocked saving (private mode or storage full).", "err"); return; }
    unsaved = false; panel(); LT.msg("#aimMsg", `Saved "${p.name}" on this device.`, "ok");
  }
  A.importText = (text) => {
    let data; try { data = JSON.parse(text); } catch (e) { return { ok: false, error: "That file isn't a Lio Aim Optimizer export." }; }
    const arr = Array.isArray(data) ? data : data?.profiles;
    if (!Array.isArray(arr) || data?.format && data.format !== "lio-aim-profiles") return { ok: false, error: "That file isn't a Lio Aim Optimizer export." };
    const good = arr.filter(A.valid).slice(0, 100).map(x => { const c = A.clean(x); return c; });
    if (!good.length) return { ok: false, error: "No valid profiles in that file." };
    const list = A.load(), ids = new Set(list.map(x => x.id));
    for (const g of good) { if (ids.has(g.id)) g.id = g.id + "-" + Math.random().toString(36).slice(2, 5); list.push(g); }
    return A.saveAll(list) ? { ok: true, count: good.length } : { ok: false, error: "This browser blocked saving." };
  };
  function importFile(f) {
    if (!f || !full()) return;
    if (f.size > 200000) { LT.toast("That file is too big to be a profile export.", "err"); return; }
    const r = new FileReader();
    r.onload = () => { const res = A.importText(String(r.result)); if (res.ok) { LT.toast(`Imported ${res.count} profile(s).`); panel(); } else LT.toast(res.error, "err"); };
    r.readAsText(f);
  }

  LT.on("entitlements", () => { if (LT.currentRoute() === "aim") render(); });
  window.addEventListener("beforeunload", (e) => { if (unsaved && LT.currentRoute() === "aim") { e.preventDefault(); e.returnValue = ""; } });
  LT.routes.aim = { onEnter() { LT.markRecent("#/aim", "Lio Aim Optimizer"); render(); }, onLeave() { if (A.stop) A.stop(); } };
  window.addEventListener("hashchange", () => { if (LT.currentRoute() !== "aim" && A.stop) { A.stop(); A.stop = null; } });
})(window.LT);
