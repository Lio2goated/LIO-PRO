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
  const full = () => !!(LT.store && LT.store.loaded && LT.store.has && LT.store.has("controller"));

  C.verdict = (d) => d == null ? null : d < 0.05 ? { lvl: "good", word: "No drift" } : d < 0.12 ? { lvl: "check", word: "Slight drift" } : { lvl: "bad", word: "Strong drift" };

  function render() {
    const root = $("#coRoot"); if (!root) return;
    const isFull = full();
    root.innerHTML = `
      <div class="notice">${isFull ? "<b>Full version.</b> All tests and recommendations." : '<b>Free preview:</b> drift and button tests. The full version (<a href="#/store/lio-controller-optimizer">Lio Controller Optimizer</a>, also in the Ultimate Bundle and Pro) adds trigger and vibration tests, recommended deadzones and the settings checklist.'}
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
      if (full()) {
        const l = p.buttons[6]?.value || 0, r = p.buttons[7]?.value || 0;
        C.res.trig.l = Math.max(C.res.trig.l, l); C.res.trig.r = Math.max(C.res.trig.r, r);
        $("#coL2").style.width = pct(l) + "%"; $("#coR2").style.width = pct(r) + "%"; $("#coL2v").textContent = pct(l) + "%"; $("#coR2v").textContent = pct(r) + "%";
        if (C.res.trig.l > 0 || C.res.trig.r > 0) $("#coTrigRes").textContent = `Highest: L2 ${pct(C.res.trig.l)}%, R2 ${pct(C.res.trig.r)}%. ${C.res.trig.l >= 0.95 && C.res.trig.r >= 0.95 ? "Both triggers reach full range." : "A trigger that never reaches about 95% may be worn or have a trigger stop on."}`;
      }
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
    const rl = LT.pad.recommendDeadzone(d.left), rr = LT.pad.recommendDeadzone(d.right);
    r.innerHTML = `<div class="card"><h3>Recommended settings</h3><table class="oc-table"><tr><th>Left stick deadzone</th><td>${pct(rl)}%</td></tr><tr><th>Right stick deadzone</th><td>${pct(rr)}%</td></tr></table>
      <p class="small muted">The smallest deadzone that hides the drift measured just now. Lower = more responsive; if the camera or character still moves on its own, raise it by 1–2%.${Math.max(d.left, d.right) >= 0.12 ? " Strong drift usually needs a repair or replacement stick — a deadzone only hides it." : ""}</p>
      <h3>Checklist</h3><ul class="feature-list"><li>Fortnite › Settings › Controller › Controller Deadzone: enter the deadzones above.</li><li>Update the controller: PS5 Settings › Accessories › Controllers, or the Xbox Accessories app on Xbox/PC.</li><li>Use a cable when testing; low battery can cause input dropouts on some controllers.</li><li>Clean around the sticks with compressed air if the result changes a lot between tests.</li></ul>
      <a class="btn small ghost" href="#/aim">Fine-tune curves and sensitivity in Lio Aim Optimizer</a></div>`;
  }
  async function vib() {
    const p = LT.pad.first(), m = $("#coVibMsg");
    if (!p) { LT.msg(m, "No controller detected.", "err"); return; }
    if (!(p.vibrationActuator && p.vibrationActuator.playEffect)) { LT.msg(m, "This browser can't make this controller vibrate (Firefox and some controllers don't support it). That doesn't mean the motors are broken.", "err"); return; }
    try { await p.vibrationActuator.playEffect("dual-rumble", { duration: 600, strongMagnitude: 0.8, weakMagnitude: 0.5 }); LT.msg(m, "Sent a 0.6-second rumble. Did you feel it? If not, check the controller's vibration setting.", "ok"); }
    catch (e) { LT.msg(m, "The browser refused the vibration request.", "err"); }
  }
  LT.on("entitlements", () => { if (LT.currentRoute() === "controller-optimizer") render(); });
  window.addEventListener("hashchange", () => { if (LT.currentRoute() !== "controller-optimizer" && C.stop) { C.stop(); C.stop = null; } });
  LT.routes["controller-optimizer"] = { onEnter() { LT.markRecent("#/controller-optimizer", "Lio Controller Optimizer"); render(); } };
})(window.LT);
