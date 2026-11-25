/* =========================================================
   LIO TWEAKS — Lio Controller Optimizer (#/controller-optimizer)
   Browser health check: stick drift, buttons, triggers, vibration, then
   recommended deadzones and a settings checklist. Free preview: drift and
   button test. Full version (Lio Controller Optimizer, Ultimate Bundle or Pro):
   trigger and vibration tests, recommendations and the checklist.
   It reports problems; it can't repair hardware.
   ========================================================= */
(function (LT) {
  const { $, esc } = LT;
  const C = LT.ctrlopt = { stop: null, res: {} };
  const pct = (v) => Math.round(v * 100);
  const full = () => !!C.fullApi;   // set only when the server sent the full version (see tool-full.js)
  C.registerFull = (api) => { C.fullApi = api; };

  C.verdict = (d) => d == null ? null : d < 0.05 ? { lvl: "good", word: "No drift" } : d < 0.12 ? { lvl: "check", word: "Slight drift" } : { lvl: "bad", word: "Strong drift" };

  function render() {
    const root = $("#coRoot"); if (!root) return;
    const isFull = full();
    root.innerHTML = `
      <div class="notice">${LT.toolFull.notice("controller", "All tests and recommendations.", "Drift and button tests are free. The full version adds trigger and vibration tests, recommended deadzones and the settings checklist.")}
        Tests run in this browser; they can't repair a controller or change console settings.</div>
      <div class="aim-status" id="coStatus" aria-live="polite"></div>
      <div class="oc-two">
        <div class="card"><h3>1. Stick drift</h3><p class="muted">Put the controller down. Don't touch the sticks for 3 seconds.</p><button type="button" class="btn" id="coDrift">Test drift</button><div id="coDriftRes"></div></div>
        <div class="card"><h3>2. Buttons</h3><p class="muted">Press every button once. Each one lights up when the browser sees it.</p><div class="co-buttons" id="coBtns">${LT.pad.BUTTONS.map((n, i) => `<span class="co-btn" data-b="${i}">${esc(n)}</span>`).join("")}</div><p class="small muted" id="coBtnCount"></p></div>
        <div class="card${isFull ? "" : " co-locked"}"><h3>3. Triggers ${isFull ? "" : '<span class="badge">Full</span>'}</h3><p class="muted">Pull both triggers all the way, then let go.</p>
          <div class="co-trig"><span>L2 / LT</span><div class="ps-progress"><div class="ps-bar" id="coL2"></div></div><b id="coL2v">0%</b></div>
          <div class="co-trig"><span>R2 / RT</span><div class="ps-progress"><div class="ps-bar" id="coR2"></div></div><b id="coR2v">0%</b></div><p class="small" id="coTrigRes"></p></div>
        <div class="card${isFull ? "" : " co-locked"}"><h3>4. Vibration ${isFull ? "" : '<span class="badge">Full</span>'}</h3><p class="muted">Plays a short rumble if this browser supports it.</p><button type="button" class="btn" id="coVib"${isFull ? "" : " disabled"}>Test vibration</button><p class="msg" id="coVibMsg"></p></div>
      </div>
      <div id="coReco"></div>`;
    LT.toolFull.bind(root, "controller", render);
    $("#coDrift").addEventListener("click", drift);
    $("#coVib").addEventListener("click", vib);
    C.res.pressed = new Set(); C.res.trig = { l: 0, r: 0 };
    if (C.stop) C.stop();
    C.stop = LT.pad.watch((p) => {
      const i = LT.pad.info(p), st = $("#coStatus"); if (!st) return;
      st.innerHTML = i ? `<span class="oc-tag good">Connected</span> <b>${esc(i.name)}</b> <span class="muted small">· ${esc(i.kindName)}${i.standard ? "" : " · non-standard layout: button names may not match"}</span>` : `<span class="oc-tag na">No controller</span> <span class="muted small">Connect a controller and press any button.</span>`;
      if (!p) return;
      (p.buttons || []).forEach((b, k) => { if (b && (b.pressed || b.value > 0.5) && k < LT.pad.BUTTONS.length && !C.res.pressed.has(k)) { C.res.pressed.add(k); const el = document.querySelector(`#coBtns [data-b="${k}"]`); if (el) el.classList.add("on"); } });
      $("#coBtnCount").textContent = `${C.res.pressed.size} of ${LT.pad.BUTTONS.length} buttons seen.`;
      if (full()) C.fullApi.onPad(p, C.res, $);
    });
    if (C.res.drift) showDrift();
  }
  async function drift(e) {
    const btn = e.currentTarget;
    if (!LT.pad.first()) { $("#coDriftRes").innerHTML = '<p class="msg err">No controller detected. Connect one and press a button.</p>'; return; }
    LT.busy(btn, true, "Hands off…");
    const L = [], R = [], t0 = performance.now();
    await new Promise(res => { const stop = LT.pad.watch((p) => { if (p) { L.push([p.axes[0] || 0, p.axes[1] || 0]); R.push([p.axes[2] || 0, p.axes[3] || 0]); } if (performance.now() - t0 >= 3000) { stop(); res(); } }); });
    LT.busy(btn, false);
    C.res.drift = { left: LT.pad.restDrift(L), right: LT.pad.restDrift(R) };
    showDrift();
  }
  function showDrift() {
    const d = C.res.drift, vl = C.verdict(d.left), vr = C.verdict(d.right);
    const tag = (v) => `<span class="oc-tag ${v.lvl}">${esc(v.word)}</span>`;
    $("#coDriftRes").innerHTML = `<table class="oc-table"><tr><th>Left stick</th><td>${pct(d.left)}% ${tag(vl)}</td></tr><tr><th>Right stick</th><td>${pct(d.right)}% ${tag(vr)}</td></tr></table>`;
    const r = $("#coReco");
    if (!full()) { r.innerHTML = `<div class="card co-locked"><h3>Recommended settings <span class="badge">Full</span></h3><p class="muted">The full version turns your result into the smallest safe deadzone for each stick and a settings checklist for your game.</p><a class="btn small" href="#/store/lio-controller-optimizer">See Lio Controller Optimizer</a></div>`; return; }
    r.innerHTML = C.fullApi.recommend(d);
  }
  async function vib() {
    const p = LT.pad.first(), m = $("#coVibMsg");
    if (!full()) return;
    if (!p) { LT.msg(m, "No controller detected.", "err"); return; }
    const r = await C.fullApi.vibrate(p); LT.msg(m, r.text, r.ok ? "ok" : "err");
  }
  const refresh = async () => { if (LT.currentRoute() !== "controller-optimizer") return; render(); await LT.toolFull.load("controller"); if (LT.currentRoute() === "controller-optimizer") render(); };
  LT.on("entitlements", refresh); LT.on("auth", refresh);
  window.addEventListener("hashchange", () => { if (LT.currentRoute() !== "controller-optimizer" && C.stop) { C.stop(); C.stop = null; } });
  LT.routes["controller-optimizer"] = { onEnter() { LT.markRecent("#/controller-optimizer", "Lio Controller Optimizer"); refresh(); } };
})(window.LT);
