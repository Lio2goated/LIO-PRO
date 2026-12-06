/* =========================================================
   LIO TWEAKS — Gaming Optimization Center
   #/optimize           three cards
   #/optimize/fps       FPS Boost       (Improve My FPS)
   #/optimize/network   Network Boost   (Fix My Network)
   #/optimize/health    PC Health Check (Scan My PC)

   Honesty rules:
   - A website cannot read CPU/GPU usage, temperatures, disk space, startup
     apps or processes, and cannot change Windows settings. Those readings
     are marked "Not available in a browser" — never guessed.
   - Everything shown as measured really is measured on this device.
   - Windows changes are either steps the user does (with how to undo them)
     or done by the Lio Tweaks Optimizer app, which backs up, asks first and
     has Undo. No FPS gain is promised.
   ========================================================= */
(function (LT) {
  const { $, esc } = LT;
  const NA = "Not available in a browser";
  const DONE_KEY = "lt_opt_done";
  const sleep = (ms) => new Promise(r => setTimeout(r, ms));
  const O = LT.optimize = { state: { device: null, net: null, preset: "balanced" } };

  /* ---------- saved "I did this" ticks (this device only) ---------- */
  O.getDone = () => { try { return JSON.parse(localStorage.getItem(DONE_KEY) || "{}") || {}; } catch (e) { return {}; } };
  O.setDone = (id, on) => {
    try { const d = O.getDone(); if (on) d[id] = Date.now(); else delete d[id]; localStorage.setItem(DONE_KEY, JSON.stringify(d)); return true; }
    catch (e) { return false; }
  };

  /* =========================================================
     Recommendations. `app` = the Lio Tweaks Optimizer change with the same id
     (same presets as the app: packs-src/app/LioEngine.ps1 Get-LioPresets).
     ========================================================= */
  O.PRESETS = {
    balanced: { name: "Balanced Gaming", text: "Safe everyday changes. Keeps your Fortnite graphics; only fixes frame cap, V-Sync and blur. No power plan change.",
      ids: ["game-mode", "game-dvr", "windowed-opt", "fortnite-gpu", "fortnite-settings", "windows-tips", "temp-clean"] },
    performance: { name: "Performance Mode", text: "Balanced plus high-performance power, GPU scheduling, fewer animations and awake USB devices. Lowers heavy Fortnite effects, keeps textures.",
      ids: ["power-plan", "gpu-scheduling", "visual-effects", "usb-suspend"] },
    competitive: { name: "Competitive Gaming", text: "Performance plus input and network settings (mouse acceleration off, fast key repeat, network adapter awake). Lowest Fortnite graphics.",
      ids: ["mouse-accel", "keyboard-repeat", "accessibility-popups", "nic-power", "delivery-optimization", "network-throttling", "flush-dns"] }
  };
  O.presetIds = (k) => {
    const order = ["balanced", "performance", "competitive"], out = [];
    for (const p of order.slice(0, order.indexOf(k) + 1)) out.push(...O.PRESETS[p].ids);
    return out;
  };

  const W = "Windows", G = "Game", H = "PC";
  O.FIXES = [
    { id: "gpu-driver", area: H, title: "Update your graphics driver", always: true,
      what: "Installs the newest driver for your graphics card.", why: "Old or missing drivers are one of the most common causes of low FPS and stutter.",
      steps: "NVIDIA: NVIDIA App > Drivers. AMD: AMD Software > Driver & Software. Intel: Intel Driver & Support Assistant. Restart when it finishes.",
      undo: "Device Manager > Display adapters > your card > Properties > Driver > Roll Back Driver.", app: false },
    { id: "plug-in", area: H, title: "Laptops: plug in the charger", always: true,
      what: "Runs the laptop on mains power while gaming.", why: "Windows, the laptop and graphics drivers lower performance on battery.",
      steps: "Plug in the charger before you play. On gaming laptops also set the maker's app (Armoury Crate, Legion Space, OMEN Gaming Hub, MSI Center…) to Performance.", undo: "Unplug when you're done.", app: false },
    { id: "close-apps", area: H, title: "Close apps you aren't using", always: true,
      what: "Frees processor and memory for the game.", why: "Browsers with many tabs, launchers and recorders keep running in the background.",
      steps: "Press Ctrl+Shift+Esc to open Task Manager > Processes. Select an app you don't need and click End task. Don't end anything you don't recognise.", undo: "Open the app again.", app: false },
    { id: "game-mode", area: W, title: "Turn on Game Mode", what: "Windows gives your game priority and pauses some background work.", why: "Helps keep frame times steady while background tasks run.",
      steps: "Settings > Gaming > Game Mode > On.", undo: "Settings > Gaming > Game Mode > Off.", app: true },
    { id: "game-dvr", area: W, title: "Turn off background game recording", what: "Stops Xbox Game Bar recording gameplay in the background.", why: "Background recording uses processor, graphics card and disk.",
      steps: "Settings > Gaming > Captures > 'Record what happened' > Off.", undo: "Turn 'Record what happened' back on.", app: true },
    { id: "windowed-opt", area: W, title: "Optimizations for windowed games", what: "Lets Windows present borderless and windowed games more efficiently.", why: "Can lower input delay in borderless/windowed mode (Windows 11).",
      steps: "Settings > System > Display > Graphics > Change default graphics settings (Advanced graphics settings) > Optimizations for windowed games > On.", undo: "Turn the same switch Off.", app: true },
    { id: "refresh-rate", area: W, title: "Check your monitor's refresh rate (you change it yourself)", what: "Nothing is changed for you. Check whether your screen runs at its highest refresh rate, for example 144Hz instead of 60Hz, and change it yourself in Windows if it doesn't.", why: "Many high-refresh monitors are left at 60Hz, which caps what you see.",
      steps: "Settings > System > Display > Advanced display > Choose a refresh rate > the highest number. Windows asks you to keep or revert the change.", undo: "Choose the old number again in the same place.", app: false, checkOnly: true },
    { id: "fortnite-gpu", area: W, title: "Run Fortnite on your strongest graphics chip", what: "Tells Windows to use the dedicated graphics card for Fortnite.", why: "Laptops with two chips may run games on the weaker built-in one.",
      steps: "Settings > System > Display > Graphics > find Fortnite (or Add desktop app > FortniteClient-Win64-Shipping.exe) > Options > High performance.", undo: "Choose 'Let Windows decide'.", app: true },
    { id: "fortnite-settings", area: G, title: "Fortnite: frame cap, V-Sync and blur", what: "Fortnite's own video settings.", why: "A low frame cap or V-Sync holds FPS at a fixed number no matter how fast your PC is.",
      steps: "Fortnite > Settings > Video: Frame Rate Limit = your screen's refresh rate (or Unlimited), V-Sync Off, Motion Blur Off. Performance/Competitive: also lower Shadows, Effects, Post Processing and Global Illumination.", undo: "Set them back in the same menu.", app: true },
    { id: "windows-tips", area: W, title: "Turn off Windows tips and suggestions", what: "Stops tip and 'finish setting up' pop-ups.", why: "Fewer interruptions during games. No security effect.",
      steps: "Settings > System > Notifications > Additional settings > untick all three boxes.", undo: "Tick them again.", app: true },
    { id: "temp-clean", area: W, title: "Lio Tweaks cleanup (app only)", what: "Removes Lio Tweaks' own old log and backup files.", why: "Keeps the app's folder tidy. Never touches your files or Windows Temp.",
      steps: "Nothing to do by hand — this only applies if you use the Lio Tweaks Optimizer app.", undo: "Not needed (only Lio Tweaks files).", app: true },
    { id: "power-plan", area: W, title: "Best performance power mode", what: "Lets the processor and graphics card run at full speed.", why: "Balanced and power-saving modes can slow the PC down to save energy.",
      steps: "Settings > System > Power & battery > Power mode > Best performance.", undo: "Power mode > Balanced.", app: true, note: "Uses more power; laptops get warmer." },
    { id: "gpu-scheduling", area: W, title: "Hardware-accelerated GPU scheduling", what: "Lets the graphics card manage its own memory (supported cards, Windows 10 2004+).", why: "Can reduce delay on supported cards and drivers.",
      steps: "Settings > System > Display > Graphics > Change default graphics settings > Hardware-accelerated GPU scheduling > On. Restart.", undo: "Turn it Off and restart.", app: true, restart: true },
    { id: "visual-effects", area: W, title: "Fewer animations and transparency", what: "Turns off window animations and see-through effects.", why: "Makes Windows feel snappier, especially on slower PCs.",
      steps: "Settings > Accessibility > Visual effects > Transparency effects Off, Animation effects Off.", undo: "Turn both back On.", app: true },
    { id: "usb-suspend", area: W, title: "Keep USB devices awake", what: "Stops Windows putting your mouse, keyboard or controller to sleep.", why: "Avoids short dropouts when a device wakes up.",
      steps: "Control Panel > Power Options > Change plan settings > Change advanced power settings > USB settings > USB selective suspend > Disabled.", undo: "Set it back to Enabled.", app: true },
    { id: "mouse-accel", area: W, title: "Mouse acceleration off", what: "Turns off 'Enhance pointer precision'.", why: "The cursor moves the same distance for the same hand movement.",
      steps: "Settings > Bluetooth & devices > Mouse > Additional mouse settings > Pointer Options > untick Enhance pointer precision.", undo: "Tick it again.", app: true },
    { id: "keyboard-repeat", area: W, title: "Fastest key repeat", what: "Shortest delay before a held key repeats.", why: "Held keys respond sooner.",
      steps: "Control Panel > Keyboard > Repeat delay: Short, Repeat rate: Fast.", undo: "Move the sliders back.", app: true },
    { id: "accessibility-popups", area: W, title: "Stop the Sticky Keys pop-up", what: "Pressing Shift five times no longer opens the Sticky Keys box.", why: "Avoids the pop-up kicking you out of a game. If you use Sticky Keys it stays on.",
      steps: "Settings > Accessibility > Keyboard > Sticky keys > Keyboard shortcut for Sticky keys > Off.", undo: "Turn the shortcut back On.", app: true },
    { id: "nic-power", area: W, title: "Network adapter power saving off", what: "Stops Windows turning off the network adapter to save power.", why: "Avoids short disconnects and lag spikes.",
      steps: "Device Manager > Network adapters > your adapter > Properties > Power Management > untick 'Allow the computer to turn off this device to save power'.", undo: "Tick it again.", app: true, restart: true },
    { id: "delivery-optimization", area: W, title: "Stop Windows Update uploading to other PCs", what: "Windows still downloads and installs every update; it just stops sharing them.", why: "Frees your upload bandwidth.",
      steps: "Settings > Windows Update > Advanced options > Delivery Optimization > 'Allow downloads from other devices' > Off.", undo: "Turn it back On.", app: true },
    { id: "network-throttling", area: W, title: "Multimedia network throttling off (app only)", what: "Turns off a Windows limit on network traffic while media plays.", why: "Can help when music or video plays during games.",
      steps: "This is a registry setting. Lio Tweaks doesn't recommend editing the registry by hand — the app changes it with a backup and Undo.", undo: "App: Undo.", app: true, restart: true },
    { id: "dns-cloudflare", area: W, title: "Optional: Cloudflare DNS", optional: true, what: "Uses Cloudflare DNS (1.1.1.1) to look up website and game server addresses instead of your internet provider.", why: "Can help if your provider's DNS is slow or failing. It does NOT lower in-game ping. Some school or work networks require their own DNS.",
      steps: "Settings > Network & internet > Wi-Fi or Ethernet > Hardware properties > DNS server assignment > Edit > Manual > IPv4 On > Preferred 1.1.1.1, Alternate 1.0.0.1 > Save.", undo: "Same place > DNS server assignment > Automatic (DHCP).", app: true },
    { id: "flush-dns", area: W, title: "Clear the DNS cache", what: "Makes Windows look up website and game server addresses fresh.", why: "Fixes 'can't connect' after network changes.",
      steps: "Start > type cmd > Command Prompt > type  ipconfig /flushdns  and press Enter.", undo: "Not needed (Windows rebuilds it automatically).", app: true }
  ];
  O.fix = (id) => O.FIXES.find(f => f.id === id);
  O.fixesFor = (preset) => { const ids = O.presetIds(preset); return O.FIXES.filter(f => f.always || ids.includes(f.id)); };

  /* =========================================================
     Device readings the BROWSER really provides
     ========================================================= */
  O.measureRefresh = () => new Promise((resolve) => {
    const times = []; let prev = null, done = false;
    const finish = (v) => { if (!done) { done = true; resolve(v); } };
    const tick = (t) => { if (prev !== null) times.push(t - prev); prev = t; if (times.length < 60) requestAnimationFrame(tick); else { times.sort((a, b) => a - b); const m = times[Math.floor(times.length / 2)]; finish(m > 0 ? Math.round(1000 / m) : null); } };
    requestAnimationFrame(tick); setTimeout(() => finish(null), 2500);
  });
  O.gpu = () => {
    try {
      const gl = document.createElement("canvas").getContext("webgl");
      if (!gl) return null;
      const ext = gl.getExtension("WEBGL_debug_renderer_info");
      return String((ext ? gl.getParameter(ext.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER)) || "").replace(/^ANGLE \((.*)\)$/, "$1").replace(/, ?(Direct3D|D3D|vs_|ps_)\S*.*$/i, "").trim() || null;
    } catch (e) { return null; }
  };
  O.os = async () => {
    try {
      if (navigator.userAgentData?.platform === "Windows" && navigator.userAgentData.getHighEntropyValues) {
        const v = await navigator.userAgentData.getHighEntropyValues(["platformVersion"]);
        const major = parseInt(v.platformVersion, 10);
        if (major >= 13) return { label: "Windows 11", windows: true };
        if (major >= 1) return { label: "Windows 10", windows: true };
        return { label: "Windows 10 or 11", windows: true };   // version not shared
      }
    } catch (e) { /* not supported */ }
    const ua = navigator.userAgent;
    if (/Windows NT 10/.test(ua)) return { label: "Windows 10 or 11", windows: true };
    if (/CrOS/.test(ua)) return { label: "ChromeOS", windows: false };
    if (/iPhone|iPad|iPod/.test(ua)) return { label: "iOS / iPadOS", windows: false };   // before Mac: iPhones say "like Mac OS X"
    if (/Android/.test(ua)) return { label: "Android", windows: false };
    if (/Mac OS X/.test(ua)) return { label: "macOS", windows: false };
    if (/Linux/.test(ua)) return { label: "Linux", windows: false };
    return { label: "Unknown", windows: false };
  };
  O.battery = async () => {
    try { if (!navigator.getBattery) return null; const b = await navigator.getBattery(); return { level: Math.round(b.level * 100), charging: !!b.charging }; }
    catch (e) { return null; }
  };
  O.scanDevice = async () => {
    const [os, hz, bat] = await Promise.all([O.os(), O.measureRefresh(), O.battery()]);
    const dpr = window.devicePixelRatio || 1;
    return { os, hz, battery: bat, gpu: O.gpu(), threads: navigator.hardwareConcurrency || null, memory: navigator.deviceMemory || null,
      screen: `${Math.round(screen.width * dpr)}×${Math.round(screen.height * dpr)}` };
  };
  // What the readings suggest. Only things that follow from real readings.
  O.bottlenecks = (d) => {
    const out = [], g = (d.gpu || "").toLowerCase();
    if (/swiftshader|llvmpipe|software|basic render/.test(g)) out.push({ lvl: "bad", t: "Graphics are running in software mode", d: "Your browser reports a software renderer. Usually the graphics driver is missing or broken (or hardware acceleration is off in the browser). Install your graphics driver first." });
    else if (/intel.*(uhd|hd graphics|iris)|radeon\(tm\) (vega )?graphics|amd radeon graphics|apple m\d/.test(g)) out.push({ lvl: "check", t: "Built-in graphics chip reported", d: "The browser is using a built-in graphics chip. If your PC also has an NVIDIA/AMD card, make sure games use it (see 'Run Fortnite on your strongest graphics chip'). If it's the only chip, lower in-game graphics matter most." });
    if (d.threads && d.threads <= 4) out.push({ lvl: "check", t: `${d.threads} processor threads`, d: "Modern games like 6 or more. Closing background apps matters more on this PC." });
    if (d.memory && d.memory < 8) out.push({ lvl: "check", t: `About ${d.memory} GB of memory reported`, d: "16 GB is recommended for modern games. Close browsers and launchers before playing." });
    if (d.battery && !d.battery.charging) out.push({ lvl: "bad", t: `Running on battery (${d.battery.level}%)`, d: "Laptops slow down on battery. Plug in the charger before gaming." });
    if (d.hz && d.hz <= 61) out.push({ lvl: "check", t: `This screen is refreshing about ${d.hz} times per second`, d: "If your monitor is sold as 120/144Hz or higher, it's set to 60Hz — see 'Check your monitor's refresh rate'. (Browsers can also be limited to 60 on battery or power-saving.)" });
    return out;
  };

  /* =========================================================
     Network test: real timings from this device
     ========================================================= */
  O.targets = [
    { name: "Cloudflare (nearby server)", url: () => `https://speed.cloudflare.com/__down?bytes=0&r=${Math.random().toString(36).slice(2)}` },
    { name: "Lio Tweaks server", url: () => `assets/ping.txt?r=${Math.random().toString(36).slice(2)}` }
  ];
  O.once = async (url, timeout = 2000) => {
    const ctrl = new AbortController(), timer = setTimeout(() => ctrl.abort(), timeout), t0 = performance.now();
    try { const r = await fetch(url, { cache: "no-store", credentials: "omit", signal: ctrl.signal }); await r.arrayBuffer(); if (!r.ok) throw new Error("HTTP " + r.status); return performance.now() - t0; }
    finally { clearTimeout(timer); }
  };
  O.stats = (rtts, sent) => {
    const s = [...rtts].sort((a, b) => a - b), n = s.length;
    const median = n ? (n % 2 ? s[(n - 1) / 2] : (s[n / 2 - 1] + s[n / 2]) / 2) : null;
    let j = 0; for (let i = 1; i < rtts.length; i++) j += Math.abs(rtts[i] - rtts[i - 1]);
    return { sent, ok: n, lost: sent - n, loss: sent ? Math.round((sent - n) / sent * 1000) / 10 : 0,
      median: median === null ? null : Math.round(median), jitter: rtts.length > 1 ? Math.round(j / (rtts.length - 1) * 10) / 10 : 0,
      low: n ? Math.round(s[0]) : null, high: n ? Math.round(s[n - 1]) : null };
  };
  O.netTest = async (count, onProgress) => {
    let target = null;
    for (const t of O.targets) { try { await O.once(t.url(), 3000); target = t; break; } catch (e) { /* next */ } }
    if (!target) throw new Error("Couldn't reach any test server. Check that this device is online, then try again.");
    for (let i = 0; i < 2; i++) { try { await O.once(target.url()); } catch (e) { /* warm-up */ } }
    const rtts = [];
    for (let i = 0; i < count; i++) { try { rtts.push(await O.once(target.url())); } catch (e) { /* lost */ } if (onProgress) onProgress(i + 1, count); await sleep(120); }
    return { target: target.name, rtts, ...O.stats(rtts, count) };
  };
  O.connType = () => {
    const c = navigator.connection; const t = c && c.type;
    if (t === "wifi") return "Wi-Fi"; if (t === "ethernet") return "Ethernet"; if (t === "cellular") return "Mobile data";
    return null;   // most desktop browsers don't say
  };
  O.netProblems = (s, conn) => {
    const p = [];
    if (s.median >= 80) p.push({ lvl: "bad", t: `High delay (${s.median} ms)`, d: "Your connection adds a lot of delay before traffic reaches a game server.", help: "ping" });
    else if (s.median >= 40) p.push({ lvl: "check", t: `Moderate delay (${s.median} ms)`, d: "Fine for most games; competitive players may notice it.", help: "ping" });
    if (s.jitter >= 15) p.push({ lvl: "bad", t: `Unstable connection (jitter ${s.jitter} ms)`, d: "Delay jumps around — this shows up as rubber-banding or shots not registering.", help: conn === "Ethernet" ? "eth" : "wifi" });
    else if (s.jitter >= 5) p.push({ lvl: "check", t: `Some variation (jitter ${s.jitter} ms)`, d: "You may notice the odd stutter.", help: conn === "Ethernet" ? "eth" : "wifi" });
    if (s.lost > 0) p.push({ lvl: s.loss >= 5 ? "bad" : "check", t: `${s.lost} of ${s.sent} requests lost (${s.loss}%)`, d: "Some test requests didn't come back in time — a sign of packet loss.", help: "loss" });
    if (conn === "Wi-Fi") p.push({ lvl: "check", t: "You're on Wi-Fi", d: "An Ethernet cable is the biggest single fix for lag spikes.", help: "wifi" });
    return p;
  };

  /* =========================================================
     Rendering
     ========================================================= */
  const lvlTag = { good: '<span class="oc-tag good">OK</span>', check: '<span class="oc-tag check">Check</span>', bad: '<span class="oc-tag bad">Fix</span>', na: '<span class="oc-tag na">Not available</span>' };
  const problemList = (items) => items.map(i => `<div class="oc-problem ${i.lvl}">${lvlTag[i.lvl]}<div><b>${esc(i.t)}</b><p>${esc(i.d)}</p></div></div>`).join("");
  // Which products include the Windows app features of each page (see public/products.json "grants")
  const PRODUCT_LINKS = {
    fps: '<a href="#/store/lio-fps-boost">Lio FPS Boost</a>, <a href="#/store/lio-ultimate-tweaks">Lio Ultimate Tweaks</a>, the <a href="#/store/ultimate-bundle">Ultimate Bundle</a> and <a href="#/pro">Pro</a>',
    network: '<a href="#/store/lio-ping-reducer">Lio Ping Reducer</a>, <a href="#/store/lio-ultimate-tweaks">Lio Ultimate Tweaks</a>, the <a href="#/store/ultimate-bundle">Ultimate Bundle</a> and <a href="#/pro">Pro</a>',
    health: 'every Windows product (<a href="#/store/lio-fps-boost">Lio FPS Boost</a>, <a href="#/store/lio-ping-reducer">Lio Ping Reducer</a>, <a href="#/store/lio-ultimate-tweaks">Lio Ultimate Tweaks</a>), the <a href="#/store/ultimate-bundle">Ultimate Bundle</a> and <a href="#/pro">Pro</a>'
  };
  const appNote = (what, page) => `<div class="oc-app" data-oc-products="${page}"><b>Want this done for you?</b> The Lio Tweaks Optimizer app for Windows ${what} It explains each change, asks before applying it, backs up your settings first and has Undo for every change. Included with ${PRODUCT_LINKS[page]}.${LT.store && LT.store.loaded && LT.store.has && LT.store.has(page === "network" ? "pack:network" : "pack:fps") ? ' <b>You already have it</b> — download it from your <a href="#/dashboard">Dashboard</a>.' : ""}</div>`;

  function fixCard(f) {
    const done = !!O.getDone()[f.id];
    return `<details class="oc-fix${done ? " done" : ""}" data-fix="${f.id}">
      <summary><span class="oc-area">${esc(f.area)}</span><span class="oc-fix-title">${esc(f.title)}</span>${done ? '<span class="oc-tag good">Done</span>' : ""}${f.restart ? '<span class="oc-tag check">Restart</span>' : ""}</summary>
      <dl class="oc-explain">
        <dt>What it changes</dt><dd>${esc(f.what)}</dd>
        <dt>Why</dt><dd>${esc(f.why)}${f.note ? " " + esc(f.note) : ""}</dd>
        <dt>How to do it</dt><dd>${esc(f.steps)}</dd>
        <dt>How to undo it</dt><dd>${esc(f.undo)}</dd>
        ${f.app ? "<dt>Lio Tweaks app</dt><dd>Can apply and undo this for you (one click each, after you confirm).</dd>" : ""}
        ${f.checkOnly ? "<dt>Lio Tweaks app</dt><dd>Check only. The app shows you this setting and how to change it, but never changes your display, so Apply, Optimize and Undo can't change it.</dd>" : ""}
      </dl>
      <label class="oc-check"><input type="checkbox" data-done="${f.id}" ${done ? "checked" : ""}> I've done this (saved on this device)</label>
    </details>`;
  }
  function bindFixes(root) {
    root.querySelectorAll("input[data-done]").forEach(cb => cb.addEventListener("change", () => {
      const id = cb.dataset.done;
      const ok = O.setDone(id, cb.checked);
      const card = cb.closest(".oc-fix"); card.classList.toggle("done", cb.checked);
      const sum = card.querySelector("summary"); sum.querySelectorAll(".oc-tag.good").forEach(t => t.remove());
      if (cb.checked) sum.querySelector(".oc-fix-title").insertAdjacentHTML("afterend", '<span class="oc-tag good">Done</span>');
      if (!ok) LT.toast("Couldn't save on this device (storage is blocked).", "err");
    }));
  }
  function crumbs(title) { return `<nav class="oc-crumbs"><a href="#/optimize">Optimization Center</a> <span>›</span> ${esc(title)}</nav>`; }
  function setHead(eyebrow, titleHtml, lead) { $("#ocEyebrow").textContent = eyebrow; $("#ocTitle").innerHTML = titleHtml; $("#ocLead").textContent = lead; }

  /* ---------- Hub ---------- */
  function renderHub(root) {
    setHead("Gaming Optimization Center", 'GAMING OPTIMIZATION <span class="y">CENTER</span>', "Scan, understand and fix what holds your games back. Every change is explained first, and nothing changes without your OK.");
    root.innerHTML = `
      <div class="oc-cards big">
        <a class="oc-card" href="#/optimize/fps" data-card="fps"><span class="oc-ico" aria-hidden="true">⚡</span><h3>FPS Boost</h3><p>Check your hardware and Windows version, find likely bottlenecks and get safe Windows and game settings — with presets.</p><span class="oc-go">Improve My FPS →</span></a>
        <a class="oc-card" href="#/optimize/network" data-card="network"><span class="oc-ico" aria-hidden="true">📶</span><h3>Network Boost</h3><p>Measure delay, jitter and lost requests from this device, then follow fixes for high ping, packet loss, Wi-Fi and Ethernet.</p><span class="oc-go">Fix My Network →</span></a>
        <a class="oc-card" href="#/optimize/health" data-card="health"><span class="oc-ico" aria-hidden="true">🩺</span><h3>PC Health Check</h3><p>See what this device reports, which readings need Windows, and how to check CPU, GPU, RAM, storage and temperatures.</p><span class="oc-go">Scan My PC →</span></a>
      </div>
      <div class="oc-honest">
        <p><b>What the website can and can't do.</b> Browsers block websites from reading CPU, GPU and RAM use, temperatures, disk space, startup apps and running programs, and from changing Windows settings. So here you get real browser measurements, clear "Not available in a browser" labels and step-by-step fixes you apply yourself.</p>
        <p>The Lio Tweaks Optimizer app for Windows — included with <a href="#/store/lio-fps-boost">Lio FPS Boost</a>, <a href="#/store/lio-ping-reducer">Lio Ping Reducer</a>, <a href="#/store/lio-ultimate-tweaks">Lio Ultimate Tweaks</a>, the <a href="#/store/ultimate-bundle">Ultimate Bundle</a> and <a href="#/pro">Pro</a> — adds the full PC scan, all readings Windows provides, presets and one-click changes — each explained first, applied only after you say Yes, and undoable. Lio Tweaks never turns off your antivirus, firewall or other security protections, and doesn't promise specific FPS gains.</p>
      </div>`;
  }

  /* ---------- FPS Boost ---------- */
  function renderFps(root) {
    setHead("Optimization Center · FPS Boost", 'FPS <span class="y">BOOST</span>', "Find what may be holding your FPS back and the safe changes that can help. Results depend on your PC and game — no specific FPS gain is promised.");
    root.innerHTML = crumbs("FPS Boost") + `
      <div class="oc-hero">
        <button type="button" class="btn big oc-big" id="ocFpsScan">⚡ Improve My FPS</button>
        <p class="muted">Checks what this browser can measure on this device (Windows version, graphics, processor threads, memory, screen refresh, battery). Nothing is changed.</p>
      </div>
      <div id="ocFpsResult" class="oc-section" aria-live="polite"></div>
      <div class="oc-section">
        <h2 class="oc-h2">Choose a preset</h2>
        <div class="oc-presets" role="radiogroup" aria-label="Preset">
          ${Object.entries(O.PRESETS).map(([k, p]) => `<button type="button" class="oc-preset${k === O.state.preset ? " active" : ""}" role="radio" aria-checked="${k === O.state.preset}" data-preset="${k}"><b>${esc(p.name)}</b><span>${esc(p.text)}</span></button>`).join("")}
        </div>
        <p class="small muted" id="ocPresetCount"></p>
        <div id="ocFixList"></div>
        ${appNote("can apply this preset (only the parts your product includes).", "fps")}
      </div>`;
    const drawFixes = () => {
      const list = O.fixesFor(O.state.preset);
      $("#ocPresetCount").textContent = `${O.PRESETS[O.state.preset].name}: ${list.length} recommendations. Open one to read what it changes and how to undo it before you do it.`;
      $("#ocFixList").innerHTML = list.map(fixCard).join("");
      bindFixes($("#ocFixList"));
    };
    root.querySelectorAll("[data-preset]").forEach(b => b.addEventListener("click", () => {
      O.state.preset = b.dataset.preset;
      root.querySelectorAll("[data-preset]").forEach(x => { const on = x === b; x.classList.toggle("active", on); x.setAttribute("aria-checked", String(on)); });
      drawFixes();
    }));
    drawFixes();
    $("#ocFpsScan").addEventListener("click", async (e) => {
      const btn = e.currentTarget; LT.busy(btn, true, "Scanning…");
      try { O.state.device = await O.scanDevice(); showFps(O.state.device); }
      catch (err) { $("#ocFpsResult").innerHTML = `<div class="result-block warn"><h4>Scan failed</h4><p>${esc(err.message)}</p></div>`; }
      finally { LT.busy(btn, false); }
    });
    if (O.state.device) showFps(O.state.device);
  }
  function deviceRows(d) {
    const row = (k, v, na) => `<tr><th>${esc(k)}</th><td${na ? ' class="na"' : ""}>${v}</td></tr>`;
    return row("Windows version", esc(d.os.label) + (d.os.windows ? "" : ' <span class="muted small">(not a Windows PC — Windows steps won\'t apply)</span>')) +
      row("Graphics", d.gpu ? esc(d.gpu) : "Hidden by this browser", !d.gpu) +
      row("Processor threads", d.threads ? String(d.threads) : "Not reported", !d.threads) +
      row("Memory installed", d.memory ? `at least ${d.memory} GB <span class="muted small">(browsers report at most 8)</span>` : "Not reported", !d.memory) +
      row("Screen", `${esc(d.screen)}${d.hz ? `, about ${d.hz}Hz in this tab` : ""}`) +
      row("Battery", d.battery ? `${d.battery.level}%, ${d.battery.charging ? "charging / plugged in" : "on battery"}` : "Not reported (desktop, or this browser doesn't share it)", !d.battery) +
      row("CPU usage", NA, true) + row("GPU usage", NA, true) + row("RAM usage", NA, true) + row("Storage space", NA, true) + row("Background apps", NA, true);
  }
  function showFps(d) {
    const b = O.bottlenecks(d);
    $("#ocFpsResult").innerHTML = `
      <div class="oc-two">
        <div class="card"><h3>Your device</h3><table class="oc-table">${deviceRows(d)}</table>
          <p class="small muted">Measured in this browser just now. "Not available in a browser" means websites aren't allowed to read it — the Lio Tweaks app reads these from Windows.</p></div>
        <div><h3 class="oc-h3">Possible bottlenecks</h3>${b.length ? problemList(b) : '<div class="oc-problem good">' + lvlTag.good + '<div><b>Nothing obvious from what the browser can see.</b><p>Usage, temperatures and background apps can only be checked in Windows (or with the Lio Tweaks app).</p></div></div>'}
          <p class="small muted">Recommendations below may improve smoothness or input delay. How much depends on your PC and game.</p></div>
      </div>`;
  }

  /* ---------- Network Boost ---------- */
  const HELP = {
    test: { name: "Connection Test" },
    ping: { name: "High Ping Help", items: [
      ["Pick the closest server region", "Ping mostly comes from distance to the game server.", "Fortnite: Settings > Game > Matchmaking Region (lowest ms). Other games have a similar setting.", "Choose your old region again."],
      ["Pause other traffic while you play", "Downloads, updates, cloud backups and 4K streaming on any device fill the connection.", "Pause Steam/Epic/console downloads and streaming on other devices while gaming.", "Resume them afterwards."],
      ["Use Ethernet", "A cable removes Wi-Fi delay and interference.", "Plug the PC into the router with an Ethernet cable.", "Unplug the cable."],
      ["Restart the router", "Clears a router that has slowed down.", "Unplug the router (and modem) for 30 seconds, plug back in, wait 2 minutes.", "Nothing to undo."],
      ["Be careful of 'ping boosters'", "Changing DNS does not lower in-game ping. Tools that promise lower ping can't change the distance to the server.", "No action needed.", "—"]] },
    loss: { name: "Packet Loss Help", items: [
      ["Find where the loss happens", "Loss inside your home is usually Wi-Fi; loss outside is your provider.", "Run the Connection Test on Wi-Fi, then with a cable. If the cable fixes it, the problem is Wi-Fi.", "—"],
      ["Restart router and modem", "Fixes many temporary faults.", "Unplug both for 30 seconds, plug the modem in first, then the router.", "Nothing to undo."],
      ["Check cables", "Damaged or loose cables cause loss.", "Re-seat the Ethernet and modem cables; replace damaged ones.", "—"],
      ["Contact your provider if it continues", "Loss on a cable with a restarted router is usually on the provider's side.", "Tell them the loss % and the times it happened (this page shows them).", "—"]] },
    wifi: { name: "Wi-Fi Optimization", items: [
      ["Use 5 GHz (or 6 GHz)", "Less interference and lower delay than 2.4 GHz.", "Connect to the network name ending in 5G / 5GHz if your router has one.", "Connect to the old network again."],
      ["Get closer to the router", "Walls, floors and metal weaken the signal.", "Move the PC or router so there are fewer walls in between; keep the router up high and in the open.", "Move it back."],
      ["Fewer devices streaming", "Every device shares the same airtime.", "Pause video streaming and downloads on other devices while gaming.", "—"],
      ["Update the Wi-Fi driver", "Old drivers can cause drops.", "Download the newest Wi-Fi driver from your PC or motherboard maker's website.", "Device Manager > Network adapters > Roll Back Driver."],
      ["Wi-Fi adapter power saving off", "Stops Windows putting the adapter to sleep.", "Device Manager > Network adapters > your Wi-Fi adapter > Properties > Power Management > untick 'Allow the computer to turn off this device'.", "Tick it again."]] },
    eth: { name: "Ethernet Optimization", items: [
      ["Check the link speed", "A 100 Mbps link usually means a damaged cable or old port.", "Settings > Network & internet > Ethernet > Link speed should say 1000/1000 (Mbps) or more.", "—"],
      ["Use a good cable", "Cat5e, Cat6 or newer cables carry gigabit reliably.", "Replace old, flat or damaged cables.", "—"],
      ["Plug straight into the router", "Old switches and hubs add problems.", "Connect the PC directly to a router port.", "Reconnect as before."],
      ["Update the network driver", "Fixes known connection bugs.", "Get the newest LAN driver from your motherboard or PC maker's website.", "Device Manager > Roll Back Driver."],
      ["Adapter power saving off", "Stops Windows turning the adapter off.", "Device Manager > Network adapters > your Ethernet adapter > Properties > Power Management > untick the power saving box.", "Tick it again."]] }
  };
  function helpHtml(k) {
    const h = HELP[k];
    return `<h2 class="oc-h2">${esc(h.name)}</h2>` + h.items.map(([t, why, how, undo]) => `<details class="oc-fix"><summary><span class="oc-fix-title">${esc(t)}</span></summary>
      <dl class="oc-explain"><dt>Why</dt><dd>${esc(why)}</dd><dt>How to do it</dt><dd>${esc(how)}</dd><dt>How to undo it</dt><dd>${esc(undo)}</dd></dl></details>`).join("");
  }
  function renderNetwork(root, topic) {
    setHead("Optimization Center · Network Boost", 'NETWORK <span class="y">BOOST</span>', "Test your connection from this device, see what's wrong, and read every fix before you make it. Lio Tweaks never turns off your firewall, antivirus or other security protections.");
    const conn = O.connType();
    root.innerHTML = crumbs("Network Boost") + `
      <div class="oc-hero">
        <button type="button" class="btn big oc-big" id="ocNetRun">📶 Fix My Network</button>
        <div class="oc-hero-side">
          <label for="ocConn">Connection</label>
          <select id="ocConn">
            <option value="">${conn ? `${esc(conn)} (reported by this browser)` : "Not reported by this browser — choose"}</option>
            <option value="Wi-Fi">Wi-Fi</option><option value="Ethernet">Ethernet (cable)</option>
          </select>
        </div>
      </div>
      <div class="ps-progress"><div class="ps-bar" id="ocNetBar"></div></div>
      <p class="msg" id="ocNetMsg"></p>
      <div class="oc-tabs" role="tablist">${Object.entries(HELP).map(([k, h]) => `<button type="button" class="ps5-tab${k === topic ? " active" : ""}" role="tab" aria-selected="${k === topic}" data-topic="${k}">${esc(h.name)}</button>`).join("")}</div>
      <div id="ocNetResult" class="oc-section" aria-live="polite"></div>
      <div id="ocNetHelp" class="oc-section"></div>
      <div class="oc-section"><h2 class="oc-h2">Windows network settings</h2><p class="small muted">Open one to read what it changes and how to undo it before you do it.</p><div id="ocNetFixes">${["nic-power", "delivery-optimization", "network-throttling", "flush-dns", "dns-cloudflare"].map(id => fixCard(O.fix(id))).join("")}</div></div>
      ${appNote("can also turn off network adapter power saving, network throttling and Windows Update uploading and measures ping to your router to tell home Wi-Fi problems from provider problems.", "network")}`;
    const showTopic = (k) => {
      root.querySelectorAll("[data-topic]").forEach(x => { const on = x.dataset.topic === k; x.classList.toggle("active", on); x.setAttribute("aria-selected", String(on)); });
      $("#ocNetHelp").innerHTML = k === "test" ? "" : helpHtml(k);
      if (k !== "test") history.replaceState(null, "", `#/optimize/network/${k}`); else history.replaceState(null, "", "#/optimize/network");
    };
    root.querySelectorAll("[data-topic]").forEach(b => b.addEventListener("click", () => {
      showTopic(b.dataset.topic);
      if (b.dataset.topic === "test") $("#ocNetRun").click();
    }));
    $("#ocNetRun").addEventListener("click", runNet);
    bindFixes($("#ocNetFixes"));
    showTopic(HELP[topic] ? topic : "test");
    if (O.state.net) showNet(O.state.net);
  }
  async function runNet() {
    const btn = $("#ocNetRun"), msg = $("#ocNetMsg"), bar = $("#ocNetBar");
    if (btn.disabled) return;
    LT.busy(btn, true, "Testing…"); LT.msg(msg, "Sending 30 tiny requests (about 2 KB in total)…"); bar.style.width = "0%";
    try {
      const r = await O.netTest(30, (i, n) => { bar.style.width = `${Math.round(i / n * 100)}%`; });
      O.state.net = r; LT.msg(msg, ""); showNet(r);
    } catch (err) { LT.msg(msg, err.message, "err"); }
    finally { LT.busy(btn, false); }
  }
  function showNet(r) {
    const conn = $("#ocConn")?.value || O.connType() || null;
    if (!r.ok) { $("#ocNetResult").innerHTML = `<div class="result-block warn"><h4>No replies</h4><p>Every test request was lost. Check that this device is online.</p></div>`; return; }
    const p = O.netProblems(r, conn);
    $("#ocNetResult").innerHTML = `
      <div class="oc-two">
        <div class="card"><h3>Results <span class="oc-tag good">Measured</span></h3>
          <table class="oc-table">
            <tr><th>Delay (median)</th><td>${r.median} ms <span class="muted small">(lowest ${r.low}, highest ${r.high})</span></td></tr>
            <tr><th>Jitter</th><td>${r.jitter} ms</td></tr>
            <tr><th>Lost requests</th><td>${r.lost} of ${r.sent} (${r.loss}%)</td></tr>
            <tr><th>Connection</th><td${conn ? "" : ' class="na"'}>${conn ? esc(conn) : "Not reported by this browser — choose it above"}</td></tr>
            <tr><th>Test server</th><td>${esc(r.target)}</td></tr>
          </table>
          <p class="small muted">Timed web requests from this device to a nearby server. This measures your home network and internet, not the ping to a specific game server, and "lost requests" are web requests that timed out (browsers can't send ping packets).</p></div>
        <div><h3 class="oc-h3">What we found</h3>${p.length ? problemList(p) : `<div class="oc-problem good">${lvlTag.good}<div><b>No connection problems found in this test.</b><p>If games still lag, the game server may be far away or busy — check your region setting.</p></div></div>`}
          ${p.length ? `<p class="small muted">Open the matching help topic above for step-by-step fixes, each explained before you do it.</p>` : ""}</div>
      </div>`;
  }

  /* ---------- PC Health Check ---------- */
  function renderHealth(root) {
    setHead("Optimization Center · PC Health Check", 'PC HEALTH <span class="y">CHECK</span>', "See what this device reports. Readings a website isn't allowed to see are clearly marked — never guessed.");
    root.innerHTML = crumbs("PC Health Check") + `
      <div class="oc-hero">
        <button type="button" class="btn big oc-big" id="ocHealthScan">🩺 Scan My PC</button>
        <p class="muted">Reads what the browser shares. Nothing is changed.</p>
      </div>
      <div id="ocHealthResult" class="oc-section" aria-live="polite"></div>
      <div class="oc-section">
        <h2 class="oc-h2">Check the rest yourself in Windows</h2>
        ${[["CPU, GPU and RAM usage", "Press Ctrl+Shift+Esc > Performance. Click CPU, Memory and GPU on the left to see live use. Close what you don't need on the Processes tab."],
           ["Temperatures", "Task Manager > Performance > GPU shows the graphics card temperature on many PCs. CPU temperature needs your PC maker's app or the BIOS; Windows doesn't show it."],
           ["Storage", "Settings > System > Storage shows free space and what uses it. Keep at least 15% free on your Windows drive."],
           ["Startup apps", "Task Manager > Startup apps. Right-click an app you don't need at startup > Disable. Right-click > Enable to undo."],
           ["Background processes", "Task Manager > Processes, sorted by CPU or Memory. Only end tasks you recognise."]]
          .map(([t, d]) => `<details class="oc-fix"><summary><span class="oc-fix-title">${esc(t)}</span></summary><p class="oc-steps">${esc(d)}</p></details>`).join("")}
        ${appNote("shows all of these on one screen with SCAN MY PC: CPU, graphics, memory and storage use, temperatures when the PC shares them, startup apps and background processes. It only reads — it never closes apps or turns off startup apps for you.", "health")}
      </div>`;
    $("#ocHealthScan").addEventListener("click", async (e) => {
      const btn = e.currentTarget; LT.busy(btn, true, "Scanning…");
      try { O.state.device = await O.scanDevice(); showHealth(O.state.device); } finally { LT.busy(btn, false); }
    });
    if (O.state.device) showHealth(O.state.device);
  }
  O.healthRows = (d) => [
    ["CPU usage", null], ["GPU usage", null], ["RAM usage", null], ["Storage usage", null], ["Temperature", null], ["Startup apps", null], ["Background processes", null],
    ["Windows version", d.os.label], ["Processor threads", d.threads ? String(d.threads) : null], ["Memory installed", d.memory ? `at least ${d.memory} GB (browser maximum 8)` : null],
    ["Graphics", d.gpu], ["Battery", d.battery ? `${d.battery.level}%, ${d.battery.charging ? "charging / plugged in" : "on battery"}` : null]
  ];
  function showHealth(d) {
    const rows = O.healthRows(d);
    $("#ocHealthResult").innerHTML = `<div class="card"><h3>Scan results</h3><table class="oc-table oc-health">${rows.map(([k, v]) =>
      `<tr><th>${esc(k)}</th><td${v ? "" : ' class="na"'}>${v ? esc(v) + " " + lvlTag.good.replace("OK", "Read") : lvlTag.na + ` <span class="muted small">${["CPU usage", "GPU usage", "RAM usage", "Storage usage", "Temperature", "Startup apps", "Background processes"].includes(k) ? "Browsers don't let websites read this." : "This browser didn't share it."}</span>`}</td></tr>`).join("")}</table>
      <p class="small muted">${rows.filter(r => !r[1]).length} of ${rows.length} readings aren't available to a website. See "Check the rest yourself" below, or use the Lio Tweaks app.</p></div>`;
  }

  /* ---------- Route ---------- */
  LT.routes.optimize = {
    onEnter(param) {
      const root = $("#ocRoot"); if (!root) return;
      const [page, sub] = String(param || "").split("/");
      if (page === "fps") { LT.markRecent("#/optimize/fps", "FPS Boost"); renderFps(root); }
      else if (page === "network") { LT.markRecent("#/optimize/network", "Network Boost"); renderNetwork(root, sub || "test"); }
      else if (page === "health") { LT.markRecent("#/optimize/health", "PC Health Check"); renderHealth(root); }
      else renderHub(root);
    }
  };
})(window.LT);
