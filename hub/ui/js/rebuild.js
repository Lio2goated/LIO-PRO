const nav = [
  ["dashboard","Dashboard","layout"],["games","Game Library","games"],["inputs","Controller & KBM","keyboard"],["fortnite","Fortnite Tweaks","zap"],["optimizer","Game Optimizer","zap"],
  ["fps","FPS Optimizer","gauge"],["downloads","Downloads Center","file"],["network","Network & Ping","wifi"],["macros","Macro Studio","keyboard"],
  ["streaming","Streaming Center","video"],["monitor","Live Monitor","activity"],["reports","Reports","file"],
  ["void","Void AI","brain"],["settings","Settings","settings"]
];
const icons = {
 layout:'<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
 games:'<path d="M6 12h4m-2-2v4m7-1h.01M18 10h.01"/><path d="M7 7h10a4 4 0 0 1 3.8 5.2l-1 3A2 2 0 0 1 17 16l-2-2H9l-2 2a2 2 0 0 1-2.8-.8l-1-3A4 4 0 0 1 7 7Z"/>',
 zap:'<path d="m13 2-3 9h7l-6 11 2-9H6l7-11Z"/>', gauge:'<path d="M12 14 16 8"/><path d="M20.2 15a9 9 0 1 0-16.4 0"/><path d="M12 14a2 2 0 1 0 0 .01"/>',
 wifi:'<path d="M5 9a11 11 0 0 1 14 0M8 12a6.5 6.5 0 0 1 8 0m-5 4a2 2 0 0 1 2 0"/><path d="M12 19h.01"/>',
 keyboard:'<rect x="2" y="5" width="20" height="14" rx="2"/><path d="M6 9h.01M9 9h.01M12 9h.01M15 9h.01M18 9h.01M6 12h.01M9 12h.01M12 12h.01M15 12h.01M18 12h.01M8 15h8"/>',
 video:'<rect x="3" y="5" width="13" height="14" rx="2"/><path d="m16 10 5-3v10l-5-3"/>',
 activity:'<path d="M3 12h4l3-8 4 16 3-8h4"/>',file:'<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8Z"/><path d="M14 2v6h6M8 13h8m-8 4h8"/>',
 brain:'<path d="M12 18V5a3 3 0 0 0-5.8-1A4 4 0 0 0 4 11a4 4 0 0 0 2 7 3 3 0 0 0 6 0Zm0-13a3 3 0 0 1 5.8-1A4 4 0 0 1 20 11a4 4 0 0 1-2 7 3 3 0 0 1-6 0"/>',
 settings:'<circle cx="12" cy="12" r="3"/><path d="m19.4 15 .1.1 1.4 1.1-1.4 2.4-1.7-.6a8 8 0 0 1-1.5.9l-.3 1.8h-2.8l-.3-1.8a8 8 0 0 1-1.5-.9l-1.7.6-1.4-2.4 1.4-1.1a7 7 0 0 1 0-1.8l-1.4-1.1 1.4-2.4 1.7.6a8 8 0 0 1 1.5-.9l.3-1.8h2.8l.3 1.8a8 8 0 0 1 1.5.9l1.7-.6 1.4 2.4-1.4 1.1a7 7 0 0 1 0 1.8Z"/>'
};
const icon = name => '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'+icons[name]+'</svg>';
const root = document.getElementById("app");
let current = "dashboard";
let analysis = null;
let appInfo = null;
let installedGames = null;
let gameGpuStatuses = {};
let gameExecutableOverrides = loadGameExecutableOverrides();
let pingResult = null;
let dnsResult = null;
let traceResult = null;
let networkAdapters = null;
let networkAdaptersBusy = false;
let pingHost = "1.1.1.1";
let powerPlans = null;
let gameMode = null;
let captureStatus = null;
let macroProfiles = loadMacroProfiles();
let macroDraft = [];
let monitorTimer = null;
let monitorBusy = false;
let lastAutoScanPage = "";
let streamStatus = null;
let streamAnalysis = null;
let streamScanBusy = false;
let fpsAnalysis = null;
let fpsScanBusy = false;
let fpsBoostBusy = false;
let voidModels = null;
let selectedVoidModel = "";
let voidPrompt = "";
let voidResponse = "";
let voidBusy = false;
let voidMode = "assistant";
let savedReports = loadReports();
let changeHistory = loadChangeHistory();
const invoke = async (name, args={}) => {
  const fn = window.__TAURI__?.core?.invoke;
  if (!fn) throw new Error("Native desktop commands are available when Lio Hub is running as its Windows app.");
  return fn(name,args);
};
const esc = value => String(value ?? "Unknown").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
function layout(){
  stopLiveMonitor();
  root.innerHTML = `<div class="shell">
    <aside class="sidebar">
      <div class="brand"><div class="brand-mark">L</div><div><b>LIO HUB</b><small>PERFORMANCE CENTER</small></div></div>
      <div class="nav-label">WORKSPACE</div>
      <nav>${nav.map(([id,label,ic])=>`<button class="nav-item ${current===id?'active':''}" data-page="${id}">${icon(ic)}<span>${label}</span>${id==="void"?'<i class="new-dot"></i>':''}</button>`).join("")}</nav>
      <div class="sidebar-bottom"><span class="status-dot"></span><span>LOCAL MODE</span><small>No account required</small></div>
    </aside>
    <main class="main">
      <header class="topbar"><div><span class="crumb">LIO HUB</span><span class="slash">/</span><b>${nav.find(x=>x[0]===current)?.[1]}</b></div><div class="top-status"><span class="status-dot"></span> Offline-first</div></header>
      <section id="page" class="page" tabindex="-1"></section>
    </main>
  </div>`;
  root.querySelectorAll("[data-page]").forEach(b=>b.addEventListener("click",()=>{current=b.dataset.page;layout();renderPage();}));
}
function stat(label,value,sub){return `<article class="stat"><span>${label}</span><strong>${value}</strong><small>${sub}</small></article>`;}
function dashboard(){
 const a=analysis;
 const cards = [
  ["games","Game Library","Find supported games installed on this PC.","READY"],
  ["inputs","Controller & KBM","Check PlayStation, Xbox, keyboard and mouse input devices.","READY"],
  ["fortnite","Fortnite Tweaks","Manage supported Fortnite and Windows gaming settings.","READY"],
  ["optimizer","Game Optimizer","Apply reversible Windows gaming settings.","READY"],
  ["downloads","Downloads Center","Open official GPU, OEM and streaming software downloads.","READY"],
  ["fps","FPS Optimizer","Compare and switch Windows power plans safely.","READY"],
  ["network","Network & Ping","Measure latency, jitter and packet loss.","READY"],
  ["macros","Macro Studio","Build desktop productivity workflows.","READY"],
  ["streaming","Streaming Center","Check OBS and your Windows audio devices.","READY"],
  ["monitor","Live Monitor","Monitor CPU, RAM, drives and busy processes live.","READY"],
  ["reports","Reports","Save and review local diagnostic snapshots.","READY"],
  ["void","Void AI","Optional local assistant and coding workspace.","LOCAL"],
  ["settings","Settings","Manage local data and restore information.","READY"]
 ];
 return `<div class="welcome"><div><div class="eyebrow">YOUR PC. YOUR SETTINGS. YOUR CONTROL.</div><h1>Welcome to <span>Lio Hub</span></h1><p>Transparent PC optimization with local diagnostics, reversible changes and no account.</p></div><div class="welcome-orb">LIO<span>+</span></div></div>
 <div class="section-head"><div><h2>System overview</h2><p>Read-only information from this PC</p></div><button class="btn secondary" id="refresh">↻ Refresh scan</button></div>
 ${a?`<div class="stats">${stat("PROCESSOR",esc(a.cpu_brand),a.cores_logical+" logical cores")}${stat("GRAPHICS",esc((a.gpu_names||[]).join(", ")||"Not detected"),"Installed adapter(s)")}${stat("MEMORY",a.memory_used_gb.toFixed(1)+" / "+a.memory_total_gb.toFixed(1)+" GB","Currently in use")}${stat("CPU LOAD",a.cpu_usage.toFixed(1)+"%","Current reading")}${stat("UPTIME",a.uptime_hours+" hrs","Since last boot")}${stat("OPERATING SYSTEM",esc([a.os_name,a.os_version].filter(Boolean).join(" ")||"Unknown"),"Windows version detected")}${stat("PHYSICAL CORES",a.cores_physical??"Unknown",a.cores_logical+" logical cores detected")}${stat("PC MODEL",esc([a.system_manufacturer,a.system_model].filter(Boolean).join(" ")||"Unknown"),"Detected from Windows") }</div>`:'<div class="notice">System scan has not run yet. Select Refresh scan to read your PC information.</div>'}
 <div class="section-head"><div><h2>Hub modules</h2><p>Core tools and development status</p></div></div>
 <div class="module-grid">${cards.map(([id,title,desc,status])=>`<button class="module" data-page="${id}"><div class="module-top"><span class="module-icon">${icon(nav.find(x=>x[0]===id)[2])}</span><span class="pill ${status==='READY'?'ready':''}">${status}</span></div><h3>${title}</h3><p>${desc}</p><span class="module-open">Open module →</span></button>`).join("")}</div>
 <p class="footnote">Lio Hub will only report performance changes that are measured. No guaranteed FPS multipliers or ping reductions.</p>`;
}
const descriptions = {
 games:["Game Library","Detect games installed on this PC.","The library identifies supported installations. It does not create optimization presets or change game files."],
 optimizer:["Game Optimizer","Apply direct, reversible Windows gaming optimizations.","Windows Game Mode and background capture controls now scan current values, save restore points, apply changes and verify the result."],
 fps:["FPS Optimizer","Review Windows power settings that can affect performance.","The app can inspect available Windows power plans and switch plans with a saved restore point. No FPS increase is guaranteed."],
 network:["Network & Ping","Measure latency, jitter, packet loss and DNS lookup time.","The tool runs five ICMP pings, measures Windows DNS resolution and traces up to 12 network hops."],
 macros:["Macro Studio","Create desktop productivity automations with clear controls.","Build workflows that copy text, launch approved apps, open HTTPS links and wait between steps. Hotkeys are not available yet."],
 streaming:["Streaming Center","Check whether OBS Studio is running.","Checks whether OBS is running and lists available Windows audio endpoint names. It does not test microphone audio or inspect OBS settings."],
 monitor:["Live Monitor","See real hardware readings while you play or stream.","Refreshes CPU, memory, storage availability, GPU adapter names and top processes. GPU utilization, temperatures and in-game FPS are not available yet."],
 reports:["Reports","Keep a local history of diagnostic snapshots.","Save up to 30 local system snapshots and review up to 100 successful Windows setting changes. Both histories stay on this PC."],
 void:["Void AI","Use an optional local model for PC help or coding assistance.","Connects only to an Ollama service on this PC and lists models already installed locally. No hosted AI service or automatic file upload is used."],
 settings:["Settings","Control local data, permissions, backups and restore points.","Manage saved macros, reports and change history. Windows restore backups are preserved separately."]
};

const inputMapDefaults = {
 controller:[["Move","Left stick"],["Look","Right stick"],["Jump","A / Cross"],["Build","B / Circle"],["Edit","X / Square"],["Confirm","R2 / RT"],["Switch mode","Y / Triangle"],["Interact","X / Square"]],
 keyboard:[["Move forward","W"],["Move left","A"],["Move backward","S"],["Move right","D"],["Jump","Space"],["Build wall","Q"],["Build floor","C"],["Build ramp","Mouse 4"],["Build roof","Mouse 5"],["Edit","F"],["Confirm","Left mouse"]],
};
function loadInputMap(kind){
 const defaults=inputMapDefaults[kind];
 if(!Array.isArray(defaults))return [];
 try{
  const saved=JSON.parse(localStorage.getItem("lio-hub-input-map-v1")||"{}");
  const rows=saved&&typeof saved==="object"&&!Array.isArray(saved)?saved[kind]:null;
  if(!Array.isArray(rows)||rows.length!==defaults.length)return defaults.map(row=>[...row]);
  return defaults.map((fallback,index)=>{
   const row=rows[index];
   const value=Array.isArray(row)&&typeof row[1]==="string"?row[1].slice(0,40):fallback[1];
   return [fallback[0],value];
  });
 }catch{return defaults.map(row=>[...row]);}
}
function inputMapEditor(kind,title,description){
 const rows=loadInputMap(kind);
 return '<div class="panel"><div class="section-head"><div><h2>'+title+'</h2><p>'+description+'</p></div></div><div class="input-map-list">'+rows.map((r,i)=>'<label class="input-map-row"><span>'+esc(r[0])+'</span><input type="text" maxlength="40" data-map-kind="'+kind+'" data-map-index="'+i+'" value="'+esc(r[1])+'" aria-label="'+esc(r[0])+' binding"></label>').join('')+'</div><div class="action-row"><button class="btn primary" data-save-input-map="'+kind+'">Save layout notes</button><button class="btn secondary" data-reset-input-map="'+kind+'">Reset defaults</button></div><p class="footnote">Saved locally as a reference only. These notes do not change device inputs or Fortnite settings.</p></div>';
}
function saveInputMap(kind,reset=false){
 if(!Object.prototype.hasOwnProperty.call(inputMapDefaults,kind))return;
 let data;
 try{data=JSON.parse(localStorage.getItem("lio-hub-input-map-v1")||"{}");}catch{data={};}
 if(!data||typeof data!=="object"||Array.isArray(data))data={};
 if(reset)data[kind]=inputMapDefaults[kind];
 else{
  const rows=[...document.querySelectorAll('[data-map-kind="'+kind+'"]')];
  data[kind]=inputMapDefaults[kind].map((r,i)=>[r[0],String(rows.find(x=>Number(x.dataset.mapIndex)===i)?.value||"").slice(0,40)]);
 }
 try{localStorage.setItem("lio-hub-input-map-v1",JSON.stringify(data));renderPage();}
 catch{showError("Could not save the layout notes in this browser storage.");}
}
function inputSetupPage(){
 const pads = typeof navigator.getGamepads === "function" ? Array.from(navigator.getGamepads()).filter(Boolean) : [];
 const padMarkup = pads.length ? pads.map((pad,i)=>`<div class="device-row"><div><b>${esc(pad.id||"Controller")}</b><small>Controller ${i+1} · ${pad.mapping==="standard"?"Standard mapping":"Custom or browser mapping"} · ${pad.buttons.length} buttons · ${pad.axes.length} axes</small></div><span class="pill ready">CONNECTED</span></div>`).join("") : '<div class="notice">No controller detected by the app right now. Connect your controller, then scan again. Some wireless controllers may appear only after pairing.</div>';
 return '<div class="page-heading"><div class="eyebrow">INPUT DEVICE SETUP</div><h1>Controller & Keyboard / Mouse</h1><p>One place to check your connected input devices and review Fortnite setup. Detection is read-only and does not inject inputs into games.</p></div>'+
 '<div class="panel"><div class="section-head"><div><h2>Connected controllers</h2><p>Windows and the app browser expose supported gamepads through a read-only device API.</p></div><div class="action-row"><button class="btn secondary" id="scan-input-controllers">Scan controllers</button><button class="btn secondary" id="test-controller-inputs">Test buttons & sticks</button></div></div><div id="controller-results">${padMarkup}</div><div id="controller-input-results" class="notice">Connect a controller, press a button once, then run the input test to check button and stick signals.</div><p class="footnote">Xbox and PlayStation controllers are supported when Windows exposes them as gamepads. Exact features vary by connection method and driver. This test only reads device state; it does not send inputs.</p></div>'+
 '<div class="panel"><h2>Keyboard and mouse check</h2><p>Click the test area, then press a key or move/click your mouse. Lio Hub only displays the latest input type and does not record typed text.</p><div class="input-test-grid"><div class="input-test" id="keyboard-test" tabindex="0" role="group" aria-label="Keyboard test area"><b>Keyboard test</b><span id="keyboard-test-status" aria-live="polite">Click here and press any key</span></div><div class="input-test" id="mouse-test" tabindex="0" role="group" aria-label="Mouse test area"><b>Mouse test</b><span id="mouse-test-status" aria-live="polite">Move or click inside this area</span></div></div><p class="footnote">This is a basic device interaction check, not a latency benchmark. It does not measure polling rate, click latency or Fortnite input delay.</p></div>'+
 '<div class="panel"><h2>Fortnite controller setup</h2><ul><li><b>PlayStation:</b> connect by USB or pair Bluetooth in Windows. Confirm the controller appears in Windows game controller settings before launching Fortnite.</li><li><b>Xbox:</b> connect by USB or pair Bluetooth. Check Xbox Accessories for supported controller firmware and configuration options.</li><li><b>Button layout:</b> choose your preferred in-game layout in Fortnite. Keep build, edit, jump and confirm actions comfortable and consistent.</li><li><b>Stick settings:</b> adjust dead zones and input curve in Fortnite gradually. Test one change at a time and keep a note of the previous values.</li></ul><p class="footnote">Lio Hub provides setup guidance. It does not remap or synthesize competitive gameplay inputs, chain build/edit actions, or interact with Fortnite or anti-cheat processes.</p></div>'+
 '<div class="panel"><h2>Keyboard and mouse setup</h2><ul><li><b>Windows pointer:</b> review Enhance pointer precision in Additional mouse settings and choose the setting that feels consistent for you.</li><li><b>Polling rate:</b> use the mouse maker’s official software if your device supports adjustable polling. Higher settings are not guaranteed to improve performance and can increase system load.</li><li><b>Fortnite keybinds:</b> configure movement, build, edit, confirm and weapon slots in Fortnite Settings. Avoid duplicate or conflicting binds.</li><li><b>Display:</b> verify the monitor is using its supported refresh rate in Windows Advanced display.</li></ul><p class="footnote">No mouse macro chains, rapid-fire, aim scripts or automated building/editing. Standard keybinds and accessibility features remain under your control.</p></div>'+
 inputMapEditor('controller','Controller layout planner','Write down your preferred in-game controller bindings for PlayStation or Xbox.')+inputMapEditor('keyboard','Keyboard & mouse layout planner','Record your own Fortnite keyboard and mouse binds.')+
 '<div class="panel"><h2>Input responsiveness diagnostics</h2><p>Use Live Monitor to check whether CPU or memory load is unusually high, Network & Ping to measure connection quality, and Fortnite Tweaks to review supported Windows settings.</p><div class="action-row"><button class="btn secondary" data-page="fortnite">Open Fortnite Tweaks</button><button class="btn secondary" data-page="monitor">Open Live Monitor</button><button class="btn secondary" data-page="network">Open Network & Ping</button></div><p class="footnote">Lio Hub does not claim to measure end-to-end controller, mouse, keyboard or display latency without dedicated measurement hardware.</p></div>';
}
function scanInputControllers(){
 const area=document.getElementById("controller-results"); if(!area)return;
 if(typeof navigator.getGamepads!=="function"){area.innerHTML='<div class="notice">Controller detection is not available in this app environment. Use Windows game controller settings to confirm the device.</div>';return;}
 const pads=Array.from(navigator.getGamepads()).filter(Boolean);
 area.innerHTML=pads.length?pads.map((pad,i)=>`<div class="device-row"><div><b>${esc(pad.id||"Controller")}</b><small>Controller ${i+1} · ${pad.mapping==="standard"?"Standard mapping":"Custom or browser mapping"} · ${pad.buttons.length} buttons · ${pad.axes.length} axes</small></div><span class="pill ready">CONNECTED</span></div>`).join(""):'<div class="notice">No controller detected. Connect or pair it, then scan again.</div>';
}
function testControllerInputs(){
 const area=document.getElementById("controller-input-results"); if(!area)return;
 if(typeof navigator.getGamepads!=="function"){area.textContent="Controller input testing is unavailable in this app environment.";return;}
 const pads=Array.from(navigator.getGamepads()).filter(Boolean);
 if(!pads.length){area.textContent="No controller detected. Connect it, press a button, then scan controllers again.";return;}
 const lines=pads.map((pad,index)=>{
  const pressed=pad.buttons.map((button,i)=>button.pressed?i:null).filter(i=>i!==null);
  const axes=pad.axes.map((value,i)=>({i,value})).filter(x=>Number.isFinite(x.value)&&Math.abs(x.value)>0.08).map(x=>`Axis ${x.i}: ${x.value.toFixed(2)}`);
  return `Controller ${index+1}: ${pressed.length?`buttons ${pressed.join(", ")}`:"no buttons pressed"}; ${axes.length?axes.join(" · "):"sticks centered"}`;
 });
 area.textContent=lines.join(" | ");
}
function fortniteTweaksPage(){
 const gameModeState=gameMode===null?"Not scanned":gameMode.enabled?"Enabled":"Disabled";
 const captureState=captureStatus===null?"Not scanned":captureStatus.background_capture_enabled?"Enabled":"Disabled";
 return '<div class="page-heading"><div class="eyebrow">GAME-SPECIFIC CONTROLS</div><h1>Fortnite Tweaks</h1><p>Manage supported Windows settings and find the in-game options that matter. Every Windows change must be backed up and verified.</p></div>'+
 '<div class="notice">No tweak guarantees higher FPS, lower input delay or lower ping. Results depend on your PC, drivers, game build, network and server.</div>'+
 '<div class="panel"><div class="section-head"><div><h2>Windows gaming switches</h2><p>Current status is shown after scanning. Changes are reversible where noted.</p></div><button class="btn secondary" id="fortnite-scan-windows">Scan settings</button></div>'+
 '<div class="stats">'+stat("WINDOWS GAME MODE",gameModeState,gameMode?.backed_up?"Original values backed up": "Scan to check backup")+
 stat("GAME DVR CAPTURE",captureState,captureStatus?.backed_up?"Original values backed up":"Scan to check backup")+'</div>'+
 '<div class="action-row"><button class="btn" id="fortnite-enable-game-mode">Enable Game Mode</button><button class="btn secondary" id="fortnite-restore-game-mode">Restore Game Mode</button></div>'+
 '<div class="action-row"><button class="btn" id="fortnite-disable-capture">Disable background capture</button><button class="btn secondary" id="fortnite-restore-capture">Restore background capture</button></div>'+
 '<p class="footnote">Disabling Game DVR background capture can stop Xbox Game Bar background clips. It does not disable OBS. Original values are saved before changes.</p>'+
 '<button class="btn" id="fortnite-apply-recommended">Apply both recommended Windows switches</button></div>'+
 '<div class="panel"><h2>Per-game GPU preference</h2><p>Set Fortnite to Windows High performance graphics preference for its verified game executable. This is a Windows preference, not an overclock and not a guaranteed FPS boost.</p><button class="btn secondary" data-page="games">Open Game Library</button><p class="footnote">Choose Fortnite in Game Library, select its executable from inside the install folder, then use the High performance GPU control. Restore is available there too.</p></div>'+
 '<div class="panel"><h2>FPS and latency settings to review</h2><ul><li><b>Fortnite graphics:</b> use Performance Mode if supported by your setup, lower demanding effects and shadows, and compare settings in the same game mode.</li><li><b>Replays:</b> turn off replay recording if you do not use it.</li><li><b>NVIDIA Reflex:</b> enable Low Latency or On + Boost only if the option is available and your GPU supports it.</li><li><b>Controller:</b> adjust Look Input Curve, dead zones, and any available Tweak Zone / Tweak Offset settings inside Fortnite. Change one value at a time and keep notes.</li><li><b>Windows power:</b> review available power plans in FPS Optimizer. Higher-performance plans can use more power and create more heat.</li></ul><p class="footnote">These in-game options are guidance only. Lio Hub does not overwrite Fortnite aim settings or promise a better aim response.</p><button class="btn secondary" data-page="fps">Open FPS Optimizer</button></div>'+
 '<div class="panel"><h2>GPU driver profile guidance</h2><ul><li><b>NVIDIA:</b> use Fortnite program settings in NVIDIA Control Panel. Keep driver Low Latency Mode at its default when using Fortnite NVIDIA Reflex; avoid stacking competing latency controls. Test Vertical Sync and texture filtering quality against your display and GPU.</li><li><b>AMD:</b> Radeon Anti-Lag may be available for supported GPUs and games. Test it in the AMD Software profile rather than applying global changes.</li><li><b>Driver updates:</b> use the official vendor or PC maker download page. Consider a clean install only when troubleshooting a driver problem, and confirm the exact GPU and Windows version first.</li></ul><button class="btn secondary" data-page="downloads">Open official driver downloads</button><p class="footnote">Lio Hub does not change vendor control-panel profiles automatically. Driver options differ by hardware and version. Avoid copying global tweak packs.</p></div>'+
 '<div class="panel"><h2>Display and mouse responsiveness</h2><ul><li><b>Refresh rate:</b> open Windows Settings → System → Display → Advanced display and confirm the monitor is set to its supported refresh rate.</li><li><b>Mouse:</b> if you use a mouse, Windows Additional mouse settings → Pointer Options → Enhance pointer precision is the acceleration toggle. Change it only if it suits your input setup.</li><li><b>Frame cap:</b> compare stable in-game frame caps. With G-SYNC / FreeSync, follow the display and game guidance rather than assuming one cap fits every monitor.</li></ul><p class="footnote">These are manual checks. Lio Hub does not guess your monitor capabilities or change aim sensitivity.</p></div>'+
 '<div class="panel"><h2>Memory and firmware checks</h2><ul><li><b>XMP / EXPO:</b> memory profiles can improve supported RAM performance, but they are configured in BIOS / UEFI and may affect system stability. Check your motherboard and memory support first.</li><li><b>Resizable BAR:</b> support depends on the CPU, motherboard, firmware and GPU. Check the PC or component maker documentation before changing firmware options.</li><li><b>BIOS safety:</b> Lio Hub will not change BIOS settings or flash firmware. Do not change firmware settings without knowing how to restore defaults.</li></ul><p class="footnote">Firmware options are hardware-specific. An unstable memory profile can cause crashes or boot problems, so this app leaves those changes in your control.</p></div>'+
 '<div class="panel"><h2>Background activity and downloads</h2><ul><li>Review Task Manager → Startup apps and disable only apps you recognize and do not need at startup.</li><li>Pause large downloads or cloud sync while gaming if they are using your connection. Windows Delivery Optimization sharing can be reviewed in Windows Update settings.</li><li>Close browsers, launchers and overlays you do not need. Keep required game services running; closing the Epic Games Launcher is optional and may not be suitable for every setup.</li><li>Discord and browser hardware acceleration are app-specific. Test changes individually instead of turning everything off.</li></ul><button class="btn secondary" data-page="monitor">Open Live Monitor</button><p class="footnote">No bulk cleanup, forced process termination or security-service disabling. Measure before and after changes.</p></div>'+
 '<div class="panel"><h2>HAGS and network settings</h2><p>Hardware-accelerated GPU scheduling is controlled in Windows Graphics settings and may help, do nothing, or hurt depending on the GPU and driver. Check compatibility and compare before keeping it enabled.</p><p class="footnote">Lio Hub does not apply generic registry network-throttling, QoS, TCP, or DNS tweak packs. These can make connectivity worse or break networking. Use Network & Ping to measure first, then troubleshoot the actual issue.</p><button class="btn secondary" data-page="network">Open Network & Ping</button></div>';
}
function gameOptimizerPage(){
 const status=gameMode===null?'<div class="notice">Scan Windows Game Mode to read the current settings.</div>':'<div class="stats">'+stat("WINDOWS GAME MODE",gameMode.enabled?"ENABLED":"NOT ENABLED","Both registry values verified")+stat("LOCAL BACKUP",gameMode.backed_up?"SAVED":"NOT SAVED","Original registry values")+'</div>';
 const capture=captureStatus===null?'<div class="notice">Background capture has not been scanned yet.</div>':'<div class="stats">'+stat("BACKGROUND CAPTURE",captureStatus.background_capture_enabled?"ENABLED":"DISABLED","Windows Game DVR capture")+stat("LOCAL BACKUP",captureStatus.backed_up?"SAVED":"NOT SAVED","Original capture values")+'</div>';
 return '<div class="page-heading"><div class="eyebrow">REAL WINDOWS SETTINGS</div><h1>Game Optimizer</h1><p>Change Windows gaming settings directly. No preset profiles and no fake performance claims.</p></div><div class="notice">Game Mode is backed up before it is enabled. Changes are verified and can be restored. No guaranteed FPS gains.</div><div class="panel"><h2>One-click recommended setup</h2><p>Enable Windows Game Mode and turn off Windows Game DVR background capture. Both original settings are backed up first and can be restored below.</p><button class="btn" id="apply-recommended-game-settings">Apply recommended settings</button><p class="footnote">This does not change game files, disable security features, or promise an FPS increase. Xbox Game Bar background clips may stop working.</p></div><div class="section-head"><div><h2>Windows Game Mode</h2><p>Helps Windows prioritize gaming activity on supported systems</p></div><button class="btn secondary" id="scan-game-mode">Scan settings</button></div>'+status+'<div class="action-row"><button class="btn" id="enable-game-mode">Enable Game Mode</button><button class="btn secondary" id="restore-game-mode">Restore original settings</button></div><p class="footnote">Changes are limited to your Windows user account. No administrator permission is requested.</p><div class="section-head"><div><h2>Windows background capture</h2><p>Disable Game DVR background recording to reduce capture activity</p></div><button class="btn secondary" id="scan-capture">Scan settings</button></div><div class="notice">This disables Windows Game DVR background capture only. Xbox Game Bar background clips may stop working. OBS recording and streaming are not changed. Performance gains are not guaranteed.</div>'+capture+'<div class="action-row"><button class="btn" id="disable-capture">Disable background capture</button><button class="btn secondary" id="restore-capture">Restore original capture settings</button></div>';
}
async function applyRecommendedGameSettings(){
 if(!window.confirm("Apply the recommended Windows gaming settings? Lio Hub will enable Game Mode and disable Game DVR background capture, saving each original setting before changing it. Xbox Game Bar background clips may stop working. No FPS increase is guaranteed."))return;
 const button=document.getElementById("apply-recommended-game-settings");
 if(button){button.disabled=true;button.textContent="Applying…";}
 let completed=[];
 let errorMessage="";
 try{
  gameMode=await invoke("game_mode_enable");
  completed.push("Windows Game Mode enabled");
  captureStatus=await invoke("capture_disable");
  completed.push("Windows background capture disabled");
  completed.forEach(recordChange);
 }catch(e){
  if(completed.length)completed.forEach(recordChange);
  errorMessage=(completed.length?completed.join("; ")+". One remaining change failed: ":"No settings were confirmed changed: ")+(e.message||String(e));
 }finally{
  if(current==="optimizer")renderPage();
  if(errorMessage)showError(errorMessage);
  else showSuccess("Recommended settings applied and verified. Restart your game before comparing performance.");
 }
}

async function scanCapture(){
 try{captureStatus=await invoke("capture_status");}
 catch(e){showError(e.message||String(e));}
 finally{if(current==="optimizer"||current==="fortnite")renderPage();}
}
async function disableCapture(){
 if(!window.confirm("Disable Windows Game DVR background capture? Xbox Game Bar background clips may stop working. Lio Hub will back up the exact original registry values first."))return;
 try{captureStatus=await invoke("capture_disable");recordChange("Disabled Windows background capture");renderPage();}
 catch(e){showError(e.message||String(e));}
}
async function restoreCapture(){
 if(!window.confirm("Restore the exact Windows background capture settings saved before the change?"))return;
 try{captureStatus=await invoke("capture_restore");recordChange("Restored Windows background capture settings");renderPage();}
 catch(e){showError(e.message||String(e));}
}

async function scanGameMode(){
 try{gameMode=await invoke("game_mode_status");}
 catch(e){showError(e.message||String(e));}
 finally{if(current==="optimizer")renderPage();}
}
async function enableGameMode(){
 if(!window.confirm("Enable Windows Game Mode? Lio Hub will back up the current registry values first so you can restore them."))return;
 try{gameMode=await invoke("game_mode_enable");recordChange("Enabled Windows Game Mode");renderPage();}
 catch(e){showError(e.message||String(e));}
}
async function restoreGameMode(){
 if(!window.confirm("Restore the exact Windows Game Mode registry values saved before the change?"))return;
 try{gameMode=await invoke("game_mode_restore");recordChange("Restored Windows Game Mode settings");renderPage();}
 catch(e){showError(e.message||String(e));}
}

function fpsRecommendations(){
 const a=fpsAnalysis;
 if(!a)return '<div class="notice">Scan this PC to get recommendations based on its actual CPU, RAM and drive readings.</div>';
 const memoryPercent=a.memory_total_gb>0?Math.min(100,Math.max(0,a.memory_used_gb/a.memory_total_gb*100)):0;
 const highCpu=a.cpu_usage>=85;
 const highRam=memoryPercent>=85;
 const lowSpace=(a.disks||[]).filter(d=>d.free_gb<15);
 const rows=[];
 if(highCpu)rows.push("CPU usage was "+a.cpu_usage.toFixed(1)+"% during the scan. Check the top processes below and close only apps you recognize and do not need. This short system sample does not prove the game is CPU-limited.");
 else rows.push("CPU usage was "+a.cpu_usage.toFixed(1)+"% during the scan. Compare again while the game is actually running to see whether load changes.");
 if(highRam)rows.push("RAM use was "+memoryPercent.toFixed(1)+"%. Close unused browser tabs and apps after saving your work. Do not end Windows system processes.");
 else rows.push("RAM use was "+memoryPercent.toFixed(1)+"%. No high-memory warning from this sample.");
 if(lowSpace.length)rows.push("Low free space: "+lowSpace.map(d=>d.mount+" has "+d.free_gb.toFixed(1)+" GB free").join(", ")+". Review Windows Storage settings; Lio Hub will not delete files.");
 else rows.push("No detected drive is below 15 GB free.");
 const procs=(a.top_processes||[]).slice(0,5).map(p=>"<tr><td>"+esc(p.name)+"</td><td>"+p.cpu.toFixed(1)+"%</td><td>"+p.memory_mb+" MB</td></tr>").join("");
 return '<div class="notice"><b>PC scan recommendations</b><ul>'+rows.map(x=>"<li>"+esc(x)+"</li>").join("")+'</ul><small>These are general system readings, not a game benchmark. GPU load, temperature and in-game FPS are not measured here.</small></div><div class="stats">'+stat("CPU",a.cpu_usage.toFixed(1)+"%","At scan time")+stat("RAM",memoryPercent.toFixed(1)+"%","In use")+stat("GPU",esc((a.gpu_names||[]).join(", ")||"Not detected"),"Model name only")+'</div><div class="section-head"><div><h2>Top background processes</h2><p>Processes ranked by CPU in the scan</p></div></div><div class="table-wrap"><table><thead><tr><th>Process</th><th>CPU</th><th>Memory</th></tr></thead><tbody>'+(procs||'<tr><td colspan="3">No process data</td></tr>')+'</tbody></table></div>';
}
function powerPage(){
 const list=powerPlans===null?'<div class="notice">Power plans have not been scanned yet.</div>':powerPlans.length===0?'<div class="notice">Windows did not return any power plans.</div>':`<div class="plan-list">${powerPlans.map(p=>`<article class="plan-row"><div><b>${esc(p.name)}</b><small>${esc(p.guid)}</small></div><div class="plan-actions">${p.active?'<span class="pill ready">ACTIVE</span>':`<button class="btn secondary use-plan" data-guid="${esc(p.guid)}">Use this plan</button>`}</div></article>`).join("")}</div>`;
 return `<div class="page-heading"><div class="eyebrow">REVERSIBLE WINDOWS SETTINGS</div><h1>FPS Optimizer</h1><p>Apply a safe gaming setup, then scan real PC bottlenecks. Changes are backed up and verified.</p></div><div class="panel"><div class="section-head"><div><h2>One-click gaming boost</h2><p>Prepare Windows for gaming with supported settings</p></div><button class="btn primary" id="apply-fps-boost" ${fpsBoostBusy?"disabled":""}>${fpsBoostBusy?"Applying boost…":"Apply FPS Boost"}</button></div><p>Enables Windows Game Mode, disables Windows Game DVR background capture, and selects an existing High performance power plan when Windows provides one. Original settings are saved first.</p><p class="footnote">Background Xbox Game Bar clips may stop. A power plan can use more energy and create more heat. This cannot upgrade your GPU or guarantee higher FPS. Restart Fortnite before comparing.</p></div><div class="panel"><div class="section-head"><div><h2>PC performance scan</h2><p>CPU, RAM, drives and top processes</p></div><button class="btn" id="scan-fps-pc" ${fpsScanBusy?"disabled":""}>${fpsScanBusy?"Scanning…":"Scan this PC"}</button></div>${fpsRecommendations()}</div><div class="notice">Balanced for everyday use is a good default. A High performance plan may help some plugged-in PCs stay more responsive, but can use more power and create more heat. Keep temperatures and stability in mind.</div><div class="section-head"><div><h2>Windows power plans</h2><p>Detected directly from Windows</p></div><button class="btn secondary" id="scan-power">↻ Scan plans</button></div>${list}<div class="section-head"><div><h2>Restore</h2><p>Return to the plan that was active before your first Lio Hub change</p></div><button class="btn secondary" id="restore-power">Restore original plan</button></div>`;
}
async function applyFpsBoost(){
 if(fpsBoostBusy)return;
 fpsBoostBusy=true;
 if(current==="fps")renderPage();
 let completed=[];
 let errorMessage="";
 try{
  const plans=await invoke("power_plans");
  const preferred=plans.find(p=>/^(ultimate performance|high performance)$/i.test(String(p.name||"").trim()));
  const planNote=preferred?(preferred.active?"The High performance power plan is already active.":`Lio Hub will switch to ${preferred.name}.`):"No built-in High performance plan was found, so the current plan will be kept.";
  if(!window.confirm("Apply Lio Hub's safe FPS Boost?\n\n• Enable Windows Game Mode\n• Disable Game DVR background capture (Xbox Game Bar background clips may stop)\n• "+planNote+"\n\nOriginal settings will be backed up. This cannot guarantee an FPS increase."))return;
  gameMode=await invoke("game_mode_enable");
  completed.push("Windows Game Mode enabled and verified");
  recordChange("Enabled Windows Game Mode");
  captureStatus=await invoke("capture_disable");
  completed.push("Windows background capture disabled and verified");
  recordChange("Disabled Windows background capture");
  if(preferred&&!preferred.active){
   powerPlans=await invoke("power_plan_apply",{guid:preferred.guid});
   completed.push(preferred.name+" power plan selected and verified");
   recordChange("Changed Windows power plan to "+preferred.name);
  }else if(preferred){powerPlans=plans;}
  else{powerPlans=plans;}
 }catch(e){
  errorMessage=(completed.length?completed.join("; ")+". ":"No changes were confirmed. ")+(e.message||String(e));
 }finally{
  fpsBoostBusy=false;
  if(current==="fps")renderPage();
  if(errorMessage)showError(errorMessage);
  else if(completed.length)showSuccess(completed.join(". ")+". Restart Fortnite and compare using the same in-game scene.");
 }
}
async function scanFpsPc(){
 fpsScanBusy=true;if(current==="fps")renderPage();
 let errorMessage="";try{fpsAnalysis=await invoke("pc_analysis");}catch(e){errorMessage=e.message||String(e);}
 fpsScanBusy=false;if(current==="fps")renderPage();if(errorMessage)showError(errorMessage);
}
async function scanPowerPlans(){
 const b=document.getElementById("scan-power");if(b){b.disabled=true;b.textContent="Scanning…";}
 try{powerPlans=await invoke("power_plans");}
 catch(e){showError(e.message||String(e));}
 finally{if(current==="fps")renderPage();}
}
async function usePowerPlan(guid){
 const chosen=powerPlans?.find(p=>p.guid===guid);if(!chosen)return;
 if(!window.confirm(`Switch Windows to "${chosen.name}"? Lio Hub will save the currently active plan so it can be restored.`))return;
 try{powerPlans=await invoke("power_plan_apply",{guid});recordChange("Changed Windows power plan to "+chosen.name);renderPage();}
 catch(e){showError(e.message||String(e));}
}
async function restorePowerPlan(){
 if(!window.confirm("Restore the Windows power plan that was active before your first Lio Hub power-plan change?"))return;
 try{powerPlans=await invoke("power_plan_restore");recordChange("Restored original Windows power plan");renderPage();}
 catch(e){showError(e.message||String(e));}
}
function isValidMacroHttpsUrl(value){
 if(typeof value!=="string"||value.length>2048||value!==value.trim()||/[^\x00-\x7f]/.test(value)||/[\u0000-\u0020\u007f]/.test(value)||value.includes("\\")||!value.startsWith("https://"))return false;
 const authority=value.slice(8).split(/[/?#]/,1)[0];
 if(!authority||!/^[\x00-\x7f]+$/.test(authority)||authority.includes("@")||authority.includes("\\"))return false;
 try{
  const parsed=new URL(value);
  if(parsed.protocol!=="https:"||parsed.username||parsed.password||!parsed.hostname)return false;
  if(parsed.hostname.startsWith("[")&&parsed.hostname.endsWith("]")){
   const close=authority.indexOf("]");
   if(authority.slice(0,close+1).toLowerCase()!==parsed.hostname.toLowerCase())return false;
   const suffix=authority.slice(close+1);
   return suffix===""||(suffix.startsWith(":")&&/^:[1-9][0-9]{0,4}$/.test(suffix)&&Number(suffix.slice(1))<=65535);
  }
  const parts=authority.split(":");
  if(parts.length>2)return false;
  if(parts.length===2&&(!/^[1-9][0-9]{0,4}$/.test(parts[1])||Number(parts[1])>65535))return false;
  const host=parsed.hostname;
  if(parts[0].toLowerCase()!==host.toLowerCase()||host.length>253)return false;
  return host.split(".").every(label=>/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(label));
 }catch{return false;}
}
function utf8ByteLength(value){return new TextEncoder().encode(value).length;}
function isValidMacroStepShape(step){
 if(!step||typeof step!=="object")return false;
 if(step.type==="copy_text")return typeof step.text==="string"&&utf8ByteLength(step.text)<=10000;
 if(step.type==="launch_app")return ["notepad","calculator","file_explorer","task_manager","paint","snipping_tool"].includes(step.app);
 if(step.type==="open_url")return isValidMacroHttpsUrl(step.url);
 if(step.type==="wait")return Number.isSafeInteger(step.milliseconds)&&step.milliseconds>=0&&step.milliseconds<=10000;
 return false;
}
function isValidMacroShape(macro){
 if(!macro||typeof macro!=="object"||typeof macro.name!=="string"||!macro.name.trim()||macro.name.length>60||!Array.isArray(macro.steps)||macro.steps.length===0||macro.steps.length>25||!macro.steps.every(isValidMacroStepShape))return false;
 const totalWait=macro.steps.reduce((total,step)=>total+(step.type==="wait"?step.milliseconds:0),0);
 return totalWait<=30000;
}
function loadMacroProfiles(){
 try{const value=JSON.parse(localStorage.getItem("lio-hub-macros-v1")||"[]");return Array.isArray(value)?value.filter(isValidMacroShape).slice(0,200):[];}
 catch{return [];}
}
function saveMacroProfiles(){localStorage.setItem("lio-hub-macros-v1",JSON.stringify(macroProfiles));}
function stepLabel(step){
 if(step.type==="copy_text")return "Copy text snippet";
 if(step.type==="launch_app")return "Launch "+({notepad:"Notepad",calculator:"Calculator",file_explorer:"File Explorer",task_manager:"Task Manager",paint:"Paint",snipping_tool:"Snipping Tool"}[step.app]||step.app);
 if(step.type==="open_url")return "Open "+step.url;
 if(step.type==="wait")return "Wait "+step.milliseconds+" ms";
 return "Unknown step";
}
function macroPage(){
 const saved=macroProfiles.length?macroProfiles.map(m=>`<article class="macro-card"><div class="macro-card-head"><div><b>${esc(m.name)}</b><small>${m.steps.length} step(s)</small></div><div class="macro-actions"><button class="btn run-macro" data-id="${esc(m.id)}">Run</button><button class="btn secondary delete-macro" data-id="${esc(m.id)}">Delete</button></div></div><ol>${m.steps.map(s=>`<li>${esc(stepLabel(s))}</li>`).join("")}</ol></article>`).join(""):'<div class="notice">No saved macros yet. Create a desktop workflow below.</div>';
 const draft=macroDraft.length?`<ol class="draft-steps">${macroDraft.map((s,i)=>`<li><span>${esc(stepLabel(s))}</span><button class="text-button remove-step" data-index="${i}">Remove</button></li>`).join("")}</ol>`:'<p class="muted">Your new macro steps will appear here.</p>';
 return `<div class="page-heading"><div class="eyebrow">DESKTOP PRODUCTIVITY</div><h1>Macro Studio</h1><p>Create simple desktop workflows that copy snippets, launch common apps, open secure links and wait between steps.</p></div><div class="notice">Macros only run when you press Run. They do not automate gameplay, interact with anti-cheat software or simulate competitive game inputs.</div><div class="section-head"><div><h2>Saved macros</h2><p>Stored locally on this PC in this app profile</p></div><div class="macro-actions"><button class="btn secondary" id="import-macros">Import</button><button class="btn secondary" id="export-macros">Export</button></div></div><div class="macro-list">${saved}</div><div class="section-head"><div><h2>Create a macro</h2><p>Build a small workflow from safe actions</p></div></div><div class="panel macro-builder"><label for="macro-name">Macro name</label><input id="macro-name" maxlength="60" placeholder="Example: Stream setup"><label for="macro-action">Action type</label><select id="macro-action"><option value="copy_text">Copy text snippet</option><option value="launch_app">Launch an app</option><option value="open_url">Open HTTPS website</option><option value="wait">Wait</option></select><label for="macro-value" id="macro-value-label">Text to copy</label><textarea id="macro-value" rows="3" maxlength="10000" placeholder="Paste your text snippet here"></textarea><button class="btn secondary" id="add-step">Add step</button><div class="section-head"><div><h2>Workflow steps</h2><p>${macroDraft.length} / 25 steps</p></div></div>${draft}<button class="btn" id="save-macro" ${macroDraft.length?"":"disabled"}>Save macro</button></div>`;
}
function updateMacroInput(){
 const action=document.getElementById("macro-action");const value=document.getElementById("macro-value");const label=document.getElementById("macro-value-label");if(!action||!value||!label)return;
 const type=action.value;
 if(type==="launch_app"){label.textContent="Choose app";value.outerHTML='<select id="macro-value"><option value="notepad">Notepad</option><option value="calculator">Calculator</option><option value="file_explorer">File Explorer</option><option value="task_manager">Task Manager</option><option value="paint">Paint</option><option value="snipping_tool">Snipping Tool</option></select>';}
 else if(type==="wait"){label.textContent="Wait duration in milliseconds";value.outerHTML='<input id="macro-value" type="number" min="0" max="10000" value="500">';}
 else {label.textContent=type==="open_url"?"HTTPS website address":"Text to copy";value.outerHTML=type==="open_url"?'<input id="macro-value" maxlength="2048" placeholder="https://example.com">':'<textarea id="macro-value" rows="3" maxlength="10000" placeholder="Paste your text snippet here"></textarea>';}
}
function addMacroStep(){
 const type=document.getElementById("macro-action")?.value;const value=document.getElementById("macro-value")?.value??"";
 if(macroDraft.length>=25){showError("A macro can contain up to 25 steps.");return;}
 let step;
 if(type==="copy_text"){if(!value.trim()){showError("Enter some text for this step.");return;}if(utf8ByteLength(value)>10000){showError("A text snippet can contain up to 10,000 UTF-8 bytes.");return;}step={type:"copy_text",text:value};}
 else if(type==="launch_app")step={type:"launch_app",app:value};
 else if(type==="open_url"){const url=value.trim();if(!isValidMacroHttpsUrl(url)){showError("Enter a valid HTTPS website address.");return;}step={type:"open_url",url};}
 else if(type==="wait"){const n=Number(value);if(!Number.isInteger(n)||n<0||n>10000){showError("Wait must be between 0 and 10,000 milliseconds.");return;}step={type:"wait",milliseconds:n};}
 else return;
 macroDraft.push(step);renderPage();
}
function saveMacro(){
 if(macroProfiles.length>=200){showError("Lio Hub can store up to 200 macros.");return;}
 const name=document.getElementById("macro-name")?.value.trim();
 if(!name){showError("Give your macro a name first.");return;}
 if(!macroDraft.length){showError("Add at least one step first.");return;}
 if(!isValidMacroShape({name,steps:macroDraft})){showError("This macro exceeds the 30-second total wait limit or contains an invalid step.");return;}
 const previous=macroProfiles;
 macroProfiles=[...previous,{id:crypto.randomUUID(),name,steps:[...macroDraft]}];
 try{saveMacroProfiles();macroDraft=[];renderPage();}
 catch(e){macroProfiles=previous;showError("Couldn't save this macro in local app storage.");}
}
async function exportMacroProfiles(){
 const contents=JSON.stringify({format:"lio-macro-studio",version:1,macros:macroProfiles},null,2);
 try{const name=await invoke("macro_save_file",{contents,fileName:"Lio Hub macros"});if(name)showSuccess("Exported "+name);}
 catch(e){showError(e.message||String(e));}
}
function isSupportedMacroImport(data){
 if(!data||typeof data!=="object"||data.format!=="lio-macro-studio"||!Array.isArray(data.macros)||data.macros.length>200)return false;
 if(data.version!==undefined&&(!Number.isInteger(data.version)||data.version!==1))return false;
 return data.macros.every(isValidMacroShape);
}
async function importMacroProfiles(){
 try{
  const contents=await invoke("macro_open_file");if(!contents)return;
  const data=JSON.parse(contents);
  if(!isSupportedMacroImport(data))throw new Error("That file is not a supported Lio Macro Studio profile or uses an unsupported version.");
  const imported=data.macros;
  if(macroProfiles.length&&!window.confirm("Importing these macros will replace the "+macroProfiles.length+" macros currently saved on this PC. Export them first if you want to keep a separate copy. Continue?"))return;
  const previous=macroProfiles;
  macroProfiles=imported.map(m=>({id:crypto.randomUUID(),name:m.name,steps:m.steps}));
  try{saveMacroProfiles();}catch(error){macroProfiles=previous;throw new Error("Couldn't save imported macros in local app storage.");}
  renderPage();showSuccess("Imported "+macroProfiles.length+" macro(s).");
 }catch(e){showError(e.message||String(e));}
}
function showSuccess(message){
 const page=document.getElementById("page");if(!page)return;
 const old=page.querySelector(".success-banner");if(old)old.remove();
 page.insertAdjacentHTML("afterbegin",`<div class="notice success-banner">${esc(message)}</div>`);
}
async function runMacroProfile(id){
 const profile=macroProfiles.find(m=>m.id===id);if(!profile)return;
 if(!window.confirm(`Run "${profile.name}"? It may copy text, launch an app or open a website.`))return;
 try{await invoke("macro_run",{steps:profile.steps});showSuccess(`Finished running "${profile.name}".`);}
 catch(e){showError(e.message||String(e));}
}
function deleteMacroProfile(id){
 const previous=macroProfiles;
 macroProfiles=previous.filter(m=>m.id!==id);
 try{saveMacroProfiles();renderPage();}
 catch(e){macroProfiles=previous;showError("Couldn't update saved macros in local app storage.");}
}

function pingGuidance(result){
 if(!result)return "";
 const advice=[];
 if(result.packet_loss_percent>0)advice.push("Packet loss was detected. Compare a test to your router with a test to this internet host. If the router test also loses packets, check Wi-Fi signal or the local connection; if only the internet host loses packets, the issue may be farther along the route.");
 if(result.jitter_ms!==null&&result.jitter_ms>15)advice.push("Latency varied noticeably during this short test. Pause large downloads or streams on your network and repeat the test.");
 if(result.average_ms!==null&&result.average_ms>80)advice.push("This destination responded slowly. Test a second destination and your game server if its address is available; distance and routing can explain high latency.");
 if(!advice.length)advice.push("No obvious packet loss or large latency variation appeared in this five-packet sample. A short test cannot guarantee stable in-game ping.");
 return '<div class="notice"><b>What this result suggests</b><ul>'+advice.map(item=>'<li>'+esc(item)+'</li>').join("")+'</ul><small>These are troubleshooting clues, not automatic fixes. Game-server routing and ISP conditions can differ from this test destination.</small></div>';
}
function networkPage(){
 const r=pingResult;
 const metric=(label,value,unit="")=>`<article class="stat"><span>${label}</span><strong>${value}${unit}</strong></article>`;
 const result=r?`<div class="stats network-stats">${metric("AVERAGE",r.average_ms===null?"No replies":r.average_ms.toFixed(1)," ms")}${metric("JITTER",r.jitter_ms===null?"—":r.jitter_ms.toFixed(1)," ms")}${metric("PACKET LOSS",r.packet_loss_percent.toFixed(0),"%")}${metric("REPLIES",r.received+" / "+r.sent)}</div><p class="footnote">Tested ${esc(r.host)}. Results reflect this connection and route at the time of testing.</p>`:'<div class="notice">Run a five-packet ping test to measure latency and packet loss.</div>';
 const dns=dnsResult?`<div class="stats">${metric(dnsResult.is_ip_literal?"DNS LOOKUP":"DNS LOOKUP",dnsResult.is_ip_literal?"NOT NEEDED":dnsResult.lookup_ms.toFixed(1),dnsResult.is_ip_literal?"":" ms")}</div><p class="footnote">${dnsResult.is_ip_literal?"The entered value is already an IP address. No DNS request was needed.":"Resolved "+esc(dnsResult.host)+" to: "+dnsResult.addresses.map(esc).join(", ")}</p>`:'<div class="notice">Run a DNS lookup to measure how quickly Windows resolves a hostname.</div>';
 const trace=traceResult?`<div class="notice"><b>Route trace to ${esc(traceResult.host)}</b><ol class="trace-list">${traceResult.hops.map(h=>`<li>${esc(h)}</li>`).join("")}</ol></div>`:"<div class=\"notice\">Route trace has not run yet. It checks up to 12 network hops and does not change your connection.</div>";
 const adapterView=networkAdapters===null?"<div class='notice'>Scan to identify your physical Wi-Fi and Ethernet adapters and their installed driver details.</div>":networkAdapters.length?"<div class='game-list'>"+networkAdapters.map(a=>"<article class='game-row'><div class='game-badge'>"+icon("wifi")+"</div><div class='game-details'><b>"+esc(a.name)+"</b><span>"+esc(a.manufacturer||"Manufacturer not reported")+"</span><small>Status: "+esc(a.enabled==="True"?"Enabled":a.enabled==="False"?"Disabled":"Unknown")+" · Link speed: "+esc(a.speed||"Not reported")+"</small><small>Driver: "+esc(a.driver_version||"Version not reported")+" · "+esc(a.driver_date||"Date not reported")+"</small></div></article>").join("")+"</div>":"<div class='notice'>Windows did not report any physical network adapters.</div>";
 return `<div class="page-heading"><div class="eyebrow">CONNECTION DIAGNOSTICS</div><h1>Network & Ping</h1><p>Measure real network latency, jitter, packet loss, DNS lookup time and the route Windows sees. These tools do not change your ISP route or guarantee lower game ping.</p></div><div class="panel network-panel"><label for="ping-host">Test hostname or IP address</label><div class="ping-form"><input id="ping-host" value="${esc(pingHost)}" maxlength="253" spellcheck="false" placeholder="1.1.1.1"><button class="btn" id="run-ping">Run ping test</button><button class="btn secondary" id="run-dns">DNS lookup</button><button class="btn secondary" id="run-trace">Trace route</button></div><p class="muted">Default target is Cloudflare DNS. You can also test your router or a game server address if you know it. Route trace can take several seconds.</p></div><div class="section-head"><div><h2>Network adapters</h2><p>Physical Wi-Fi and Ethernet hardware plus installed driver details</p></div><button class="btn secondary" id="scan-adapters" ${networkAdaptersBusy?"disabled":""}>${networkAdaptersBusy?"Scanning…":"Scan adapters"}</button></div>${adapterView}<div class="notice">A driver update may fix compatibility or stability problems, but it cannot guarantee lower ping. Use the Downloads Center and confirm the exact adapter and PC model before installing.</div><div class="section-head"><div><h2>Ping measurement</h2><p>Five ICMP echo requests</p></div></div>${result}${pingGuidance(r)}<div class="section-head"><div><h2>DNS resolution</h2><p>Uses the Windows DNS resolver</p></div></div>${dns}<div class="section-head"><div><h2>Route trace</h2><p>Windows route diagnostic, maximum 12 hops</p></div></div>${trace}`;
}
async function scanNetworkAdapters(){
 networkAdaptersBusy=true;
 if(current==="network")renderPage();
 let errorMessage="";
 try{networkAdapters=await invoke("network_adapters");}
 catch(e){errorMessage=e.message||String(e);}
 finally{networkAdaptersBusy=false;if(current==="network"){renderPage();if(errorMessage)showError(errorMessage);}}
}
async function runDns(){
 const input=document.getElementById("ping-host");if(!input)return;
 pingHost=input.value.trim();
 const btn=document.getElementById("run-dns");if(btn){btn.disabled=true;btn.textContent="Resolving…";}
 try{dnsResult=await invoke("network_dns",{host:pingHost});}
 catch(e){showError(e.message||String(e));}
 finally{if(current==="network")renderPage();}
}
async function runTrace(){
 const input=document.getElementById("ping-host");if(!input)return;
 pingHost=input.value.trim();
 const btn=document.getElementById("run-trace");if(btn){btn.disabled=true;btn.textContent="Tracing…";}
 try{traceResult=await invoke("network_trace",{host:pingHost});}
 catch(e){showError(e.message||String(e));}
 finally{if(current==="network")renderPage();}
}
async function runPing(){
 const input=document.getElementById("ping-host"); if(!input)return;
 pingHost=input.value.trim();
 const btn=document.getElementById("run-ping");btn.disabled=true;btn.textContent="Testing…";
 try{pingResult=await invoke("network_ping",{host:pingHost});}
 catch(e){showError(e.message||String(e));}
 finally{if(current==="network"){renderPage();}}
}
function gameGpuPreferenceLabel(status){
 if(!status)return "Not checked";
 if(status.high_performance)return "High performance";
 if(status.preference===null)return "Windows default";
 if(status.preference==="GpuPreference=1;")return "Power saving";
 return "Custom Windows preference";
}
function gamesPage(){
 const games=installedGames;
 const content=games===null?'<div class="notice">Game scan has not run yet.</div>':games.length===0?'<div class="notice">No supported game installations were found in the scanned launcher locations.</div>':`<div class="game-list">${games.map(g=>{
  const status=g.executable?gameGpuStatuses[g.executable]:null;
  const controls=g.executable?`<div class="game-gpu-controls"><small>Windows GPU preference: <b>${esc(gameGpuPreferenceLabel(status))}</b></small><div class="action-row"><button class="btn secondary check-game-gpu" data-exe="${esc(g.executable)}" data-install="${esc(g.install_path)}">Check setting</button><button class="btn set-game-gpu" data-exe="${esc(g.executable)}" data-install="${esc(g.install_path)}" data-game="${esc(g.name)}" ${status?.high_performance?"disabled":""}>${status?.high_performance?"High-performance enabled":"Use high-performance GPU"}</button>${status?.backed_up?`<button class="btn secondary restore-game-gpu" data-exe="${esc(g.executable)}" data-install="${esc(g.install_path)}" data-game="${esc(g.name)}">Restore original</button>`:""}<button class="btn secondary choose-game-exe" data-install="${esc(g.install_path)}" data-game="${esc(g.name)}" ${status?.backed_up?"disabled":""}>${status?.backed_up?"Restore original before changing":"Change executable"}</button></div></div>`:`<div class="game-gpu-controls"><small>Choose the game's .exe to enable its Windows GPU preference control.</small><div class="action-row"><button class="btn secondary choose-game-exe" data-install="${esc(g.install_path)}" data-game="${esc(g.name)}">Choose game executable</button></div></div>`;
  return `<article class="game-row"><div class="game-badge">${icon("games")}</div><div class="game-details"><b>${esc(g.name)}</b><span>${esc(g.launcher)} · ${esc(g.install_path)}</span>${g.executable?'<small>Executable verified</small>':""}${controls}</div><span class="pill ready">DETECTED</span></article>`;
 }).join("")}</div>`;
 return `<div class="page-heading"><div class="eyebrow">LOCAL GAME DISCOVERY</div><h1>Game Library</h1><p>Scan supported game installs and set a reversible Windows GPU preference for games with a verified executable.</p></div><div class="notice">High-performance preference is a Windows per-app graphics setting. It does not guarantee higher FPS, and Windows or your GPU driver may require restarting the game before the preference takes effect.</div><div class="section-head"><div><h2>Installed games</h2><p>Detected from local launcher manifests</p></div><button class="btn secondary" id="scan-games">↻ Scan games</button></div>${content}<p class="footnote">Detection checks Epic and Steam manifests plus common EA, Ubisoft, Xbox and Riot install folders. Custom locations and protected WindowsApps installs may not appear yet. Only verified executable paths show GPU preference controls.</p>`;
}
async function scanGames(){
 const btn=document.getElementById("scan-games");if(btn){btn.disabled=true;btn.textContent="Scanning…";}
 try{const detected=await invoke("game_scan");installedGames=detected.map(g=>({...g,executable:gameExecutableOverrides[g.install_path]||g.executable||null}));gameGpuStatuses={};}
 catch(e){showError(e.message||String(e));}
 finally{if(current==="games"){renderPage();}}
}
function loadGameExecutableOverrides(){
 try{
  const value=JSON.parse(localStorage.getItem("lio-hub-game-executables-v1")||"{}");
  if(!value||typeof value!=="object"||Array.isArray(value))return {};
  return Object.fromEntries(Object.entries(value).filter(([folder,exe])=>typeof folder==="string"&&folder.length<=4096&&typeof exe==="string"&&exe.length<=4096&&exe===exe.trim()&&!/[\u0000-\u001f]/.test(folder+exe)).slice(0,200));
 }catch{return {};}
}
function saveGameExecutableOverrides(){localStorage.setItem("lio-hub-game-executables-v1",JSON.stringify(gameExecutableOverrides));}
async function chooseGameExecutable(installDirectory,game){
 try{
  const currentEntry=installedGames?.find(item=>item.install_path===installDirectory);
  if(currentEntry?.executable){
   const currentStatus=await invoke("game_gpu_status",{executable:currentEntry.executable,installDirectory});
   gameGpuStatuses[currentEntry.executable]=currentStatus;
   if(currentStatus.backed_up){renderPage();showError("Restore the original GPU preference before changing this game's executable.");return;}
  }
  const executable=await invoke("game_gpu_pick_executable",{installDirectory});
  if(!executable)return;
  const previous=gameExecutableOverrides;
  gameExecutableOverrides={...previous,[installDirectory]:executable};
  try{saveGameExecutableOverrides();}catch{gameExecutableOverrides=previous;throw new Error("Couldn't save the selected executable in local app storage.");}
  const entry=installedGames?.find(item=>item.install_path===installDirectory);
  if(entry)entry.executable=executable;
  try{gameGpuStatuses[executable]=await invoke("game_gpu_status",{executable,installDirectory});}
  catch(e){showError(e.message||String(e));}
  renderPage();
  showSuccess("Selected executable for "+game+".");
 }catch(e){showError(e.message||String(e));}
}
async function checkGameGpu(executable,installDirectory){
 try{gameGpuStatuses[executable]=await invoke("game_gpu_status",{executable,installDirectory});renderPage();}
 catch(e){showError(e.message||String(e));}
}
async function setGameGpu(executable,game,installDirectory){
 if(!window.confirm(`Set Windows to prefer the high-performance GPU for "${game}"? Lio Hub will save the exact previous setting first. This does not guarantee higher FPS.`))return;
 try{gameGpuStatuses[executable]=await invoke("game_gpu_high_performance",{executable,installDirectory});recordChange("Set high-performance GPU preference for "+game);renderPage();}
 catch(e){showError(e.message||String(e));}
}
async function restoreGameGpu(executable,game,installDirectory){
 if(!window.confirm(`Restore the exact Windows GPU preference that was saved for "${game}"?`))return;
 try{gameGpuStatuses[executable]=await invoke("game_gpu_restore",{executable,installDirectory});recordChange("Restored GPU preference for "+game);renderPage();}
 catch(e){showError(e.message||String(e));}
}
function loadReports(){
 try{
  const value=JSON.parse(localStorage.getItem("lio-hub-reports-v1")||"[]");
  if(!Array.isArray(value))return [];
  return value.filter(x=>{
   if(!x||typeof x!=="object"||typeof x.id!=="string"||x.id.length>100||!Number.isFinite(x.created_at)||typeof x.cpu_brand!=="string"||x.cpu_brand.length>300||!Number.isFinite(x.cpu_usage)||x.cpu_usage<0||x.cpu_usage>100||!Number.isFinite(x.memory_total_gb)||x.memory_total_gb<=0||!Number.isFinite(x.memory_used_gb)||x.memory_used_gb<0||x.memory_used_gb>x.memory_total_gb+0.2)return false;
   if(x.os_name!==undefined&&(typeof x.os_name!=="string"||x.os_name.length>100))return false;
   if(x.os_version!==undefined&&(typeof x.os_version!=="string"||x.os_version.length>200))return false;
   if(x.cores_physical!==undefined&&x.cores_physical!==null&&(!Number.isSafeInteger(x.cores_physical)||x.cores_physical<1||x.cores_physical>1024))return false;
   if(x.cores_logical!==undefined&&(!Number.isSafeInteger(x.cores_logical)||x.cores_logical<1||x.cores_logical>2048))return false;
   if(!Array.isArray(x.gpu_names)||x.gpu_names.length>8||!x.gpu_names.every(name=>typeof name==="string"&&name.length<=300))return false;
   if(!Array.isArray(x.disks)||x.disks.length>64||!x.disks.every(d=>d&&typeof d.mount==="string"&&d.mount.length<=300&&Number.isFinite(d.total_gb)&&d.total_gb>0&&Number.isFinite(d.free_gb)&&d.free_gb>=0&&d.free_gb<=d.total_gb+0.2))return false;
   if(!Array.isArray(x.top_processes)||x.top_processes.length>5||!x.top_processes.every(p=>p&&typeof p.name==="string"&&p.name.length<=300&&Number.isFinite(p.cpu)&&p.cpu>=0&&p.cpu<=100&&Number.isSafeInteger(p.memory_mb)&&p.memory_mb>=0))return false;
   if(x.ping!==null&&x.ping!==undefined&&(!x.ping||typeof x.ping.host!=="string"||x.ping.host.length>253||(x.ping.average_ms!==null&&(!Number.isFinite(x.ping.average_ms)||x.ping.average_ms<0))||!Number.isFinite(x.ping.packet_loss_percent)||x.ping.packet_loss_percent<0||x.ping.packet_loss_percent>100))return false;
   return true;
  }).slice(0,30);
 }catch{return [];}
}
function persistReports(){localStorage.setItem("lio-hub-reports-v1",JSON.stringify(savedReports.slice(0,30)));}
function loadChangeHistory(){
 try{const value=JSON.parse(localStorage.getItem("lio-hub-change-history-v1")||"[]");return Array.isArray(value)?value.filter(x=>x&&typeof x.label==="string"&&x.label.length<=100&&typeof x.created_at==="string").slice(0,100):[];}
 catch{return [];}
}
function recordChange(label){
 const previous=changeHistory;changeHistory=[{id:crypto.randomUUID(),label,created_at:new Date().toISOString()},...changeHistory].slice(0,100);
 try{localStorage.setItem("lio-hub-change-history-v1",JSON.stringify(changeHistory));}
 catch{changeHistory=previous;showError("The Windows change succeeded, but its local history entry could not be saved.");}
}
function changeHistoryMarkup(){
 if(!changeHistory.length)return '<div class="notice">No Windows changes have been recorded yet. Successful Lio Hub setting changes will appear here.</div>';
 return changeHistory.map(item=>'<article class="macro-card"><div class="macro-card-head"><b>'+esc(item.label)+'</b><small>'+esc(new Date(item.created_at).toLocaleString())+'</small></div></article>').join("");
}
function settingsPage(){
 return `<div class="page-heading"><div class="eyebrow">LOCAL APP CONTROLS</div><h1>Settings</h1><p>Manage data stored by Lio Hub on this PC. Restore points are kept separately so clearing reports or macros does not remove Windows rollback data.</p></div><div class="stats">${stat("APP MODE","OFFLINE-FIRST","No account or cloud database")}${stat("SAVED MACROS",String(macroProfiles.length),"Stored in local app storage")}${stat("SAVED REPORTS",String(savedReports.length),"Maximum 30 snapshots")}${stat("CHANGE HISTORY",String(changeHistory.length),"Maximum 100 local actions")}</div><div class="section-head"><div><h2>Local data</h2><p>These actions only affect Lio Hub's saved macros and reports</p></div></div><div class="panel"><div class="action-row"><button class="btn secondary" id="clear-macros-settings" ${macroProfiles.length?"":"disabled"}>Delete all saved macros</button><button class="btn secondary" id="clear-reports-settings" ${savedReports.length?"":"disabled"}>Delete all reports</button><button class="btn secondary" id="clear-change-history-settings" ${changeHistory.length?"":"disabled"}>Clear change history</button></div><p class="footnote">Windows Game Mode, background capture and power-plan restore points are not deleted by these controls.</p></div><div class="section-head"><div><h2>Privacy</h2><p>Core diagnostics run locally. There is no telemetry upload or account sign-in in this rebuild.</p></div></div>`;
}
function clearChangeHistory(){
 if(!window.confirm("Clear local Windows change history? This does not change Windows settings or remove restore backups."))return;
 const previous=changeHistory;changeHistory=[];
 try{localStorage.setItem("lio-hub-change-history-v1","[]");renderPage();}
 catch(e){changeHistory=previous;showError("Couldn't clear change history: "+e.message);}
}
function clearAllMacros(){
 if(!window.confirm("Delete every saved Macro Studio workflow from this PC? This cannot be undone."))return;
 const previous=macroProfiles;
 macroProfiles=[];
 try{saveMacroProfiles();renderPage();}
 catch(e){macroProfiles=previous;showError("Couldn't clear saved macros in local app storage.");}
}
function reportsPage(){
 const items=savedReports.length?savedReports.map(r=>{
  const pingLine=r.ping?`<p class="muted">Ping to ${esc(r.ping.host)}: ${r.ping.average_ms===null?"no replies":r.ping.average_ms.toFixed(1)+" ms"} average · ${r.ping.packet_loss_percent.toFixed(0)}% loss</p>`:'<p class="muted">No network measurement included</p>';
  const diskSummary=(r.disks||[]).map(d=>`${esc(d.mount)}: ${Math.max(0,d.total_gb-d.free_gb).toFixed(1)} / ${d.total_gb.toFixed(1)} GB used`).join(" · ");
  const processSummary=(r.top_processes||[]).map(p=>`${esc(p.name)} (${p.cpu.toFixed(1)}% CPU, ${p.memory_mb} MB)`).join(" · ");
  const details=(diskSummary||processSummary)?`<details class="report-details"><summary>Storage and process details</summary>${diskSummary?`<p class="muted"><b>Drives:</b> ${diskSummary}</p>`:""}${processSummary?`<p class="muted"><b>Top processes:</b> ${processSummary}</p>`:""}</details>`:"";
  return `<article class="macro-card"><div class="macro-card-head"><div><b>${esc(new Date(r.created_at).toLocaleString())}</b><small>${esc(r.cpu_brand)} · ${r.cores_physical??"?"} physical / ${r.cores_logical??"?"} logical cores · ${r.memory_used_gb.toFixed(1)} / ${r.memory_total_gb.toFixed(1)} GB RAM</small></div><button class="btn secondary delete-report" data-id="${esc(r.id)}">Delete</button></div><p class="muted">${esc([r.os_name,r.os_version].filter(Boolean).join(" ")||"OS unavailable")} · CPU ${r.cpu_usage.toFixed(1)}% · ${esc((r.gpu_names||[]).join(", ")||"GPU not detected")}</p>${pingLine}${details}</article>`;
 }).join(""):'<div class="notice">No reports saved yet. Run a system scan, then save a local report.</div>';
 return `<div class="page-heading"><div class="eyebrow">LOCAL DIAGNOSTIC HISTORY</div><h1>Reports</h1><p>Save local system snapshots and review successful Windows setting changes. Everything stays on this PC.</p></div><div class="action-row"><button class="btn" id="save-report" ${analysis?"":"disabled"}>Save current report</button><button class="btn secondary" id="clear-reports" ${savedReports.length?"":"disabled"}>Clear report history</button></div><div class="section-head"><div><h2>Windows change history</h2><p>${changeHistory.length} of 100 recent actions</p></div></div><div class="macro-list">${changeHistoryMarkup()}</div><div class="action-row"><button class="btn secondary" id="clear-change-history" ${changeHistory.length?"":"disabled"}>Clear change history</button></div><div class="section-head"><div><h2>Saved reports</h2><p>${savedReports.length} of 30 local snapshots</p></div></div><div class="macro-list">${items}</div>`;
}
function saveCurrentReport(){
 if(!analysis){showError("Run a system scan before saving a report.");return;}
 const report={id:crypto.randomUUID(),created_at:Date.now(),os_name:analysis.os_name,os_version:analysis.os_version,cores_physical:analysis.cores_physical,cores_logical:analysis.cores_logical,cpu_brand:analysis.cpu_brand,cpu_usage:analysis.cpu_usage,memory_total_gb:analysis.memory_total_gb,memory_used_gb:analysis.memory_used_gb,gpu_names:analysis.gpu_names||[],disks:analysis.disks||[],top_processes:analysis.top_processes||[],ping:pingResult?{host:pingResult.host,average_ms:pingResult.average_ms,packet_loss_percent:pingResult.packet_loss_percent}:null};
 const previous=savedReports;
 savedReports=[report,...previous].slice(0,30);
 try{persistReports();renderPage();showSuccess("Saved a local diagnostic report.");}
 catch(e){savedReports=previous;showError("Couldn't save the report in local app storage.");}
}
function deleteReport(id){
 const previous=savedReports;
 savedReports=previous.filter(r=>r.id!==id);
 try{persistReports();renderPage();}
 catch(e){savedReports=previous;showError("Couldn't update report history in local app storage.");}
}
function clearReports(){
 if(!window.confirm("Delete all locally saved diagnostic reports? This cannot be undone."))return;
 const previous=savedReports;
 savedReports=[];
 try{persistReports();renderPage();}
 catch(e){savedReports=previous;showError("Couldn't clear report history in local app storage.");}
}
function streamingPage(){
 const status=streamStatus===null?'<div class="notice">Scan running applications to check whether OBS Studio is open and list available audio endpoints.</div>':streamStatus.obs_running?'<div class="stats">'+stat("OBS STUDIO","RUNNING","Detected locally")+'</div><div class="notice">OBS is open. Lio Hub does not read stream keys, scenes or recordings.</div>':'<div class="stats">'+stat("OBS STUDIO","NOT DETECTED","OBS may not be installed or open")+'</div>';
 const devices=streamStatus===null?'<div class="notice">Audio endpoint scan has not run yet.</div>':(streamStatus.audio_devices||[]).length?'<ul class="device-list">'+streamStatus.audio_devices.map(name=>'<li>'+esc(name)+'</li>').join("")+'</ul>':'<div class="notice">No available Windows audio endpoints were returned. Check Windows sound settings if you expected to see a device.</div>';
 const storage=streamAnalysis===null?'<div class="notice">Scan to check free space on detected drives before choosing an OBS recording location.</div>':(streamAnalysis.disks||[]).length?'<div class="stats">'+streamAnalysis.disks.map(d=>stat("DRIVE "+esc(d.mount),d.free_gb.toFixed(1)+" GB FREE",d.total_gb.toFixed(1)+" GB total")).join("")+'</div>':'<div class="notice">No supported drives were detected. Check Windows Storage settings before recording.</div>';
 return `<div class="page-heading"><div class="eyebrow">STREAMING CENTER</div><h1>Streaming Center</h1><p>Check OBS, audio devices and available storage before a stream or recording.</p></div><div class="panel"><h2>Quick stream checklist</h2><ul><li>Confirm OBS is running before starting your stream</li><li>Confirm the correct microphone and desktop audio sources in OBS</li><li>Choose a recording drive with enough free space</li><li>Make a short local test recording before going live</li></ul><p class="footnote">Lio Hub lists Windows device names and free space only. It does not capture microphone audio or test stream output.</p></div><div class="section-head"><div><h2>OBS Studio</h2><p>Read-only local process check</p></div><div class="action-row"><button class="btn secondary" id="scan-obs">${streamScanBusy?"Scanning…":"Scan devices"}</button><button class="btn" id="launch-obs" ${streamStatus?.obs_running?"disabled":""}>${streamStatus?.obs_running?"OBS is running":"Launch OBS"}</button><button class="btn secondary" id="open-obs-download">Get OBS</button></div></div>${status}<div class="section-head"><div><h2>Available audio endpoints</h2><p>Windows playback and recording endpoint names</p></div></div>${devices}<div class="section-head"><div><h2>Recording storage</h2><p>Free space on detected drives. Select the recording location inside OBS.</p></div></div>${storage}<div class="notice">This scan does not test microphone audio, change sound settings or inspect OBS credentials. A free-space reading is not a guarantee that a recording will fit.</div>`;
}
async function launchObs(){
 const button=document.getElementById("launch-obs");
 if(button){button.disabled=true;button.textContent="Launching…";}
 try{
  await invoke("launch_obs");
  await scanObs();
  const page=document.getElementById("page");
  if(page)page.insertAdjacentHTML("afterbegin",'<div class="notice">OBS launch requested. Check the status above to confirm it is running.</div>');
 }catch(e){showError(e.message||String(e));}
 finally{const currentButton=document.getElementById("launch-obs");if(currentButton&&!streamStatus?.obs_running){currentButton.disabled=false;currentButton.textContent="Launch OBS";}}
}
async function scanObs(){
 streamScanBusy=true;
 const btn=document.getElementById("scan-obs");if(btn){btn.disabled=true;btn.textContent="Scanning…";}
 const results=await Promise.allSettled([invoke("streaming_status"),invoke("pc_analysis")]);
 if(results[0].status==="fulfilled")streamStatus=results[0].value;
 if(results[1].status==="fulfilled")streamAnalysis=results[1].value;
 const errors=results.filter(x=>x.status==="rejected").map(x=>x.reason?.message||String(x.reason));
 streamScanBusy=false;
 if(current==="streaming")renderPage();
 if(errors.length)showError(errors.join("; "));
}
async function launchTaskManager(){
 try{await invoke("launch_task_manager");}
 catch(e){showError(e.message||String(e));}
}
function monitorContent(){
 const a=analysis;
 if(!a)return '<div class="notice">Start monitoring to collect hardware readings from this PC.</div>';
 const memoryPercent=a.memory_total_gb>0?Math.min(100,Math.max(0,a.memory_used_gb/a.memory_total_gb*100)):0;
 const cpuPercent=Math.min(100,Math.max(0,a.cpu_usage));
 const disks=(a.disks||[]).map(d=>{const used=Math.max(0,d.total_gb-d.free_gb);const usedPercent=d.total_gb>0?Math.min(100,used/d.total_gb*100):0;return `<article class="stat"><span>DISK · ${esc(d.mount)}</span><strong>${d.free_gb.toFixed(1)} GB free</strong><small>${usedPercent.toFixed(1)}% used · ${d.total_gb.toFixed(1)} GB total</small></article>`;}).join("");
 const processes=(a.top_processes||[]).map(p=>`<tr><td>${esc(p.name)}</td><td>${p.cpu.toFixed(1)}%</td><td>${p.memory_mb} MB</td></tr>`).join("");
 const guidance=[];
 if(cpuPercent>=85)guidance.push("CPU load is high in this sample. Check the top-process list and close apps you recognize and do not need. Avoid ending Windows system processes.");
 if(memoryPercent>=85)guidance.push("RAM use is high. Save your work, then close unused browser tabs and apps you recognize.");
 if((a.disks||[]).some(d=>d.total_gb-d.free_gb>=0&&d.free_gb<10))guidance.push("A detected drive has less than 10 GB free. Use Windows Storage settings to review cleanup options; Lio Hub will not delete your files automatically.");
 const advice=guidance.length?`<div class="notice"><b>PC health suggestions</b><ul>${guidance.map(item=>`<li>${esc(item)}</li>`).join("")}</ul><small>These are simple thresholds, not a diagnosis. Recheck after closing apps or freeing space.</small></div>`:`<div class="notice">No high CPU/RAM or low-drive-space warning was detected in this sample.</div>`;
 return `<div class="stats">${stat("CPU LOAD",a.cpu_usage.toFixed(1)+"%","Current system reading")}${stat("MEMORY",a.memory_used_gb.toFixed(1)+" / "+a.memory_total_gb.toFixed(1)+" GB",memoryPercent.toFixed(1)+"% of detected RAM in use")}${stat("PROCESSOR",esc(a.cpu_brand),a.cores_logical+" logical cores")}${stat("GRAPHICS",esc((a.gpu_names||[]).join(", ")||"Not detected"),"Adapter name only")}</div><div class="panel"><div class="section-head"><div><h2>Live utilization</h2><p>Open Windows Task Manager for more process details</p></div><button class="btn secondary" id="open-task-manager">Open Task Manager</button></div><label>CPU · ${a.cpu_usage.toFixed(1)}%</label><progress max="100" value="${cpuPercent}"></progress><label>RAM · ${memoryPercent.toFixed(1)}%</label><progress max="100" value="${memoryPercent}"></progress></div><div class="section-head"><div><h2>Storage</h2><p>Free space and used percentage on detected drives</p></div></div><div class="stats">${disks||'<div class="notice">No supported local drives detected.</div>'}</div><div class="section-head"><div><h2>Top processes</h2><p>Sorted by CPU use during the latest sample</p></div></div><div class="table-wrap"><table><thead><tr><th>Process</th><th>CPU</th><th>Memory</th></tr></thead><tbody>${processes||'<tr><td colspan="3">No process data</td></tr>'}</tbody></table></div>${advice}<p class="footnote">Readings refresh every two seconds while monitoring is active. GPU utilization, frame rate and temperatures are not yet available from this monitor.</p>`;
}
function monitorPage(){
 return `<div class="page-heading"><div class="eyebrow">HARDWARE TELEMETRY</div><h1>Live Monitor</h1><p>Live CPU and RAM utilization, drive capacity and the busiest processes on this PC.</p></div><div class="action-row"><button class="btn" id="start-monitor" ${monitorTimer?"disabled":""}>Start monitoring</button><button class="btn secondary" id="stop-monitor" ${monitorTimer?"":"disabled"}>Stop monitoring</button></div><div id="monitor-content">${monitorContent()}</div>`;
}
async function refreshMonitor(){
 if(monitorBusy||current!=="monitor")return;
 monitorBusy=true;
 try{analysis=await invoke("pc_analysis");}
 catch(e){if(current==="monitor")showError(e.message||String(e));}
 finally{monitorBusy=false;if(current==="monitor"){const el=document.getElementById("monitor-content");if(el)el.innerHTML=monitorContent();}}
}
function startLiveMonitor(){
 if(monitorTimer)return;
 refreshMonitor();
 monitorTimer=setInterval(refreshMonitor,2000);
 renderPage();
}
function stopLiveMonitor(){
 if(monitorTimer){clearInterval(monitorTimer);monitorTimer=null;}
}
const downloadCatalog = [
 ["nvidia-drivers","NVIDIA graphics drivers","GPU drivers for supported GeForce and NVIDIA graphics cards","GPU / FPS","Choose the exact GPU and Windows version before downloading."],
 ["amd-drivers","AMD drivers and support","Radeon graphics, Ryzen chipset and supported AMD device drivers","GPU / CHIPSET","Select the exact product family and model."],
 ["intel-downloads","Intel drivers and software","Intel graphics, wireless, Ethernet and chipset downloads","GPU / NETWORK","Use the product name to find the correct package."],
 ["intel-dsa","Intel Driver & Support Assistant","Intel's official detection tool for supported Intel hardware","AUTO DETECTION","Checks supported Intel components and lists matching updates."],
 ["obs-download","OBS Studio","Official OBS Studio installer for Windows","STREAMING","For recording and livestreaming. Check system requirements first."],
 ["ollama-download","Ollama for local Void AI","Official installer for running local AI models on your own PC","LOCAL AI","After installing Ollama, download a model in Ollama before scanning in Lio Hub."],
 ["windows-drivers","Windows driver update help","Microsoft instructions for updating drivers safely through Windows","WINDOWS","Check Windows Update and your PC maker's support page first."],
 ["hp-drivers","HP support drivers","Official HP drivers, software and firmware for supported devices","PC MANUFACTURER","Choose your exact HP product model."],
 ["dell-drivers","Dell support drivers","Official Dell driver and support downloads","PC MANUFACTURER","Choose the exact Dell model or product family."],
 ["lenovo-drivers","Lenovo PC support","Official Lenovo PC drivers and support","PC MANUFACTURER","Select your exact PC model before installing."],
 ["asus-drivers","ASUS support downloads","Official ASUS drivers and support packages","PC MANUFACTURER","Choose the exact motherboard or PC model."],
 ["acer-drivers","Acer drivers and manuals","Official Acer driver and support downloads","PC MANUFACTURER","Confirm the exact Acer model."],
 ["msi-drivers","MSI support downloads","Official MSI drivers and support downloads","PC MANUFACTURER","Choose the exact motherboard or system model."]
];
function detectedOemDownloadId(){
 const manufacturer=(analysis?.system_manufacturer||"").toLowerCase();
 if(manufacturer.includes("hewlett")||manufacturer==="hp"||manufacturer.startsWith("hp "))return "hp-drivers";
 if(manufacturer.includes("dell"))return "dell-drivers";
 if(manufacturer.includes("lenovo"))return "lenovo-drivers";
 if(manufacturer.includes("asus"))return "asus-drivers";
 if(manufacturer.includes("acer"))return "acer-drivers";
 if(manufacturer.includes("micro-star")||manufacturer.includes("msi"))return "msi-drivers";
 return null;
}
function downloadsPage(){
 const oemId=detectedOemDownloadId();
 const pcCard=analysis?'<div class="panel"><h2>Detected PC</h2><p>'+esc([analysis.system_manufacturer,analysis.system_model].filter(Boolean).join(" ")||"Model not reported")+'</p>'+(oemId?'<button class="btn" id="open-detected-oem">Open matching manufacturer support</button>':'<p class="footnote">Choose the PC manufacturer below and confirm the exact model on its official support site.</p>')+'</div>':'<div class="notice">Run a system scan first to identify your PC manufacturer and model. Lio Hub can then point you to the matching manufacturer support page when supported.</div>';
 const cards=downloadCatalog.map(([id,name,desc,tag,note])=>`<article class="panel download-card"><div class="module-top"><span class="pill ready">${esc(tag)}</span></div><h2>${esc(name)}</h2><p>${esc(desc)}</p><p class="footnote">${esc(note)}</p><button class="btn open-download" data-resource="${esc(id)}">Open official page</button></article>`).join("");
 return `<div class="page-heading"><div class="eyebrow">OFFICIAL SOFTWARE SOURCES</div><h1>Downloads Center</h1><p>Find trusted graphics, chipset, network and streaming downloads from their original publishers.</p></div><div class="notice"><b>Important</b> There is no safe universal ping booster or FPS download. A driver only helps when it matches your exact hardware and Windows version. Laptops and prebuilt PCs may need drivers from their manufacturer first. Lio Hub opens official pages and never silently installs software.</div>${pcCard}<div class="module-grid">${cards}</div><div class="notice">Before installing a driver: confirm the exact device model, read the release notes, save your work, and create a Windows restore point when available. Restart only if the installer asks.</div>`;
}
async function openDownloadResource(id){
 try{await invoke("open_download_resource",{resourceId:id});}
 catch(e){showError(e.message||String(e));}
}
function voidAiPage(){
 const models=voidModels===null?'<div class="notice">Check for Ollama and locally installed models. Lio Hub does not download models.</div>':voidModels.length?'<label for="void-model">Local model</label><select id="void-model">'+voidModels.map(m=>'<option value="'+esc(m.name)+'" '+(m.name===selectedVoidModel?'selected':'')+'>'+esc(m.name)+'</option>').join("")+'</select>':'<div class="notice">No local models were found. Install Ollama and download a model first, then scan again.</div>';
 const answer=voidResponse?'<section class="panel void-answer"><h2>Void AI response</h2><pre>'+esc(voidResponse)+'</pre></section>':'';
 return `<div class="page-heading"><div class="eyebrow">LOCAL AI WORKSPACE</div><h1>Void AI</h1><p>Ask for PC and gaming help or use the coding assistant with a model running locally on this PC.</p></div><div class="notice">Local-only connection to Ollama at 127.0.0.1. Your prompt and an optional read-only PC snapshot are sent to that local service only. Lio Hub does not connect to hosted AI providers, upload files or download models.</div><div class="notice">Local AI can use substantial RAM and CPU, and larger models may respond slowly on some PCs. Start with a smaller model that fits your hardware.</div><div class="panel"><h2>Set up Void AI</h2><p>Void AI runs through Ollama on this PC. Install Ollama, download a model that fits your RAM, then return here and choose Find local models. Lio Hub does not download models automatically.</p><button class="btn secondary" id="open-ollama-download">Get Ollama</button></div><div class="action-row void-shortcuts"><button class="btn secondary void-prompt-shortcut" data-prompt="Analyze my PC from the available Lio Hub scan. Identify the biggest likely performance limits and give me the safest next steps.">Analyze my PC</button><button class="btn secondary void-prompt-shortcut" data-prompt="Help me troubleshoot my ping using my latest network test and adapter information. Tell me what to check first.">Troubleshoot ping</button><button class="btn secondary void-prompt-shortcut" data-prompt="Help me prepare Fortnite for stable performance on this PC. Use the available hardware details and do not promise FPS gains.">Optimize Fortnite</button></div><div class="section-head"><div><h2>Local model</h2><p>Ollama must be installed, running and have at least one model downloaded</p></div><button class="btn secondary" id="scan-void-models" ${voidBusy?"disabled":""}>Find local models</button></div><div class="panel">${models}</div><div class="panel"><label for="void-mode">Assistant mode</label><select id="void-mode"><option value="assistant" ${voidMode==="assistant"?"selected":""}>Void AI Assistant</option><option value="coding" ${voidMode==="coding"?"selected":""}>Void AI Coding Assistant</option></select><label for="void-prompt">Your prompt</label><textarea id="void-prompt" rows="6" maxlength="12000" placeholder="Ask a question or describe the code you want help with...">${esc(voidPrompt)}</textarea><div class="action-row"><button class="btn" id="ask-void" ${voidBusy||!voidModels?.length?"disabled":""}>${voidBusy?"Thinking locally…":"Ask Void AI"}</button></div><p class="footnote">Responses are generated by your selected local model. Lio Hub never executes generated code or commands.</p></div>${answer}`;
}
async function scanVoidModels(){
 const button=document.getElementById("scan-void-models");if(button){button.disabled=true;button.textContent="Checking…";}
 let errorMessage="";
 try{voidModels=await invoke("void_ai_models");if(!voidModels.some(m=>m.name===selectedVoidModel))selectedVoidModel=voidModels[0]?.name||"";voidResponse="";}
 catch(e){voidModels=[];errorMessage=e.message||String(e);}
 finally{if(current==="void"){renderPage();if(errorMessage)showError(errorMessage);}}
}
function voidAiPcContext(){
 const lines=["LOCAL LIO HUB CONTEXT (read-only snapshots; may be incomplete)"];
 if(analysis){
  const disks=(analysis.disks||[]).map(d=>d.mount+": "+(d.total_gb-d.free_gb).toFixed(1)+" GB used of "+d.total_gb.toFixed(1)+" GB").join("; ");
  lines.push("PC manufacturer/model: "+[analysis.system_manufacturer,analysis.system_model].filter(Boolean).join(" "));
  lines.push("Operating system: "+[analysis.os_name,analysis.os_version].filter(Boolean).join(" "));
  lines.push("CPU: "+analysis.cpu_brand+"; physical cores: "+(analysis.cores_physical??"unknown")+"; logical cores: "+analysis.cores_logical);
  lines.push("GPU adapters: "+((analysis.gpu_names||[]).join(", ")||"not detected"));
  lines.push("RAM: "+analysis.memory_used_gb.toFixed(1)+" GB used of "+analysis.memory_total_gb.toFixed(1)+" GB");
  lines.push("CPU load at last scan: "+analysis.cpu_usage.toFixed(1)+"%");
  lines.push("Drives: "+(disks||"not detected"));
 }else lines.push("PC hardware scan: not available yet");
 if(installedGames!==null)lines.push("Detected games: "+(installedGames.slice(0,30).map(g=>g.name+" ("+g.launcher+")").join(", ")||"none detected"));
 else lines.push("Game library: not scanned");
 if(networkAdapters!==null)lines.push("Network adapters: "+(networkAdapters.map(a=>a.name+"; "+a.manufacturer+"; driver "+a.driver_version+"; "+a.speed).join(" | ")||"none detected"));
 else lines.push("Network adapters: not scanned");
 if(pingResult)lines.push("Latest ping test: host "+pingResult.host+", average "+(pingResult.average_ms===null?"no replies":pingResult.average_ms+" ms")+", jitter "+pingResult.jitter_ms+" ms, packet loss "+pingResult.packet_loss_percent+"%");
 if(dnsResult)lines.push("Latest DNS lookup: "+dnsResult.host+", "+dnsResult.lookup_ms+" ms, addresses "+(dnsResult.addresses||[]).join(", "));
 if(traceResult)lines.push("Latest route trace: "+traceResult.host+", hops "+(traceResult.hops||[]).join(" | "));
 if(gameMode!==null)lines.push("Windows Game Mode: "+(gameMode.enabled?"enabled":"not enabled"));
 if(captureStatus!==null)lines.push("Windows background capture: "+(captureStatus.background_capture_enabled?"enabled":"disabled"));
 if(powerPlans!==null)lines.push("Windows power plan: "+(powerPlans.find(p=>p.active)?.name||"not identified"));
 if(streamStatus!==null)lines.push("OBS: "+(streamStatus.obs_running?"running":"not detected")+"; audio endpoints: "+(streamStatus.audio_devices||[]).join(", "));
 lines.push("Treat all readings as snapshots, not live values. Do not infer missing hardware, driver compatibility, bottlenecks or results. Ask for a fresh scan if needed.");
 return lines.join("\n");
}
async function askVoid(){
 const model=document.getElementById("void-model")?.value||selectedVoidModel;
 const userPrompt=document.getElementById("void-prompt")?.value||"";
 const pcContext=voidAiPcContext();
 const prompt=pcContext?userPrompt+"\n\n"+pcContext:userPrompt;
 const mode=document.getElementById("void-mode")?.value||"assistant";
 if(!model){showError("Scan for an installed local model first.");return;}
 if(!userPrompt.trim()){showError("Enter a question or coding task first.");return;}
 if(utf8ByteLength(prompt)>12000){showError("Your prompt plus the PC snapshot is over the 12,000-byte limit. Shorten your question or refresh the PC scan.");return;}
 selectedVoidModel=model;voidPrompt=userPrompt;voidMode=mode;voidBusy=true;voidResponse="";renderPage();
 let errorMessage="";
 try{voidResponse=await invoke("void_ai_ask",{model,prompt,mode});}
 catch(e){errorMessage=e.message||String(e);}
 finally{voidBusy=false;if(current==="void"){renderPage();if(errorMessage)showError(errorMessage);}}
}
function modulePage(){
 const [title,sub,body]=descriptions[current]||descriptions.dashboard;
 return `<div class="page-heading"><div class="eyebrow">LIO HUB MODULE</div><h1>${title}</h1><p>${sub}</p></div><div class="panel"><div class="panel-icon">${icon(nav.find(x=>x[0]===current)[2])}</div><span class="pill">BUILDING</span><h2>${title} is being built</h2><p>${body}</p><p class="muted">This screen is intentionally marked as in development. It does not show pretend controls or claim that an optimization has been applied.</p><button class="btn secondary" id="back">← Back to dashboard</button></div>`;
}
async function refreshScan(){
 const btn=document.getElementById("refresh"); if(btn){btn.disabled=true;btn.textContent="Scanning…";}
 try { analysis=await invoke("pc_analysis"); }
 catch(e){ showError(e.message||String(e)); }
 finally { if(current==="dashboard"){layout();renderPage();} }
}
function showError(message){
 const old=document.querySelector(".error-banner"); if(old)old.remove();
 const page=document.getElementById("page"); if(page)page.insertAdjacentHTML("afterbegin",`<div class="notice error-banner">${esc(message)}</div>`);
}
function renderPage(){
 const page=document.getElementById("page"); if(!page)return;
 page.innerHTML=current==="dashboard"?dashboard():current==="games"?gamesPage():current==="inputs"?inputSetupPage():current==="fortnite"?fortniteTweaksPage():current==="optimizer"?gameOptimizerPage():current==="network"?networkPage():current==="fps"?powerPage():current==="downloads"?downloadsPage():current==="macros"?macroPage():current==="monitor"?monitorPage():current==="streaming"?streamingPage():current==="reports"?reportsPage():current==="settings"?settingsPage():current==="void"?voidAiPage():modulePage();
 page.querySelectorAll("[data-page]").forEach(b=>b.addEventListener("click",()=>{current=b.dataset.page;layout();renderPage();}));
 page.querySelector("#refresh")?.addEventListener("click",refreshScan);
 page.querySelector("#scan-input-controllers")?.addEventListener("click",scanInputControllers);
 page.querySelector("#test-controller-inputs")?.addEventListener("click",testControllerInputs);
 page.querySelectorAll("[data-save-input-map]").forEach(b=>b.addEventListener("click",()=>saveInputMap(b.dataset.saveInputMap)));
 page.querySelectorAll("[data-reset-input-map]").forEach(b=>b.addEventListener("click",()=>saveInputMap(b.dataset.resetInputMap,true)));

 const keyboardTest=page.querySelector("#keyboard-test");
 keyboardTest?.addEventListener("keydown",e=>{
  if(e.key===" ")e.preventDefault();
  const out=page.querySelector("#keyboard-test-status");if(!out)return;
  const key=e.key===" "?"Space":e.key.length===1?"Printable key":e.key;
  out.textContent="Key detected: "+key+(e.repeat?" (held)":"");
 });
 const mouseTest=page.querySelector("#mouse-test");
 mouseTest?.addEventListener("pointermove",e=>{
  const out=page.querySelector("#mouse-test-status");if(!out)return;
  const device=e.pointerType==="mouse"?"Mouse":e.pointerType==="pen"?"Pen":e.pointerType==="touch"?"Touch":"Unknown pointer";
  out.textContent=device+" movement detected";
 });
 mouseTest?.addEventListener("pointerdown",e=>{
  const out=page.querySelector("#mouse-test-status");if(!out)return;
  const device=e.pointerType==="mouse"?"Mouse":e.pointerType==="pen"?"Pen":e.pointerType==="touch"?"Touch":"Unknown pointer";
  const button=["primary","middle","secondary"][e.button]||"other";
  out.textContent=device+" "+button+" input detected";
 });

 page.querySelector("#scan-games")?.addEventListener("click",scanGames);
 page.querySelectorAll(".choose-game-exe").forEach(b=>b.addEventListener("click",()=>chooseGameExecutable(b.dataset.install,b.dataset.game)));
 page.querySelectorAll(".check-game-gpu").forEach(b=>b.addEventListener("click",()=>checkGameGpu(b.dataset.exe,b.dataset.install)));
 page.querySelectorAll(".set-game-gpu").forEach(b=>b.addEventListener("click",()=>setGameGpu(b.dataset.exe,b.dataset.game,b.dataset.install)));
 page.querySelectorAll(".restore-game-gpu").forEach(b=>b.addEventListener("click",()=>restoreGameGpu(b.dataset.exe,b.dataset.game,b.dataset.install)));
 page.querySelector("#run-ping")?.addEventListener("click",runPing);
 page.querySelector("#scan-adapters")?.addEventListener("click",scanNetworkAdapters);
 page.querySelector("#run-dns")?.addEventListener("click",runDns);
 page.querySelector("#run-trace")?.addEventListener("click",runTrace);
 page.querySelector("#apply-fps-boost")?.addEventListener("click",applyFpsBoost);
 page.querySelector("#scan-power")?.addEventListener("click",scanPowerPlans);
 page.querySelector("#scan-game-mode")?.addEventListener("click",scanGameMode);
 page.querySelector("#fortnite-scan-windows")?.addEventListener("click",async()=>{await Promise.allSettled([scanGameMode(),scanCapture()]);});
 page.querySelector("#fortnite-enable-game-mode")?.addEventListener("click",enableGameMode);
 page.querySelector("#fortnite-restore-game-mode")?.addEventListener("click",restoreGameMode);
 page.querySelector("#fortnite-disable-capture")?.addEventListener("click",disableCapture);
 page.querySelector("#fortnite-restore-capture")?.addEventListener("click",restoreCapture);
 page.querySelector("#fortnite-apply-recommended")?.addEventListener("click",applyRecommendedGameSettings);
 page.querySelector("#apply-recommended-game-settings")?.addEventListener("click",applyRecommendedGameSettings);
 page.querySelector("#scan-capture")?.addEventListener("click",scanCapture);
 page.querySelector("#disable-capture")?.addEventListener("click",disableCapture);
 page.querySelector("#restore-capture")?.addEventListener("click",restoreCapture);
 page.querySelector("#enable-game-mode")?.addEventListener("click",enableGameMode);
 page.querySelector("#restore-game-mode")?.addEventListener("click",restoreGameMode);
 page.querySelector("#restore-power")?.addEventListener("click",restorePowerPlan);
 page.querySelectorAll(".use-plan").forEach(b=>b.addEventListener("click",()=>usePowerPlan(b.dataset.guid)));
 page.querySelector("#macro-action")?.addEventListener("change",updateMacroInput);
 page.querySelector("#import-macros")?.addEventListener("click",importMacroProfiles);
 page.querySelector("#export-macros")?.addEventListener("click",exportMacroProfiles);
 page.querySelector("#add-step")?.addEventListener("click",addMacroStep);
 page.querySelector("#save-macro")?.addEventListener("click",saveMacro);
 page.querySelectorAll(".remove-step").forEach(b=>b.addEventListener("click",()=>{macroDraft.splice(Number(b.dataset.index),1);renderPage();}));
 page.querySelectorAll(".run-macro").forEach(b=>b.addEventListener("click",()=>runMacroProfile(b.dataset.id)));
 page.querySelectorAll(".delete-macro").forEach(b=>b.addEventListener("click",()=>deleteMacroProfile(b.dataset.id)));
 page.querySelector("#clear-macros-settings")?.addEventListener("click",clearAllMacros);
 page.querySelector("#clear-reports-settings")?.addEventListener("click",clearReports);
 page.querySelector("#save-report")?.addEventListener("click",saveCurrentReport);
 page.querySelector("#clear-reports")?.addEventListener("click",clearReports);
 page.querySelector("#clear-change-history")?.addEventListener("click",clearChangeHistory);
 page.querySelector("#clear-change-history-settings")?.addEventListener("click",clearChangeHistory);
 page.querySelectorAll(".delete-report").forEach(b=>b.addEventListener("click",()=>deleteReport(b.dataset.id)));
 page.querySelector("#scan-obs")?.addEventListener("click",scanObs);
 page.querySelector("#launch-obs")?.addEventListener("click",launchObs);
 page.querySelector("#open-obs-download")?.addEventListener("click",()=>openDownloadResource("obs-download"));
 page.querySelector("#apply-fps-boost")?.addEventListener("click",applyFpsBoost);
 page.querySelector("#scan-fps-pc")?.addEventListener("click",scanFpsPc);
 page.querySelectorAll(".open-download").forEach(b=>b.addEventListener("click",()=>openDownloadResource(b.dataset.resource)));
 page.querySelector("#open-detected-oem")?.addEventListener("click",()=>{const id=detectedOemDownloadId();if(id)openDownloadResource(id);});
 page.querySelectorAll(".void-prompt-shortcut").forEach(b=>b.addEventListener("click",()=>{voidPrompt=b.dataset.prompt||"";renderPage();}));
 page.querySelector("#open-ollama-download")?.addEventListener("click",()=>openDownloadResource("ollama-download"));
 page.querySelector("#scan-void-models")?.addEventListener("click",scanVoidModels);
 page.querySelector("#ask-void")?.addEventListener("click",askVoid);
 page.querySelector("#start-monitor")?.addEventListener("click",startLiveMonitor);
 page.querySelector("#open-task-manager")?.addEventListener("click",launchTaskManager);
 page.querySelector("#stop-monitor")?.addEventListener("click",()=>{stopLiveMonitor();renderPage();});
 page.querySelector("#back")?.addEventListener("click",()=>{current="dashboard";layout();renderPage();});
 if(lastAutoScanPage!==current){
  lastAutoScanPage=current;
  if(current==="optimizer"){scanGameMode();scanCapture();}
  else if(current==="fps"){if(powerPlans===null)scanPowerPlans();if(fpsAnalysis===null)scanFpsPc();}
  else if(current==="network"&&networkAdapters===null)scanNetworkAdapters();
  else if(current==="streaming"&&streamStatus===null)scanObs();
  else if(current==="monitor"&&!monitorTimer)startLiveMonitor();
 }
}
layout();renderPage();
invoke("app_info").then(v=>{appInfo=v;}).catch(()=>{});
