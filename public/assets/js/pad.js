/* =========================================================
   LIO TWEAKS — shared controller helpers (Gamepad API)
   Used by Lio Aim Optimizer, Lio Controller Optimizer and Lio Macro Studio.
   Only reads what the browser reports. Browsers only show a controller
   after a button is pressed while the page is open.
   ========================================================= */
(function (LT) {
  const PAD = LT.pad = {};
  // Copy text; works when the clipboard is blocked (Safari/Firefox permissions) by leaving the text selected
  LT.copyText = (text, ok = "Copied to the clipboard.", fail = "Select the text and copy it.") => {
    try { if (navigator.clipboard && navigator.clipboard.writeText) { navigator.clipboard.writeText(text).then(() => LT.toast(ok), () => LT.toast(fail, "err")); return; } } catch (e) { /* fall through */ }
    LT.toast(fail, "err");
  };
  PAD.supported = () => typeof navigator.getGamepads === "function";
  PAD.first = () => {
    if (!PAD.supported()) return null;
    try { return Array.from(navigator.getGamepads() || []).find(p => p && p.connected) || null; } catch (e) { return null; }
  };
  // What the browser tells us about a controller. Nothing here is guessed beyond the name/vendor id.
  PAD.info = (p) => {
    if (!p) return null;
    const id = String(p.id || ""), low = id.toLowerCase();
    const vm = id.match(/vendor:\s*([0-9a-f]{4})/i) || id.match(/^([0-9a-f]{4})-/i), pm = id.match(/product:\s*([0-9a-f]{4})/i) || id.match(/^[0-9a-f]{4}-([0-9a-f]{4})/i);
    const vendor = vm ? vm[1].toLowerCase() : null;
    let kind = "generic";
    if (vendor === "054c" || /dualsense|dualshock|playstation|wireless controller \(/.test(low)) kind = "playstation";
    else if (vendor === "045e" || /xbox|xinput/.test(low)) kind = "xbox";
    else if (vendor === "057e" || /pro controller|joy-con|nintendo/.test(low)) kind = "switch";
    const names = { playstation: "PlayStation controller", xbox: "Xbox controller", switch: "Nintendo controller", generic: "Controller" };
    return {
      name: id.replace(/\s*\(.*\)\s*$/, "").trim() || names[kind], raw: id, kind, kindName: names[kind],
      vendor, product: pm ? pm[1].toLowerCase() : null,
      standard: p.mapping === "standard", buttons: (p.buttons || []).length, axes: (p.axes || []).length,
      vibration: !!(p.vibrationActuator && typeof p.vibrationActuator.playEffect === "function")
    };
  };
  // Button names on the standard layout
  PAD.BUTTONS = [
    ["A / Cross", "B / Circle", "X / Square", "Y / Triangle"], ["LB / L1", "RB / R1", "LT / L2", "RT / R2"],
    ["View / Share", "Menu / Options", "Left stick click", "Right stick click"], ["D-pad up", "D-pad down", "D-pad left", "D-pad right"], ["Home / PS"]
  ].flat();
  // Polls the controller every animation frame; returns a stop function
  PAD.watch = (fn) => {
    let on = true;
    const loop = () => { if (!on) return; try { fn(PAD.first()); } catch (e) { console.error(e); } requestAnimationFrame(loop); };
    requestAnimationFrame(loop);
    return () => { on = false; };
  };

  /* ---------- stick maths (pure, tested) ---------- */
  const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
  // Response curve on a 0..1 magnitude
  PAD.curve = (m, c) => {
    m = clamp(m, 0, 1);
    switch (c.type) {
      case "linear": return m;
      case "exponential": return Math.pow(m, c.exponent || 2);
      case "dynamic": { const k = (c.exponent || 2); return m < 0.5 ? Math.pow(m * 2, k) / 2 : 1 - Math.pow((1 - m) * 2, k) / 2; }   // S-curve: fine near centre and edge
      case "aggressive": return Math.pow(m, 1 / (c.exponent || 2));
      default: return m;
    }
  };
  // Radial deadzone (inner/outer, 0..1) + curve. Returns processed x, y.
  PAD.process = (x, y, s) => {
    const mag = Math.hypot(x, y);
    const inner = clamp(s.inner, 0, 0.5), outer = clamp(s.outer, inner + 0.05, 1);
    if (mag <= inner || mag === 0) return { x: 0, y: 0, mag: 0 };
    const scaled = clamp((mag - inner) / (outer - inner), 0, 1);
    const out = PAD.curve(scaled, s.curve || { type: "linear" }) * (s.sensitivity || 1);
    const o = clamp(out, 0, 1);
    return { x: x / mag * o, y: y / mag * o, mag: o };
  };
  // Drift / range from samples [[x, y], ...]
  PAD.restDrift = (samples) => samples.length ? Math.max(...samples.map(([x, y]) => Math.hypot(x, y))) : null;
  PAD.range = (samples) => {
    if (!samples.length) return null;
    const bins = new Array(16).fill(0);
    for (const [x, y] of samples) { const m = Math.hypot(x, y), b = Math.floor(((Math.atan2(y, x) + Math.PI) / (2 * Math.PI)) * 16) % 16; bins[b] = Math.max(bins[b], m); }
    const covered = bins.filter(v => v > 0.5).length;
    return { max: Math.max(...bins), min: Math.min(...bins), covered, bins };
  };
  // Smallest safe inner deadzone for a measured drift (drift 0..1 -> deadzone 0..1)
  PAD.recommendDeadzone = (drift) => drift == null ? null : clamp(Math.ceil((drift + 0.02) * 100) / 100, 0.02, 0.35);
})(window.LT);
