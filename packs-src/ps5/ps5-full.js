/* =========================================================
   LIO PS5 OPTIMIZER — FULL VERSION
   Served by /api/ps5-full only to Ultimate owners and Pro members.
   Runs as: new Function("LT", source)(LT)

   Honesty rules: nothing here changes a PS5 setting, reads FPS from the
   console, or promises an FPS increase. Results are labelled Measured
   (a real test on this device), Your reading (typed in by the player
   from their PS5/TV screens) or Guided (a recommended step).
   ========================================================= */
(function (LT) {
  const { $, $$, esc } = LT;
  const P = LT.ps5;
  const opt = (pairs, sel) => pairs.map(([v, t]) => `<option value="${v}"${v === sel ? " selected" : ""}>${esc(t)}</option>`).join("");
  const field = (id, label, pairs, sel) => `<label for="${id}">${esc(label)}</label><select id="${id}">${opt(pairs, sel)}</select>`;
  const daysAgo = (t) => Math.floor((Date.now() - t) / 86400000);

  /* ---------- account sync (optional supabase/ps5.sql) ---------- */
  const sync = {
    state: "unknown",           // unknown | on | off
    rows: [],
    async push(row) {
      if (!row || !LT.sb || !LT.state.user || sync.state === "off") return;
      const { error } = await LT.sb.from("ps5_results").insert({ kind: row.kind, summary: row.summary, data: row.data });
      if (error) { sync.state = "off"; console.warn("PS5 results not saved to account:", error.message); }
      else sync.state = "on";
    },
    async fetch() {
      if (!LT.sb || !LT.state.user) { sync.rows = []; return; }
      const { data, error } = await LT.sb.from("ps5_results").select("id, kind, summary, data, created_at").order("created_at", { ascending: false }).limit(200);
      if (error) { sync.state = "off"; sync.rows = []; return; }
      sync.state = "on"; sync.rows = data || [];
    },
    async remove(id) {
      const { error } = await LT.sb.from("ps5_results").delete().eq("id", id);
      if (error) throw new Error(error.message);
      sync.rows = sync.rows.filter(r => r.id !== id);
    }
  };
  // One listener for the whole session, even if the full version is loaded again after a re-login
  P._fullOnResult = (row) => { if (row && P.isFull()) sync.push(row); const c = document.getElementById("cmpOut"); if (c) c.innerHTML = compareHtml(); };
  if (!P._fullListening) { P._fullListening = true; LT.on("ps5-result", (row) => P._fullOnResult && P._fullOnResult(row)); }

  /* =========================================================
     PERFORMANCE CHECKER
     ========================================================= */
  const Q = {
    pModel: ["PS5 model", [["", "Choose…"], ["original", "PS5 (original)"], ["slim", "PS5 Slim"], ["pro", "PS5 Pro"]]],
    pScreen: ["Your screen", [["", "Choose…"], ["tv120", "TV with 120Hz (HDMI 2.1)"], ["mon120", "Monitor with 120Hz or more"], ["tv60", "60Hz TV or monitor"], ["unknown", "Not sure"]]],
    pPort: ["How is the PS5 plugged in?", [["", "Choose…"], ["direct21", "Straight into the TV's HDMI 2.1 / 120Hz port"], ["directOther", "Straight into another HDMI port"], ["receiver", "Through a soundbar, receiver or switch"], ["unknown", "Not sure"]]],
    pCable: ["HDMI cable", [["", "Choose…"], ["included", "The one that came with the PS5"], ["uhs", "Ultra High Speed HDMI cable"], ["other", "Another / older cable"], ["unknown", "Not sure"]]],
    pTvMode: ["TV's HDMI 2.1 / enhanced mode for that port", [["", "Choose…"], ["on", "On"], ["off", "Off"], ["unknown", "Not sure / can't find it"]]],
    pGameMode: ["TV Game Mode", [["", "Choose…"], ["on", "On"], ["off", "Off"], ["unknown", "Not sure"]]],
    pHz: ["PS5 120 Hz Output setting", [["", "Choose…"], ["auto", "Automatic"], ["off", "Off"], ["unknown", "Haven't checked"]]],
    pPreset: ["PS5 Game Presets", [["", "Choose…"], ["performance", "Performance Mode"], ["resolution", "Resolution Mode"], ["unknown", "Haven't checked"]]],
    pFn: ["Fortnite 120 FPS Mode", [["", "Choose…"], ["on", "On"], ["off", "Off"], ["missing", "The option isn't there"], ["unknown", "Haven't checked"]]],
    pVoi: ["Video Output Information in a Fortnite match shows", [["", "Choose…"], ["120", "120Hz"], ["60", "60Hz"], ["other", "Something else"], ["unchecked", "Haven't checked"]]],
    pVrr: ["VRR on Video Output Information", [["", "Choose…"], ["on", "On"], ["off", "Off"], ["none", "Not listed"], ["unchecked", "Haven't checked"]]],
    pHeat: ["Heat and fan noise", [["", "Choose…"], ["normal", "Normal"], ["loud", "Fan gets very loud"], ["warning", "I've seen an overheating warning or shutdown"]]],
    pSw: ["PS5 system software", [["", "Choose…"], ["current", "Up to date"], ["old", "An update is waiting"], ["unknown", "Not sure"]]],
    pConn: ["PS5 internet connection", [["", "Choose…"], ["wired", "Ethernet cable"], ["wifi", "Wi-Fi"]]],
    pNat: ["NAT type (from the PS5's Test Internet Connection)", [["", "Choose…"], ["1", "Type 1"], ["2", "Type 2"], ["3", "Type 3"], ["failed", "Failed"], ["unknown", "Haven't checked"]]]
  };
  const PERF_KEY = () => "lt_ps5_perf_answers_" + (LT.state.user?.id || "guest");
  const loadAnswers = () => { try { return JSON.parse(localStorage.getItem(PERF_KEY()) || "{}"); } catch (e) { return {}; } };

  // Pure rule engine: answers + latest measured results -> ranked items
  function perfEngine(a, m = {}) {
    const out = [];
    const add = (pri, level, area, found, means, fix, kind = "reading") => out.push({ pri, level, area, found, means, fix, kind });
    const has120 = a.pScreen === "tv120" || a.pScreen === "mon120";

    if (a.pScreen === "tv60") add(10, "bad", "Screen", "60Hz screen", "Fortnite's 120 FPS Mode can't show at 120 on a 60Hz screen. Settings can't change that.", "Play in Fortnite's normal mode. A 120Hz TV or monitor is what unlocks 120 FPS Mode.");
    else if (has120) add(200, "good", "Screen", "supports 120Hz", "Your screen can show 120 FPS Mode.", "");
    else add(90, "check", "Screen", "not sure if it supports 120Hz", "Without a 120Hz screen, 120 FPS Mode can't show at 120.", "Look up your TV or monitor model for “120Hz” or “HDMI 2.1”.");

    if (a.pHeat === "warning") add(12, "bad", "Heat", "overheating warning or shutdown", "A hot PS5 can shut down to protect itself.", "Give it at least 10 cm of space around the vents, don't put it in a closed cabinet, and see the Maintenance Guide for safe dusting.");
    else if (a.pHeat === "loud") add(66, "check", "Heat", "fan gets very loud", "Usually blocked airflow or dust.", "Check the space around the vents and see the Maintenance Guide.");

    if (has120 || a.pScreen === "unknown") {
      if (a.pHz === "off") add(20, "bad", "120 Hz Output", "Off", "The PS5 won't send 120Hz, so Fortnite stays at 60.", "Settings › Screen and Video › Video Output › 120 Hz Output: Automatic.");
      else if (a.pHz === "auto") add(200, "good", "120 Hz Output", "Automatic", "", "");
      else add(57, "check", "120 Hz Output", "not checked", "", "Check Settings › Screen and Video › Video Output › 120 Hz Output is on Automatic.");

      if (a.pVoi === "60" && has120) add(25, "bad", "Video Output Information", "60Hz during a Fortnite match", "Your PS5 is only sending 60Hz to a 120Hz screen, so 120 FPS Mode can't show at 120.", "The usual causes, in order: wrong HDMI port, the TV's HDMI 2.1 mode off, Performance Mode off, 120 FPS Mode off, or the cable.");
      else if (a.pVoi === "120") add(200, "good", "Video Output Information", "120Hz in a Fortnite match", "The PS5 is sending 120Hz — 120 FPS Mode can show at 120.", "");
      else if (a.pVoi === "other") add(62, "check", "Video Output Information", "not 120Hz or 60Hz", "Some screens use 100Hz or other rates.", "Check again with Fortnite running in 120 FPS Mode.");
      else add(56, "check", "Video Output Information", "not checked", "This is the only screen that shows what the PS5 is really sending.", "In a Fortnite match: PS button › Settings › Screen and Video › Video Output › Video Output Information.");

      if (a.pPreset === "resolution") add(30, "bad", "Game Presets", "Resolution Mode", "Epic says Performance Mode must be on for Fortnite's 120 FPS Mode.", "Settings › Saved Data and Game/App Settings › Game Presets › Performance Mode.");
      else if (a.pPreset === "performance") add(200, "good", "Game Presets", "Performance Mode", "", "");
      else add(58, "check", "Game Presets", "not checked", "", "Check Settings › Saved Data and Game/App Settings › Game Presets is on Performance Mode.");

      if (a.pFn === "off") add(35, "bad", "Fortnite 120 FPS Mode", "Off", "Fortnite runs in its 60 FPS mode.", "Fortnite › Settings › Video › 120 FPS Mode: On › Apply.");
      else if (a.pFn === "missing") add(36, "bad", "Fortnite 120 FPS Mode", "option missing", "Epic says the option only appears when it's available on your setup — usually the PS5 isn't sending 120Hz or Performance Mode is off.", "Fix the items above, restart Fortnite, then look again.");
      else if (a.pFn === "on") add(200, "good", "Fortnite 120 FPS Mode", "On", "", "");
      else add(59, "check", "Fortnite 120 FPS Mode", "not checked", "", "Fortnite › Settings › Video › 120 FPS Mode.");

      if (a.pPort === "receiver") add(40, "bad", "HDMI connection", "through a soundbar, receiver or switch", "Sony recommends connecting straight to the TV. Many receivers and switches can't pass 120Hz.", "Plug the PS5 straight into the TV's HDMI 2.1 port. Use eARC to send sound to the soundbar instead.");
      else if (a.pPort === "directOther") add(41, "bad", "HDMI port", "not the HDMI 2.1 / 120Hz port", "Many TVs only support 120Hz on one or two of their HDMI ports.", "Find the port labelled 4K@120, 120Hz or HDMI 2.1 in your TV's manual and use that one.");
      else if (a.pPort === "direct21") add(200, "good", "HDMI port", "HDMI 2.1 port, direct", "", "");
      else add(60, "check", "HDMI port", "not sure", "", "Check your TV's manual for which HDMI port supports 120Hz.");

      if (a.pCable === "other") add(45, "check", "HDMI cable", "another / older cable", "Older cables may not carry 4K 120Hz.", "Use the cable that came with the PS5, or an Ultra High Speed HDMI cable.");
      else if (a.pCable === "included" || a.pCable === "uhs") add(200, "good", "HDMI cable", a.pCable === "included" ? "the PS5's own cable" : "Ultra High Speed", "", "");
      else if (a.pCable === "unknown") add(61, "check", "HDMI cable", "not sure", "", "Use the cable that came with the PS5 to rule it out.");

      if (a.pTvMode === "off") add(42, "bad", "TV HDMI 2.1 mode", "Off", "Many TVs ship with their enhanced HDMI mode off, which limits the port to 60Hz.", "Turn it on for the PS5's HDMI port. Names differ: e.g. Input Signal Plus (Samsung), HDMI Deep Colour (LG), HDMI signal format: Enhanced (Sony).");
      else if (a.pTvMode === "unknown") add(63, "check", "TV HDMI 2.1 mode", "not sure", "", "Check your TV's settings for the enhanced HDMI / 4K 120Hz option on the PS5's port.");

      if (has120) {
        if (a.pVrr === "off") add(70, "check", "VRR", "Off", "VRR smooths frame-rate dips and stops tearing. It doesn't raise FPS.", "If your screen supports VRR: Settings › Screen and Video › Video Output › VRR: Automatic.");
        else if (a.pVrr === "none") add(72, "check", "VRR", "not listed", "The PS5 doesn't see VRR on this screen or port. That's normal for many screens.", "Optional. Check your TV's manual for VRR on HDMI 2.1.");
        else if (a.pVrr === "on") add(200, "good", "VRR", "On", "", "");
      }
    }

    if (a.pGameMode === "off") add(50, "check", "TV Game Mode", "Off", "Game Mode usually cuts the TV's own picture-processing delay. It doesn't change FPS.", "Turn on Game Mode (or Auto Low Latency Mode) on the TV.");
    else if (a.pGameMode === "on") add(200, "good", "TV Game Mode", "On", "", "");

    if (a.pSw === "old") add(55, "check", "System software", "update waiting", "", "Settings › System › System Software › System Software Update and Settings.");

    if (a.pNat === "3") add(75, "check", "NAT type", "Type 3", "Can cause matchmaking, party and voice chat problems. It doesn't change FPS.", "Turn on UPnP in your router's app or settings, restart the router, then run Test Internet Connection again.");
    else if (a.pNat === "failed") add(74, "bad", "NAT type", "Failed", "The PS5 couldn't complete the connection test.", "Restart the router and PS5, then test again. If it keeps failing, contact your internet provider.");
    else if (a.pNat === "1" || a.pNat === "2") add(200, "good", "NAT type", "Type " + a.pNat, "", "");

    const n = m.network;
    if (n) {
      const lag = n.median >= 80 || n.jitter >= 15 || n.loss >= 5;
      add(lag ? 80 : 200, lag ? "bad" : "good", "Home network", `${n.median} ms lag, ${n.jitter} ms jitter, ${n.loss}% lost (${P.fmtDate(n.at)})`,
        lag ? "Your home network is adding lag or lag spikes. This affects responsiveness online, not FPS." : "Your home network looked steady.",
        lag ? (a.pConn === "wifi" ? "Connect the PS5 with an Ethernet cable if you can, and pause big downloads on other devices." : "Pause big downloads on other devices and restart the router.") : "", "measured");
    } else add(95, "check", "Home network", "not tested yet", "", "Run the Network Lag Checker next to your PS5.", "measured");
    if (m.load && m.load.added > 30) add(82, "bad", "Lag under load", `+${m.load.added} ms while downloading`, "Lag jumps when someone else uses the internet (bufferbloat).", "Turn on your router's QoS / Smart Queue setting if it has one, or use a cable.", "measured");

    const c = m.controller;
    if (c && c.drift) {
      const worst = [c.drift.left, c.drift.right].sort((x, y) => y.maxR - x.maxR)[0];
      add(worst.level === "bad" ? 85 : worst.level === "check" ? 88 : 200, worst.level, "Controller", `${worst.word} (${P.fmtDate(c.at)})`,
        worst.level === "good" ? "" : "Drift can make your aim move on its own. It doesn't change FPS.",
        worst.level === "good" ? "" : "Open Fortnite Settings in this tool — it sets your deadzones from this test.", "measured");
    } else add(96, "check", "Controller", "not tested yet", "", "Run the Controller Drift Test.", "measured");

    out.sort((x, y) => x.pri - y.pri);
    const top = out.find(i => i.level === "bad") || out.find(i => i.level === "check" && i.pri < 90) || null;
    return { items: out, top };
  }
  P.perfEngine = perfEngine;                 // exposed for tests

  function measured() {
    return { network: P.results.latest("network")?.data || null, load: P.results.latest("load")?.data || null, controller: P.results.latest("controller")?.data || null };
  }

  function renderPerformance(el) {
    const a = loadAnswers();
    const disp = P.results.latest("display")?.data;
    if (disp && !a.pVoi && disp.hz) a.pVoi = disp.hz;
    if (disp && !a.pVrr && disp.vrr) a.pVrr = disp.vrr;
    const groups = [
      ["Your PS5 and screen", ["pModel", "pScreen", "pPort", "pCable", "pTvMode", "pGameMode"]],
      ["PS5 and Fortnite settings", ["pHz", "pPreset", "pFn", "pVoi", "pVrr"]],
      ["Health and network", ["pHeat", "pSw", "pConn", "pNat"]]
    ];
    const m = measured();
    el.innerHTML = P.panelHead("performance", "reading", "Answer what you can from your PS5 and TV screens, then get a ranked list of what's most likely holding your setup back. Lio Tweaks can't read your PS5 or measure in-game FPS — the checker works from your answers and the tests on this page.") + `
    <div class="ps5-two">
      <form class="card" id="perfForm" novalidate>
        ${groups.map(([title, ids]) => `<h3>${esc(title)}</h3>` + ids.map(id => field(id, Q[id][0], Q[id][1], a[id] || "")).join("")).join("")}
        <h3>Measured on this page</h3>
        <p class="small">${P.tag("measured")} Network: ${m.network ? esc(`${m.network.median} ms, ${m.network.jitter} ms jitter (${P.fmtDate(m.network.at)})`) : 'not tested — <a href="#/ps5/network">run it</a>'}<br>
        ${P.tag("measured")} Controller: ${m.controller?.drift ? esc(`left ${m.controller.drift.left.word.toLowerCase()}, right ${m.controller.drift.right.word.toLowerCase()}`) : 'not tested — <a href="#/ps5/controller">run it</a>'}</p>
        <div class="btn-row"><button type="submit" class="btn block">Check my setup</button></div>
        <div class="btn-row"><button type="button" class="btn small ghost" id="perfClear">Clear answers</button></div>
        <p class="msg" id="perfMsg"></p>
      </form>
      <div class="results" id="perfOut"><div class="empty">Your results will appear here.</div></div>
    </div>`;
    $("#perfForm", el).onsubmit = (e) => { e.preventDefault(); runPerformance(el); };
    $("#perfClear", el).onclick = () => { try { localStorage.removeItem(PERF_KEY()); } catch (e) { /* ignore */ } renderPerformance(el); LT.toast("Answers cleared."); };
  }

  function runPerformance(el) {
    const a = {}; Object.keys(Q).forEach(id => { a[id] = $("#" + id, el).value; });
    if (!a.pScreen) { LT.invalid($("#pScreen", el), $("#perfMsg", el), "Choose your screen first — it decides most of the checks."); return; }
    $("#pScreen", el).classList.remove("invalid");
    try { localStorage.setItem(PERF_KEY(), JSON.stringify(a)); } catch (e) { /* ignore */ }
    const r = perfEngine(a, measured());
    const bad = r.items.filter(i => i.level === "bad"), check = r.items.filter(i => i.level === "check"), good = r.items.filter(i => i.level === "good");
    const prev = P.results.latest("performance");
    const render = (list) => P.items(list.map(i => P.item(i.level, i.area, i.found, i.means, i.fix, i.kind)).join(""));
    const topHtml = r.top
      ? `<ul class="ps5-items">${P.item(r.top.level, "MOST LIKELY LIMIT — " + r.top.area, r.top.found, r.top.means, r.top.fix, r.top.kind).replace('class="ps5-item', 'class="ps5-item top')}</ul>`
      : '<p>Nothing in your answers or tests stands out. Your setup should already reach what your screen supports.</p>';
    $("#perfOut", el).innerHTML =
      LT.block("Result", topHtml + (prev ? `<p class="small muted">Last check (${esc(P.fmtDate(prev.at))}): ${Number(prev.data.bad) || 0} likely limits, ${Number(prev.data.check) || 0} to check. Now: ${bad.length} and ${check.length}.</p>` : "")) +
      (bad.length ? LT.block(`Likely limits (${bad.length})`, render(bad), true) : "") +
      (check.length ? LT.block(`Check these (${check.length})`, render(check)) : "") +
      (good.length ? LT.block(`Looks fine (${good.length})`, render(good)) : "") +
      `<div class="btn-row"><button type="button" class="btn small" id="perfSave">Save this check</button><button type="button" class="btn small ghost" id="perfCopy">Copy report</button></div>
      <p class="disclaimer">This checker can't see your PS5 or measure FPS. Fixing these items lets your setup reach what your screen and Fortnite support — it doesn't guarantee a specific frame rate.</p>`;
    const report = () => ["LIO PS5 OPTIMIZER — PERFORMANCE CHECK", new Date().toLocaleString(), "",
      "Most likely limit: " + (r.top ? `${r.top.area} — ${r.top.found}` : "none found"), "",
      ...r.items.map(i => `[${i.level === "bad" ? "!" : i.level === "check" ? "?" : "OK"}] ${i.area}: ${i.found}${i.kind === "measured" ? " (measured)" : ""}${i.fix ? " — " + i.fix : ""}`)].join("\n");
    $("#perfSave", el).onclick = () => { if (P.results.add("performance", r.top ? `Most likely limit: ${r.top.area} (${r.top.found})` : "No likely limits found", { answers: a, bad: bad.length, check: check.length, top: r.top ? r.top.area : null, at: Date.now() })) LT.toast("Check saved."); };
    $("#perfCopy", el).onclick = () => P.copy(report(), "Report copied.");
    LT.msg($("#perfMsg", el), "Checked.", "ok");
    if (window.innerWidth < 900) $("#perfOut", el).scrollIntoView({ behavior: "smooth" });
  }

  /* =========================================================
     FORTNITE SETTINGS OPTIMIZER
     ========================================================= */
  function fortnitePlan(s, ctl) {
    const L = [];   // [section, setting, value, why, kind]
    const is120 = s.screen === "120";
    if (is120) {
      L.push(["PS5", "Game Presets", "Performance Mode", "Epic says this must be on before Fortnite's 120 FPS Mode works. (Save the World isn't available in Performance Mode.)", "guided", "Settings › Saved Data and Game/App Settings › Game Presets"]);
      L.push(["Fortnite video", "120 FPS Mode", "On", "Lets Fortnite run in its 120 FPS mode on a 120Hz screen. Epic lowers some visual settings and resolution to do it.", "guided", "Settings › Video"]);
    } else {
      L.push(["Fortnite video", "120 FPS Mode", "Off", "Your screen is 60Hz, so 120 FPS Mode can't show at 120.", "guided", "Settings › Video"]);
    }
    L.push(["Fortnite video", "Motion Blur", "Off", "Keeps fast movement sharper. A matter of taste.", "guided", "Settings › Video"]);
    L.push(["Fortnite video", "Show FPS", "On, if your version has it", "Lets you see the frame rate yourself, so you can check changes for real.", "guided", "Settings › Video"]);
    L.push(["Fortnite controller", "Controller layout", s.mode === "zb" ? "Combat Pro (or your Zero Build favourite)" : "Builder Pro", s.mode === "zb" ? "No building, so a combat-focused layout keeps aim and movement on the best buttons." : "The most popular layout for building and editing quickly.", "guided", "Settings › Controller"]);
    if (s.mode !== "zb") L.push(["Fortnite controller", "Turbo Building", "On", "Hold the build button to keep placing pieces.", "guided", "Settings › Game (Building)"]);
    const dz = (stick, d, fallback) => {
      if (d && d.deadzone) return [`${d.deadzone}%`, `Your ${stick} stick moved up to ${Math.round(d.maxR * 100)}% at rest in the drift test. Raise by 1% if your view still drifts.`, "measured"];
      if (d && !d.deadzone) return ["Keep your current value", `No drift detected on your ${stick} stick. A lower deadzone feels quicker — lower it 1% at a time and stop if anything moves on its own.`, "measured"];
      return [fallback, `Starting point. Run the Controller Drift Test to set it from your own controller.`, "guided"];
    };
    const [ldz, lwhy, lk] = dz("left", ctl?.drift?.left, s.drift === "slight" ? "12%" : s.drift === "bad" ? "16%" : "10%");
    const [rdz, rwhy, rk] = dz("right", ctl?.drift?.right, s.drift === "slight" ? "10%" : s.drift === "bad" ? "14%" : "8%");
    L.push(["Fortnite controller", "Left stick deadzone", ldz, lwhy, lk, "Settings › Controller Sensitivity (Advanced) › Deadzone"]);
    L.push(["Fortnite controller", "Right stick deadzone", rdz, rwhy, rk, "Settings › Controller Sensitivity (Advanced) › Deadzone"]);
    L.push(["Fortnite controller", "Look / aim sensitivity", s.feel === "slow" ? "Raise by 1 step" : s.feel === "fast" ? "Lower by 1 step" : "Keep it", "Change one value at a time and play a few matches before judging. For exact starting values, use the Lio Tweaks Controller Lab.", "guided", "Settings › Controller Sensitivity"]);
    if (s.goal === "competitive") L.push(["PS5", "Trigger Effect Intensity", "Off", "Removes extra trigger resistance from the DualSense.", "guided", "Settings › Accessories › Controllers"]);
    L.push(["Fortnite audio", "Visualize Sound Effects", "On", "Shows footsteps, chests and gunfire on screen.", "guided", "Settings › Audio"]);
    return L;
  }
  P.fortnitePlan = fortnitePlan;

  function renderFortnite(el) {
    const ctl = P.results.latest("controller")?.data || null;
    const perf = loadAnswers();
    const screenGuess = perf.pScreen === "tv60" ? "60" : perf.pScreen ? "120" : "";
    el.innerHTML = P.panelHead("fortnite", "guided", "Recommended PS5 Fortnite settings for your screen and play style. Lio Tweaks can't change Fortnite settings — open this on your phone and copy them in by hand. Menu names can change with Fortnite updates.") + `
    <div class="ps5-two">
      <form class="card" id="ps5FnForm" novalidate>
        ${field("ps5FnScreen", "Your screen", [["", "Choose…"], ["120", "120Hz TV or monitor"], ["60", "60Hz TV or monitor"]], screenGuess)}
        ${field("ps5FnMode", "What you play most", [["build", "Build modes"], ["zb", "Zero Build"]], "build")}
        ${field("ps5FnGoal", "What matters most", [["competitive", "Competitive"], ["balanced", "Balanced"]], "balanced")}
        ${field("ps5FnFeel", "Your aim right now feels", [["ok", "About right"], ["slow", "Too slow"], ["fast", "Too fast / shaky"]], "ok")}
        ${ctl?.drift ? `<p class="small">${P.tag("measured")} Using your drift test from ${esc(P.fmtDate(ctl.at))}.</p>` :
          field("ps5FnDrift", "Stick drift (no test yet)", [["none", "No drift"], ["slight", "Slight drift"], ["bad", "Bad drift"]], "none") + '<p class="small muted"><a href="#/ps5/controller">Run the Controller Drift Test</a> for measured deadzones.</p>'}
        <div class="btn-row"><button type="submit" class="btn block">Build my Fortnite settings</button></div>
        <p class="msg" id="ps5FnMsg"></p>
      </form>
      <div class="results" id="ps5FnOut"><div class="empty">Your Fortnite settings card will appear here.</div></div>
    </div>`;
    $("#ps5FnForm", el).onsubmit = (e) => {
      e.preventDefault();
      const s = { screen: $("#ps5FnScreen", el).value, mode: $("#ps5FnMode", el).value, goal: $("#ps5FnGoal", el).value, feel: $("#ps5FnFeel", el).value, drift: $("#ps5FnDrift", el)?.value || "" };
      if (!s.screen) { LT.invalid($("#ps5FnScreen", el), $("#ps5FnMsg", el), "Choose your screen first."); return; }
      $("#ps5FnScreen", el).classList.remove("invalid");
      const plan = fortnitePlan(s, ctl);
      const sections = [...new Set(plan.map(p => p[0]))];
      $("#ps5FnOut", el).innerHTML = sections.map(sec => LT.block(sec, '<table class="settings-table"><tbody>' + plan.filter(p => p[0] === sec).map(p =>
        `<tr><th>${esc(p[1])}<div class="small muted">${esc(p[5])}</div></th><td><b class="y">${esc(p[2])}</b> ${P.tag(p[4])}<div class="small muted">${esc(p[3])}</div></td></tr>`).join("") + "</tbody></table>")).join("") +
        `<div class="btn-row"><button type="button" class="btn small" id="ps5FnCopy">Copy settings card</button><button type="button" class="btn small ghost" id="ps5FnSave">Save</button></div>
        <p class="disclaimer">These are starting points, not guaranteed improvements. If a setting isn't in your version of Fortnite, skip it.</p>`;
      const text = "LIO PS5 OPTIMIZER — FORTNITE SETTINGS\n" + sections.map(sec => "\n" + sec.toUpperCase() + "\n" + plan.filter(p => p[0] === sec).map(p => `- ${p[1]}: ${p[2]}  (${p[5]})${p[4] === "measured" ? " [from your drift test]" : ""}`).join("\n")).join("\n");
      $("#ps5FnCopy", el).onclick = () => P.copy(text, "Settings card copied — open it on your phone at the PS5.");
      $("#ps5FnSave", el).onclick = () => { if (P.results.add("fortnite", `Fortnite settings for a ${s.screen}Hz screen, ${s.mode === "zb" ? "Zero Build" : "build modes"}`, { s, plan: plan.map(p => [p[0], p[1], p[2], p[4]]), at: Date.now() })) LT.toast("Saved."); };
      LT.msg($("#ps5FnMsg", el), "Settings card ready.", "ok");
      if (window.innerWidth < 900) $("#ps5FnOut", el).scrollIntoView({ behavior: "smooth" });
    };
  }

  /* =========================================================
     MAINTENANCE GUIDE
     ========================================================= */
  const MAINT = [
    { id: "sw", every: 30, title: "Update the PS5 system software", how: "Settings › System › System Software › System Software Update and Settings. Updates can install in Rest Mode if Stay Connected to the Internet is on." },
    { id: "pad", every: 60, title: "Check for a controller update", how: "Settings › Accessories › Controllers. The PS5 also tells you when a controller update is ready — install it with the controller plugged in by USB." },
    { id: "space", every: 30, title: "Keep free storage space", how: "Settings › Storage. Leave room for game updates — delete or move games you don't play. PS5 games must be on internal storage or an M.2 SSD to play." },
    { id: "dust", every: 90, title: "Dust the vents and give it space", how: "Turn the PS5 fully off and unplug it. Dust the outside vents with a soft, dry brush or cloth. Keep about 10 cm of space around it and don't put it in a closed cabinet. For deeper cleaning, follow Sony's official guide for your model." },
    { id: "restart", every: 14, title: "Fully turn it off now and then", how: "Press the PS button › Power › Turn Off PS5 (not Rest Mode), wait a few seconds, then turn it on again." },
    { id: "cache", every: 90, title: "Clear Cache and Rebuild Database (only if it feels slow)", how: "Turn the PS5 off. Hold the power button until the second beep (about 7 seconds) to start Safe Mode, connect the controller by USB and press PS. Choose option 6, Clear Cache and Rebuild Database — first Clear System Software Cache, then Rebuild Database if needed. Sony says these don't erase your games or saves.", src: true },
    { id: "cable", every: 180, title: "Check cables and ports", how: "Make sure the HDMI cable is pushed in firmly at both ends and isn't bent sharply, and the power cable is secure." }
  ];
  const MAINT_KEY = () => "lt_ps5_maint_" + (LT.state.user?.id || "guest");
  const loadMaint = () => { try { return JSON.parse(localStorage.getItem(MAINT_KEY()) || "{}"); } catch (e) { return {}; } };
  const saveMaint = (v) => { try { localStorage.setItem(MAINT_KEY(), JSON.stringify(v)); } catch (e) { LT.toast("Couldn't save on this device.", "err"); } };
  P.maintDue = () => { const d = loadMaint(); return MAINT.filter(t => !d[t.id] || daysAgo(d[t.id]) >= t.every); };

  function renderMaintenance(el) {
    const d = loadMaint();
    el.innerHTML = P.panelHead("maintenance", "guided", "Safe care steps based on Sony's support pages. Tick a job off when you've done it and the guide remembers the date (on this device).") + `
    <div class="ps5-two">
      <div class="card"><ul class="ps5-items">${MAINT.map(t => {
        const last = d[t.id], due = !last || daysAgo(last) >= t.every;
        return `<li class="ps5-item ${due ? "check" : "good"}"><span class="ps5-sym">[${due ? "?" : "✔"}]</span><div><b>${esc(t.title)}</b> ${P.tag("guided")}
          <div class="muted">${esc(t.how)}</div>
          ${t.src ? `<div class="small">Source: ${P.source("safeMode", "PlayStation: Safe Mode")}</div>` : ""}
          <div class="small ${due ? "ps5-due" : "muted"}">${last ? `Last done ${daysAgo(last) === 0 ? "today" : daysAgo(last) + " days ago"}` : "Not done yet"} · suggested every ${t.every} days${due ? " — due" : ""}</div>
          <div class="btn-row"><button type="button" class="btn small" data-mdone="${t.id}">Mark done today</button>${last ? `<button type="button" class="btn small ghost" data-mundo="${t.id}">Undo</button>` : ""}</div></div></li>`;
      }).join("")}</ul></div>
      <div>
        <div class="result-block warn"><h4>Don't use these to fix performance</h4>
          <p>Safe Mode also has <b>Reset PS5</b> and <b>Reset PS5 (Reinstall System Software)</b>. Sony says both <b>delete all your data</b>. Only use them if PlayStation Support tells you to, and back up first.</p>
          <p class="small">Source: ${P.source("safeMode", "PlayStation: Safe Mode")}</p></div>
        <div class="result-block"><h4>Never needed</h4>${LT.list(["Jailbreaks, modified firmware or “performance unlock” downloads. They break Sony's licence and can get your console or account banned.", "Opening the console beyond Sony's official cleaning guide while it's under warranty."].map(esc))}</div>
        <p class="small muted">Menu names last checked ${esc(P.lastChecked)}. They can change with PS5 updates.</p>
      </div>
    </div>`;
    $$("[data-mdone]", el).forEach(b => b.onclick = () => { const v = loadMaint(); v[b.dataset.mdone] = Date.now(); saveMaint(v); renderMaintenance(el); LT.toast("Marked as done."); });
    $$("[data-mundo]", el).forEach(b => b.onclick = () => { const v = loadMaint(); delete v[b.dataset.mundo]; saveMaint(v); renderMaintenance(el); });
  }

  /* =========================================================
     NETWORK — full-version extras
     ========================================================= */
  async function loadTest(el) {
    const N = P.network, msg = $("#loadMsg", el), btn = $("#loadRun", el);
    if (N.running) return;
    N.running = true; N.stopFlag = false; LT.busy(btn, true, "Testing… (about 15 s)");
    const pings = { idle: [], load: [] }; let phase = "idle", bytes = 0, dlMs = 0, dlError = "";
    try {
      const target = await N.pickTarget();
      if (!target) throw new Error("Couldn't reach a test server. Check this device is online.");
      const pinger = (async () => {
        while (phase !== "done") { try { const t = await N.once(target.url()); if (phase === "idle" || phase === "load") pings[phase].push(t); } catch (e) { /* lost */ } await P.sleep(200); }
      })();
      LT.msg(msg, "Measuring normal lag (4 s)…", ""); await P.sleep(4000);
      phase = "load"; LT.msg(msg, "Downloading to load your connection (8 s)…", "");
      const ctrl = new AbortController(), t0 = performance.now();
      const stopAt = setTimeout(() => ctrl.abort(), 8000);
      try {
        const res = await fetch("https://speed.cloudflare.com/__down?bytes=200000000&r=" + Math.random().toString(36).slice(2), { cache: "no-store", signal: ctrl.signal, credentials: "omit" });
        const reader = res.body.getReader();
        for (;;) { const { done, value } = await reader.read(); if (done) break; bytes += value.length; }
      } catch (e) { if (e.name !== "AbortError") dlError = e.message || "download failed"; }
      clearTimeout(stopAt); dlMs = performance.now() - t0;
      phase = "done"; await pinger;
      if (dlError || bytes < 200000) throw new Error("The download part of the test couldn't run on this device (" + (dlError || "too little data") + "). The quick lag test above still works.");
      if (pings.idle.length < 5 || pings.load.length < 5) throw new Error("Not enough results came back. Keep this page open and try again.");
      const idle = Math.round(P.median(pings.idle)), loaded = Math.round(P.median(pings.load)), added = Math.max(0, loaded - idle);
      const r = { idle, loaded, added, mbps: +(bytes * 8 / (dlMs / 1000) / 1e6).toFixed(1), at: Date.now() };
      showLoad(el, r);
      P.results.add("load", `Lag under load: +${added} ms (${idle} → ${loaded} ms), ~${r.mbps} Mbps download`, r);
      LT.msg(msg, "Done. Result saved.", "ok");
    } catch (e) { phase = "done"; LT.msg(msg, e.message, "err"); }
    N.running = false; LT.busy(btn, false);
  }
  function showLoad(el, r) {
    const lvl = r.added <= 10 ? "good" : r.added <= 30 ? "check" : "bad";
    $("#loadOut", el).innerHTML = LT.block("Lag under load", P.items(P.item(lvl, "Extra lag while downloading", `+${r.added} ms (${r.idle} → ${r.loaded} ms)`,
      lvl === "good" ? "Your router handles busy moments well." : "When something else uses the internet, your lag goes up. This is called bufferbloat and causes lag spikes mid-match.",
      lvl === "good" ? "" : "If your router has QoS, Smart Queue or a gaming mode, turn it on. Pausing downloads and streams on other devices while you play also helps.", "measured")) +
      `<p class="small muted">${P.tag("measured")} About ${esc(Number(r.mbps) || 0)} Mbps downloaded on this device during the test.</p>`);
  }
  function ps5netCheck(el) {
    const conn = $("#pnConn", el).value, nat = $("#pnNat", el).value, dl = parseFloat($("#pnDl", el).value), ul = parseFloat($("#pnUl", el).value);
    if (!nat) { LT.invalid($("#pnNat", el), $("#pnMsg", el), "Pick the NAT type from your PS5's test."); return; }
    $("#pnNat", el).classList.remove("invalid"); LT.msg($("#pnMsg", el), "");
    let h = "";
    h += nat === "1" || nat === "2" ? P.item("good", "NAT type", "Type " + nat, "Fine for matchmaking and party chat.", "", "reading")
      : nat === "3" ? P.item("bad", "NAT type", "Type 3", "Can cause matchmaking, party and voice chat problems.", "Turn on UPnP in your router settings, restart the router, then test again.", "reading")
      : P.item("bad", "NAT type", "Failed", "The PS5 couldn't finish the test.", "Restart the router and PS5 and test again. If it keeps failing, contact your internet provider.", "reading");
    if (!isNaN(dl)) h += P.item(dl >= 25 ? "good" : "check", "Download speed", dl + " Mbps", "Speed decides how fast games download. Above a few Mbps it rarely changes in-game lag.", dl >= 25 ? "" : "Fine for playing; game downloads will be slow.", "reading");
    if (!isNaN(ul)) h += P.item(ul >= 3 ? "good" : "check", "Upload speed", ul + " Mbps", "Low upload can affect voice chat and streaming.", ul >= 3 ? "" : "Pause cloud backups and uploads on other devices while playing.", "reading");
    h += conn === "wifi" ? P.item("check", "Connection", "Wi-Fi", "Wi-Fi is the most common cause of lag spikes.", "Use an Ethernet cable if you can. If not, use the 5 GHz band and keep the PS5 near the router.", "reading")
      : P.item("good", "Connection", "Ethernet cable", "The most stable option.", "", "reading");
    $("#pnOut", el).innerHTML = LT.block("Your PS5's connection test", P.items(h));
    P.results.add("ps5net", `PS5 test: NAT ${nat === "failed" ? "failed" : "Type " + nat}${isNaN(dl) ? "" : `, ${dl} down`}${isNaN(ul) ? "" : ` / ${ul} up`} Mbps, ${conn}`, { conn, nat, dl: isNaN(dl) ? null : dl, ul: isNaN(ul) ? null : ul, at: Date.now() });
  }
  function compareHtml() {
    const runs = P.results.list("network");
    const by = (w) => runs.find(r => r.data.where === w)?.data;
    const near = by("wifi-near"), wired = by("wired");
    if (!near || !wired) return '<p class="small muted">Run the quick test once on Wi-Fi next to your PS5 and once on a device wired to the router, and the two will be compared here.</p>';
    const diff = near.median - wired.median, jd = near.jitter - wired.jitter;
    return P.items(P.item(diff > 10 || jd > 5 ? "bad" : "good", "Wi-Fi vs wired", `Wi-Fi ${near.median} ms / ${near.jitter} ms jitter · wired ${wired.median} ms / ${wired.jitter} ms jitter`,
      diff > 10 || jd > 5 ? "Wi-Fi near your PS5 is clearly worse than a cable." : "Wi-Fi near your PS5 is close to a wired connection.",
      diff > 10 || jd > 5 ? "An Ethernet cable (or a powerline adapter) to the PS5 is likely to help with lag spikes." : "", "measured"));
  }
  function networkExtra(box) {
    box.innerHTML = `<div class="ps5-two" style="margin-top:20px">
      <div class="card"><h3>Lag under load <span class="badge">Ultimate</span> ${P.tag("measured")}</h3>
        <p class="small">Measures your lag, then downloads for 8 seconds and measures again. A big jump means lag spikes when someone else uses the internet. <b>Uses up to about 200 MB of data</b> on this device — skip it on a capped mobile plan.</p>
        <div class="btn-row"><button type="button" class="btn" id="loadRun">Run lag-under-load test</button></div><p class="msg" id="loadMsg"></p><div id="loadOut"></div></div>
      <div class="card"><h3>Read your PS5's connection test <span class="badge">Ultimate</span> ${P.tag("reading")}</h3>
        <p class="small muted">On the PS5: Settings › Network › Connection Status › Test Internet Connection. Copy the results here.</p>
        ${field("pnConn", "PS5 connection", [["wifi", "Wi-Fi"], ["wired", "Ethernet cable"]], "wifi")}
        ${field("pnNat", "NAT type", [["", "Choose…"], ["1", "Type 1"], ["2", "Type 2"], ["3", "Type 3"], ["failed", "Failed"]], "")}
        <div class="field-row"><div><label for="pnDl">Download (Mbps)</label><input id="pnDl" type="number" min="0" step="0.1" inputmode="decimal"></div>
        <div><label for="pnUl">Upload (Mbps)</label><input id="pnUl" type="number" min="0" step="0.1" inputmode="decimal"></div></div>
        <div class="btn-row"><button type="button" class="btn" id="pnRun">Explain my results</button></div><p class="msg" id="pnMsg"></p><div id="pnOut"></div></div>
    </div>
    <div class="card" style="margin-top:20px"><h3>Wi-Fi vs wired ${P.tag("measured")}</h3><div id="cmpOut">${compareHtml()}</div></div>`;
    $("#loadRun", box).onclick = () => loadTest(box);
    $("#pnRun", box).onclick = () => ps5netCheck(box);
    const last = P.results.latest("load"); if (last) showLoad(box, last.data);
  }

  /* =========================================================
     120Hz & VRR — troubleshooter
     ========================================================= */
  const FIX = {
    nohz: ["The 120 Hz Output option is missing or greyed out", ["Check the PS5 is plugged straight into the TV's HDMI 2.1 / 120Hz port, not a soundbar or receiver.", "Turn on the TV's enhanced HDMI mode for that port (see the TV names below), then turn the TV and PS5 off and on.", "Use the cable that came with the PS5 or an Ultra High Speed HDMI cable.", "Update the TV's firmware — Sony's guide recommends it for 4K 120Hz.", "Set Resolution and 4K Video Transfer Rate to Automatic."]],
    still60: ["Video Output Information says 60Hz in Fortnite", ["Check Fortnite's 120 FPS Mode is On, then restart Fortnite.", "Check Game Presets is on Performance Mode.", "Check 120 Hz Output is on Automatic.", "Work through the HDMI port, cable and TV mode fixes above — they're the most common cause.", "If your TV only does 120Hz at 1080p or 1440p, the PS5 may pick a lower resolution — that's normal."]],
    novrr: ["The VRR option is missing", ["VRR needs a screen that supports HDMI 2.1 VRR. Many 120Hz screens don't support it on PS5.", "Turn on the TV's VRR / FreeSync / Game Mode setting for that HDMI port.", "Restart the PS5 after changing TV settings."]],
    nofn: ["Fortnite's 120 FPS Mode option is missing", ["Epic says the option only appears when it's available on your setup.", "It usually means the PS5 isn't sending 120Hz yet, or Performance Mode is off. Fix those first, then restart Fortnite."]],
    flicker: ["Black screen, flicker or “no signal” at 120Hz", ["Sony suggests setting 4K Video Transfer Rate to −1 or −2 if the screen flickers.", "Try the cable that came with the PS5.", "If the screen stays black, start in Safe Mode and choose Change Video Output › Change Resolution."]],
    tear: ["Screen tearing or juddery motion", ["Turn VRR on (Automatic) if your screen supports it.", "“Apply to Unsupported Games” can help in some games — turn it off if anything behaves oddly.", "Make sure TV motion smoothing is off (Game Mode usually does this)."]]
  };
  const STEP_FIX = { tv: "nohz", port: "nohz", cable: "nohz", tvset: "nohz", res: "flicker", hz: "nohz", vrr: "novrr", preset: "nofn", fn: "nofn", confirm: "still60" };
  const TVS = [["Samsung", "Input Signal Plus (per HDMI port)", "Game Mode / Auto Game Mode"], ["LG", "HDMI Ultra HD Deep Colour", "Game Optimiser / ALLM"], ["Sony BRAVIA", "HDMI signal format: Enhanced format", "Game mode (Auto Genre Picture Mode)"], ["TCL", "HDMI mode / HDMI 2.1 format", "Game Master / Game mode"], ["Hisense", "HDMI 2.1 / Enhanced (HDMI mode)", "Game Mode / ALLM"], ["Vizio", "Full UHD Color", "Game Low Latency"]];
  function displayExtra(box, pick) {
    box.innerHTML = `<div class="card ps5-lock" id="vrrFix"><h3>120Hz &amp; VRR troubleshooter <span class="badge">Ultimate</span> ${P.tag("guided")}</h3>
      ${field("vrrProblem", "What's going wrong?", [["", "Choose a problem…"], ...Object.entries(FIX).map(([k, v]) => [k, v[0]])], pick || "")}
      <div id="vrrOut"></div>
      <h4 style="margin-top:14px">Common TV menu names</h4>
      <div class="table-scroll"><table class="settings-table"><tbody><tr><th>Brand</th><td><b>HDMI 2.1 mode</b></td><td><b>Low-lag mode</b></td></tr>
      ${TVS.map(t => `<tr><th>${esc(t[0])}</th><td>${esc(t[1])}</td><td>${esc(t[2])}</td></tr>`).join("")}</tbody></table></div>
      <p class="small muted">Names vary by model and year — check your TV's manual if you can't find them.</p></div>`;
    const show = () => { const k = $("#vrrProblem", box).value; $("#vrrOut", box).innerHTML = k ? `<ol>${FIX[k][1].map(t => `<li>${esc(t)}</li>`).join("")}</ol><p class="small">Source: ${P.source("sony120", "PlayStation 4K/120Hz/VRR guide")} · ${P.source("epic120", "Epic Games help")}</p>` : ""; };
    $("#vrrProblem", box).onchange = show; show();
  }

  /* =========================================================
     SAVED RESULTS
     ========================================================= */
  const KIND = { storage: "Storage check / plan", controller: "Controller test", network: "Lag test", load: "Lag under load", ps5net: "PS5 connection test", performance: "Performance check", fortnite: "Fortnite settings", display: "Video output reading" };
  async function renderHistory(el) {
    const local = P.results.list();
    el.innerHTML = P.panelHead("history", "", "Results you saved. Measured tests are labelled. Delete anything you like.") + `
    <div class="ps5-two">
      <div class="card"><h3>On this device (${local.length})</h3>
        ${local.length ? '<div class="profile-list">' + local.map(r => `<div class="profile-item"><div><div class="p-name">${esc(KIND[r.kind] || r.kind)} ${["controller", "network", "load"].includes(r.kind) ? P.tag("measured") : ""}</div><div class="p-meta">${esc(r.summary)} · ${esc(P.fmtDate(r.at))}</div></div>
          <div class="btn-row"><button type="button" class="btn small ghost" data-hdel="${esc(r.id)}">Delete</button></div></div>`).join("") + "</div>" : '<p class="muted small">Nothing saved yet.</p>'}
        <div class="btn-row"><button type="button" class="btn small ghost" id="hCopy" ${local.length ? "" : "disabled"}>Copy all</button><button type="button" class="btn small ghost" id="hClear" ${local.length ? "" : "disabled"}>Delete all on this device</button></div></div>
      <div class="card"><h3>On your account</h3><div id="hAcct"><div class="spinner"></div></div></div>
    </div>`;
    $$("[data-hdel]", el).forEach(b => b.onclick = () => { P.results.remove(b.dataset.hdel); renderHistory(el); });
    $("#hCopy", el).onclick = () => P.copy("LIO PS5 OPTIMIZER — SAVED RESULTS\n" + local.map(r => `${new Date(r.at).toLocaleString()} · ${KIND[r.kind] || r.kind}: ${r.summary}`).join("\n"), "Results copied.");
    $("#hClear", el).onclick = () => { if (window.confirm("Delete every saved PS5 result on this device?")) { P.results.clear(); renderHistory(el); } };
    await sync.fetch();
    const box = $("#hAcct", el); if (!box || !box.isConnected) return;
    if (sync.state !== "on") { box.innerHTML = '<p class="small muted">Saving to your account isn\'t switched on for this site yet, so results stay on the device you tested on.</p>'; return; }
    box.innerHTML = sync.rows.length ? '<div class="profile-list">' + sync.rows.map(r => `<div class="profile-item"><div><div class="p-name">${esc(KIND[r.kind] || r.kind)}</div><div class="p-meta">${esc(r.summary)} · ${esc(P.fmtDate(r.created_at))}</div></div>
      <div class="btn-row"><button type="button" class="btn small ghost" data-adel="${esc(r.id)}">Delete</button></div></div>`).join("") + "</div>" : '<p class="small muted">Nothing saved to your account yet. New results you save are added here automatically.</p>';
    $$("[data-adel]", box).forEach(b => b.onclick = async () => { try { await sync.remove(b.dataset.adel); renderHistory(el); } catch (e) { LT.toast("Couldn't delete: " + e.message, "err"); } });
  }

  function overviewExtra() {
    const due = P.maintDue().length, perf = P.results.latest("performance");
    return `<div class="card" style="margin-top:16px"><h3>Your latest</h3><ul>
      <li>${perf ? `Performance check (${esc(P.fmtDate(perf.at))}): ${esc(perf.summary)}` : 'No performance check yet — <a href="#/ps5/performance">run one</a>.'}</li>
      <li>${due ? `<span class="ps5-due">${due} maintenance job${due === 1 ? "" : "s"} due</span> — <a href="#/ps5/maintenance">open the guide</a>.` : "Maintenance is up to date."}</li></ul></div>`;
  }


  /* =========================================================
     STORAGE — per-game planner + saving checks (full version)
     Works only from what the player types in. Never claims more FPS.
     ========================================================= */
  const LAST = [["week", "This week"], ["month", "This month"], ["months", "1–6 months ago"], ["old", "Over 6 months ago"], ["never", "Never / not started"]];
  const AGE = { week: 0, month: 1, months: 2, old: 3, never: 4 };
  const SRC = [["digital", "Bought digital"], ["disc", "Disc"], ["plus", "PlayStation Plus catalogue"]];
  const GAMES_KEY = () => "lt_ps5_storage_games_" + (LT.state.user?.id || "guest");
  const MAX_GAMES = 60;
  const loadGames = () => { try { const g = JSON.parse(localStorage.getItem(GAMES_KEY()) || "[]"); return Array.isArray(g) ? g.slice(0, MAX_GAMES) : []; } catch (e) { return []; } };
  const saveGames = (g) => { try { localStorage.setItem(GAMES_KEY(), JSON.stringify(g.slice(0, MAX_GAMES))); } catch (e) { LT.toast("Couldn't save the list on this device.", "err"); } };

  // Pure planner (exposed for tests).
  // games: [{name, size, type:'ps5'|'ps4', last, source, keep}], need: GB to free, opts: {usb:boolean}
  function storagePlan(games, need, opts = {}) {
    const errors = [];
    const clean = [];
    (games || []).forEach((g, i) => {
      const name = String(g.name || "").trim(), size = Number(g.size);
      if (!name && (g.size === "" || g.size === undefined || g.size === null)) return;      // empty row: ignore
      if (!name) errors.push(`Row ${i + 1}: add the game's name.`);
      else if (name.length > 60) errors.push(`Row ${i + 1}: keep the name under 60 characters.`);
      if (!Number.isFinite(size) || size <= 0 || size > 1000) errors.push(`Row ${i + 1}: size must be a number of GB between 0 and 1000.`);
      if (!["ps5", "ps4"].includes(g.type)) errors.push(`Row ${i + 1}: choose PS5 or PS4.`);
      if (!(g.last in AGE)) errors.push(`Row ${i + 1}: choose when you last played.`);
      clean.push({ name, size, type: g.type, last: g.last, source: SRC.some(([k]) => k === g.source) ? g.source : "digital", keep: !!g.keep });
    });
    if (errors.length) return { ok: false, errors };
    const kept = [], cand = [];
    clean.forEach(g => {
      if (g.keep) kept.push({ ...g, why: "You marked it to keep." });
      else if (g.last === "week") kept.push({ ...g, why: "You played it this week." });
      else cand.push(g);
    });
    cand.forEach(g => {
      if (g.type === "ps4" && opts.usb) { g.tier = 1; g.action = "usb-play"; }
      else if (g.type === "ps5" && opts.usb && AGE[g.last] >= 2) { g.tier = 2; g.action = "usb-store"; }
      else { g.tier = g.last === "month" ? 4 : 3; g.action = "delete"; }
    });
    cand.sort((a, b) => a.tier - b.tier || AGE[b.last] - AGE[a.last] || b.size - a.size);
    const steps = []; let freed = 0;
    for (const g of cand) {
      if (freed >= need) { kept.push({ ...g, why: "Not needed to reach your target." }); continue; }
      freed += g.size; steps.push({ ...g, running: freed });
    }
    const total = clean.reduce((t, g) => t + g.size, 0);
    return { ok: true, need, freed, reached: freed >= need, shortfall: Math.max(0, need - freed), steps, kept, total, count: clean.length };
  }
  P.storagePlan = storagePlan;

  const ACTION = {
    "usb-play": ["Move to USB extended storage", "PS4 games can still be played from USB."],
    "usb-store": ["Move to USB extended storage to store it", "PS5 games can't be played from USB — copy it back to console storage when you want to play."],
    delete: ["Delete it", "You can download it again later from your Game Library."]
  };
  const srcNote = (g) => g.action !== "delete" ? "" : g.source === "disc" ? " You'll need the disc to reinstall it." : g.source === "plus" ? " PlayStation Plus catalogue games can only be downloaded again while you're subscribed and the game is still in the catalogue." : "";

  function storageSave(r) {
    const g = P.storage.gb;
    if (P.results.add("storage", `Storage: ${g(r.used)} used of ${g(r.total)}, target ${g(r.target)}${r.low ? ", under 50 GB free" : r.overBy > 0 ? `, ${g(r.overBy)} over` : ", within target"}`,
      { type: "check", total: r.total, used: r.used, free: r.free, target: r.target, overBy: r.overBy, low: r.low, at: Date.now() })) LT.toast("Storage check saved.");
  }

  function storageExtra(box) {
    const g = P.storage.gb;
    let games = loadGames();
    if (!games.length) games = [{ name: "", size: "", type: "ps5", last: "months", source: "digital", keep: false }];
    const row = (x, i) => `<div class="ps5-game-row" data-row="${i}">
        <div class="ps5-game-name"><label for="ps5GName${i}">Game</label><input id="ps5GName${i}" data-f="name" maxlength="60" value="${esc(x.name || "")}" placeholder="e.g. Call of Duty"></div>
        <div><label for="ps5GSize${i}">Size (GB)</label><input id="ps5GSize${i}" data-f="size" type="number" inputmode="decimal" min="0" step="0.1" value="${esc(x.size ?? "")}"></div>
        <div><label for="ps5GType${i}">Type</label><select id="ps5GType${i}" data-f="type">${opt([["ps5", "PS5"], ["ps4", "PS4"]], x.type)}</select></div>
        <div><label for="ps5GLast${i}">Last played</label><select id="ps5GLast${i}" data-f="last">${opt(LAST, x.last)}</select></div>
        <div><label for="ps5GSrc${i}">Got it as</label><select id="ps5GSrc${i}" data-f="source">${opt(SRC, x.source)}</select></div>
        <div><label class="ps-item" style="margin:0"><input type="checkbox" data-f="keep" ${x.keep ? "checked" : ""}> Keep</label>
          <button type="button" class="btn small ghost" data-del="${i}" aria-label="Remove row ${i + 1}">Remove</button></div>
      </div>`;
    const read = () => $$(".ps5-game-row", box).map(r => {
      const v = (f) => r.querySelector(`[data-f="${f}"]`);
      return { name: v("name").value, size: v("size").value === "" ? "" : Number(v("size").value), type: v("type").value, last: v("last").value, source: v("source").value, keep: v("keep").checked };
    });
    const draw = () => {
      box.innerHTML = `<div class="card ps5-lock" style="margin-top:20px"><h3>Per-game storage planner <span class="badge">Ultimate</span> ${P.tag("guided")}</h3>
        <p class="small muted">List the big games from <b>Settings › Storage › Console Storage › Games and Apps</b> (sizes are shown there). Lio Tweaks builds a plan to reach your target. Nothing is deleted or moved for you — you do it on your PS5.</p>
        <div id="ps5GRows">${games.map(row).join("")}</div>
        <div class="btn-row"><button type="button" class="btn small ghost" id="ps5GAdd">Add a game</button><button type="button" class="btn small ghost" id="ps5GClearList">Clear list</button></div>
        <label class="ps-item"><input type="checkbox" id="ps5GUsb"> I have a USB drive I can use as USB extended storage (250 GB or more)</label>
        <div class="btn-row"><button type="button" class="btn" id="ps5GPlan">Build my plan</button></div>
        <p class="msg" id="ps5GMsg"></p><div id="ps5GOut"></div></div>`;
      $("#ps5GAdd", box).onclick = () => { games = read(); if (games.length >= MAX_GAMES) { LT.toast(`Up to ${MAX_GAMES} games.`, "err"); return; } games.push({ name: "", size: "", type: "ps5", last: "months", source: "digital", keep: false }); saveGames(games); draw(); };
      $("#ps5GClearList", box).onclick = () => { games = [{ name: "", size: "", type: "ps5", last: "months", source: "digital", keep: false }]; saveGames([]); draw(); LT.toast("List cleared."); };
      $$("[data-del]", box).forEach(b => b.onclick = () => { games = read(); games.splice(+b.dataset.del, 1); if (!games.length) games.push({ name: "", size: "", type: "ps5", last: "months", source: "digital", keep: false }); saveGames(games); draw(); });
      $("#ps5GRows", box).addEventListener("change", () => { games = read(); saveGames(games); });
      $("#ps5GPlan", box).onclick = () => plan();
    };
    const plan = () => {
      games = read(); saveGames(games);
      const msg = $("#ps5GMsg", box), out = $("#ps5GOut", box);
      const r = P.storage.last;
      if (!r) { LT.msg(msg, "Run the Storage Calculator above first, so the planner knows how much to free.", "err"); return; }
      const res = storagePlan(games, r.needToFree, { usb: $("#ps5GUsb", box).checked });
      if (!res.ok) { LT.msg(msg, res.errors.slice(0, 4).join(" "), "err"); out.innerHTML = ""; return; }
      if (!res.count) { LT.msg(msg, "Add at least one game with its size.", "err"); return; }
      LT.msg(msg, "Plan ready.", "ok");
      const goal = r.low && r.toLowSafe >= r.overBy ? `get back above ${P.storage.LOW_FREE} GB free` : `reach your ${g(r.target)} target`;
      let head;
      if (res.need <= 0) head = `<p>You're already within your target with more than ${P.storage.LOW_FREE} GB free — nothing needs to go.</p>`;
      else if (res.reached) head = `<p>To ${esc(goal)} you need to free about <b>${esc(g(res.need))}</b>. ${res.steps.length === 1 ? "This step frees" : `These ${res.steps.length} steps free`} <b>${esc(g(res.freed))}</b>.</p>`;
      else head = `<p class="msg err" style="display:block">Even after every suggestion you'd still be <b>${esc(g(res.shortfall))}</b> short. Add more games to the list, choose games you'd delete even though you play them, or consider an M.2 SSD.</p>`;
      const steps = res.steps.map((st, i) => `<li><b>${esc(st.name)}</b> (${esc(g(st.size))}, ${st.type.toUpperCase()}) — ${esc(ACTION[st.action][0])}
          <div class="small muted">${esc(ACTION[st.action][1] + srcNote(st))} Running total: ${esc(g(st.running))}.</div></li>`).join("");
      const kept = res.kept.map(k => `<li>${esc(k.name)} (${esc(g(k.size))}) — ${esc(k.why)}</li>`).join("");
      out.innerHTML = LT.block("Your storage plan", head + (steps ? `<ol class="ps5-plan">${steps}</ol>` : "")) +
        (kept ? LT.block("Keeping", `<ul>${kept}</ul>`) : "") +
        (res.total > r.used + 1 ? `<p class="small y">Your list adds up to ${esc(g(res.total))}, more than your used space (${esc(g(r.used))}). Check the sizes.</p>` : "") +
        `<div class="btn-row"><button type="button" class="btn small" id="ps5GSave">Save this plan</button><button type="button" class="btn small ghost" id="ps5GCopy">Copy plan</button></div>
        <p class="disclaimer">Do these yourself on your PS5. Freeing storage gives room for downloads and updates — it doesn't raise FPS. Saved data (your progress) isn't touched by deleting a game, but back it up if you're unsure.</p>`;
      const text = ["LIO PS5 OPTIMIZER — STORAGE PLAN", `Need to free: ${g(res.need)} · Plan frees: ${g(res.freed)}${res.reached ? "" : ` · Still short: ${g(res.shortfall)}`}`, "",
        ...res.steps.map((st, i) => `${i + 1}. ${st.name} (${g(st.size)}) — ${ACTION[st.action][0]}`), "", "Keeping: " + (res.kept.map(k => k.name).join(", ") || "none")].join("\n");
      $("#ps5GCopy", box).onclick = () => P.copy(text, "Plan copied.");
      $("#ps5GSave", box).onclick = () => { if (P.results.add("storage", `Plan: free ${g(res.freed)} of ${g(res.need)} needed, ${res.steps.length} step${res.steps.length === 1 ? "" : "s"}`, { type: "plan", need: res.need, freed: res.freed, reached: res.reached, steps: res.steps.map(st => ({ name: st.name, size: st.size, action: st.action })), at: Date.now() })) LT.toast("Plan saved."); };
      if (window.innerWidth < 900) out.scrollIntoView({ behavior: "smooth" });
    };
    draw();
  }

  P.registerFull({
    performance: renderPerformance,
    fortnite: renderFortnite,
    maintenance: renderMaintenance,
    history: renderHistory,
    hooks: {
      network: networkExtra,
      display: (box) => displayExtra(box),
      displayStuck: (id) => { const box = $("#dispExtra"); if (box) { displayExtra(box, STEP_FIX[id] || ""); box.scrollIntoView({ behavior: "smooth", block: "start" }); } },
      overview: overviewExtra,
      storage: storageExtra,
      storageSave: storageSave
    }
  });
})(LT);
