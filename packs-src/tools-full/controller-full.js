// Lio Controller Optimizer — FULL VERSION (served only by /api/tool-full?tool=controller to owners and Pro).
// Adds: trigger range test, vibration test, recommended deadzones and the settings checklist.
(function (LT) {
  const C = LT.ctrlopt, pct = (v) => Math.round(v * 100);
  C.registerFull({
    version: 1,
    // called on every controller poll while the page is open
    onPad(p, res, $) {
      const l = (p.buttons[6] && p.buttons[6].value) || 0, r = (p.buttons[7] && p.buttons[7].value) || 0;
      res.trig.l = Math.max(res.trig.l, l); res.trig.r = Math.max(res.trig.r, r);
      $("#coL2").style.width = pct(l) + "%"; $("#coR2").style.width = pct(r) + "%"; $("#coL2v").textContent = pct(l) + "%"; $("#coR2v").textContent = pct(r) + "%";
      if (res.trig.l > 0 || res.trig.r > 0) $("#coTrigRes").textContent = `Highest: L2 ${pct(res.trig.l)}%, R2 ${pct(res.trig.r)}%. ${res.trig.l >= 0.95 && res.trig.r >= 0.95 ? "Both triggers reach full range." : "A trigger that never reaches about 95% may be worn or have a trigger stop on."}`;
    },
    async vibrate(p) {
      if (!(p.vibrationActuator && p.vibrationActuator.playEffect)) return { ok: false, text: "This browser can't make this controller vibrate (Firefox, Safari and some controllers don't support it). That doesn't mean the motors are broken." };
      try { await p.vibrationActuator.playEffect("dual-rumble", { duration: 600, strongMagnitude: 0.8, weakMagnitude: 0.5 }); return { ok: true, text: "Sent a 0.6-second rumble. Did you feel it? If not, check the controller's vibration setting." }; }
      catch (e) { return { ok: false, text: "The browser refused the vibration request." }; }
    },
    recommend(d) {
      const rl = LT.pad.recommendDeadzone(d.left), rr = LT.pad.recommendDeadzone(d.right);
      return `<div class="card"><h3>Recommended settings</h3><table class="oc-table"><tr><th>Left stick deadzone</th><td>${pct(rl)}%</td></tr><tr><th>Right stick deadzone</th><td>${pct(rr)}%</td></tr></table>
      <p class="small muted">The smallest deadzone that hides the drift measured just now. Lower = more responsive; if the camera or character still moves on its own, raise it by 1–2%.${Math.max(d.left, d.right) >= 0.12 ? " Strong drift usually needs a repair or replacement stick — a deadzone only hides it." : ""}</p>
      <h3>Checklist</h3><ul class="feature-list"><li>Fortnite › Settings › Controller › Controller Deadzone: enter the deadzones above.</li><li>Update the controller: PS5 Settings › Accessories › Controllers, or the Xbox Accessories app on Xbox/PC.</li><li>Use a cable when testing; low battery can cause input dropouts on some controllers.</li><li>Clean around the sticks with compressed air if the result changes a lot between tests.</li></ul>
      <a class="btn small ghost" href="#/aim">Fine-tune curves and sensitivity in Lio Aim Optimizer</a></div>`;
    }
  });
})(LT);
