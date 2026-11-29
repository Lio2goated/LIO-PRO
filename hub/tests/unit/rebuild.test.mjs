import test from "node:test";
import assert from "node:assert/strict";
import { runInNewContext } from "node:vm";
import { readFile } from "node:fs/promises";

const read = path => readFile(new URL(path, import.meta.url), "utf8");

test("rebuilt app exposes the requested core modules", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  for (const name of ["Dashboard", "Game Library", "Fortnite Tweaks", "Game Optimizer", "FPS Optimizer", "Network & Ping", "Macro Studio", "Streaming Center", "Live Monitor", "Reports", "Void AI", "Settings"]) {
    assert.ok(ui.includes(name), `missing module: ${name}`);
  }
});

test("dashboard links to every shipped module", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const dashboard = ui.slice(ui.indexOf("function dashboard(){"), ui.indexOf("const descriptions ="));
  for (const id of ["games", "fortnite", "optimizer", "downloads", "fps", "network", "macros", "streaming", "monitor", "reports", "void", "settings"]) {
    assert.match(dashboard, new RegExp('\\["' + id + '",'));
  }
});

test("keyboard and pointer diagnostics identify device activity without capturing typed text", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /Printable key/);
  assert.match(ui, /if\(e\.key===" "\)e\.preventDefault\(\)/);
  assert.match(ui, /e\.repeat\?" \(held\)"/);
  assert.match(ui, /e\.pointerType==="mouse"\?"Mouse"/);
  assert.match(ui, /e\.pointerType==="pen"\?"Pen"/);
  assert.match(ui, /e\.pointerType==="touch"\?"Touch":"Unknown pointer"/);
  assert.match(ui, /\["primary","middle","secondary"\]/);
  assert.match(ui, /aria-live="polite"/);
  assert.match(ui, /id="keyboard-test" tabindex="0" role="group" aria-label="Keyboard test area"/);
  assert.match(ui, /id="mouse-test" tabindex="0" role="group" aria-label="Mouse test area"/);
  const styles = await read("../../ui/styles/rebuild.css");
  assert.match(styles, /\.input-test:focus-visible\{outline:2px solid/);
  assert.match(ui, /e\.pointerType==="touch"\?"Touch":"Unknown pointer"/);
  const handlers = ui.slice(ui.indexOf('const keyboardTest=page.querySelector'), ui.indexOf('page.querySelector("#scan-games")'));
  assert.doesNotMatch(handlers, /clipboard|localStorage|sessionStorage|value\s*=|innerHTML/);
});

test("controller diagnostics read button and stick state without injecting game inputs", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /id="test-controller-inputs"/);
  assert.match(ui, /function testControllerInputs\(\)/);
  assert.match(ui, /pad\.buttons\.map\(\(button,i\)=>button\.pressed\?i:null\)/);
  assert.match(ui, /Math\.abs\(x\.value\)>0\.08/);
  assert.match(ui, /area\.textContent=lines\.join/);
  assert.doesNotMatch(ui.slice(ui.indexOf("function testControllerInputs"), ui.indexOf("function fortniteTweaksPage")), /dispatchEvent|\.click\(\)|sendInput|keybd_event|SendInput/);
});

test("saved input layout notes reject malformed local storage and keep bounded values", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const start = ui.indexOf("function loadInputMap(kind){");
  const end = ui.indexOf("function inputMapEditor(", start);
  assert.ok(start >= 0 && end > start, "input layout loader is present");
  const defaults = {
    controller: [["Move", "Left stick"], ["Jump", "A / Cross"]],
    keyboard: [["Forward", "W"], ["Jump", "Space"]]
  };
  const run = stored => {
    const sandbox = {
      inputMapDefaults: defaults,
      localStorage: { getItem: () => stored },
      JSON, Array, Object, String
    };
    return runInNewContext(ui.slice(start, end) + String.fromCharCode(10) + "loadInputMap", sandbox);
  };
  assert.deepEqual(JSON.parse(JSON.stringify(run('{"controller":[["Injected label","X"]]}')("controller"))), defaults.controller);
  assert.deepEqual(JSON.parse(JSON.stringify(run('{"controller":[["Move",42],["Jump","Z"]]}')("controller"))), [["Move","Left stick"],["Jump","Z"]]);
  assert.deepEqual(JSON.parse(JSON.stringify(run(JSON.stringify({controller:[["Move","X".repeat(80)],["Jump","Z"]]}))("controller"))), [["Move","X".repeat(40)],["Jump","Z"]]);
  assert.deepEqual(JSON.parse(JSON.stringify(run("null")("controller"))), defaults.controller);
  assert.deepEqual(JSON.parse(JSON.stringify(run("{broken")("controller"))), defaults.controller);
});

test("Fortnite Tweaks page exposes reversible Windows controls and honest in-game guidance", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /function fortniteTweaksPage\(\)/);
  assert.match(ui, /id="fortnite-scan-windows"/);
  assert.match(ui, /id="fortnite-enable-game-mode"/);
  assert.match(ui, /id="fortnite-restore-game-mode"/);
  assert.match(ui, /id="fortnite-disable-capture"/);
  assert.match(ui, /id="fortnite-restore-capture"/);
  assert.match(ui, /data-page="games"/);
  assert.match(ui, /Tweak Zone \/ Tweak Offset/);
  assert.match(ui, /No tweak guarantees higher FPS/);
  assert.match(ui, /does not apply generic registry network-throttling/);
  assert.match(ui, /GPU driver profile guidance/);
  assert.match(ui, /Enhance pointer precision/);
  assert.match(ui, /XMP \/ EXPO/);
  assert.match(ui, /Resizable BAR/);
  assert.match(ui, /Startup apps/);
  assert.match(ui, /Lio Hub will not change BIOS settings/);
  assert.match(ui, /does not change vendor control-panel profiles automatically/);
});

test("gaming optimizations use direct reversible settings, not preset profiles", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/lib.rs");
  assert.match(ui, /invoke\("game_mode_enable"\)/);
  assert.match(ui, /invoke\("capture_disable"\)/);
  assert.match(ui, /invoke\("power_plan_apply"/);
  assert.match(ui, /invoke\("power_plan_restore"\)/);
  assert.match(native, /game_mode_restore/);
  assert.match(native, /capture_restore/);
  assert.doesNotMatch(native, /engine_(?:status|install|remove|run)/);
});

test("one-click gaming setup applies only reversible Windows settings", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/lib.rs");
  assert.match(ui, /id="apply-recommended-game-settings"/);
  assert.match(ui, /async function applyRecommendedGameSettings\(\)/);
  assert.match(ui, /invoke\("game_mode_enable"\)/);
  assert.match(ui, /invoke\("capture_disable"\)/);
  assert.match(ui, /window\.confirm\("Apply the recommended Windows gaming settings/);
  assert.match(native, /game_mode_enable/);
  assert.match(native, /capture_disable/);
  assert.match(ui, /No FPS increase is guaranteed/);
});

test("network ping results include cautious troubleshooting guidance", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /function pingGuidance\(result\)/);
  assert.match(ui, /result\.packet_loss_percent>0/);
  assert.match(ui, /result\.jitter_ms>15/);
  assert.match(ui, /result\.average_ms>80/);
  assert.match(ui, /A short test cannot guarantee stable in-game ping/);
  assert.match(ui, /These are troubleshooting clues, not automatic fixes/);
});

test("network diagnostics expose both ping and DNS lookup", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/network.rs");
  const commands = await read("../../src-tauri/src/lib.rs");
  assert.match(ui, /invoke\("network_ping"/);
  assert.match(ui, /invoke\("network_dns"/);
  assert.match(native, /pub fn dns_lookup/);
  assert.match(commands, /network_dns/);
});

test("network diagnostics expose bounded Windows route tracing", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/network.rs");
  const commands = await read("../../src-tauri/src/lib.rs");
  assert.match(ui, /invoke\("network_trace"/);
  assert.match(ui, /id="run-trace"/);
  assert.match(native, /\.args\(\["-d", "-h", "12", "-w", "700", host\]\)/);
  assert.match(native, /pub fn trace_route/);
  assert.match(commands, /network_trace/);
});

test("game library scans the documented common launchers", async () => {
  const games = await read("../../src-tauri/src/games.rs");
  for (const launcher of ["Epic Games", "Steam", "EA app", "Ubisoft Connect", "Xbox app", "Riot Client"]) {
    assert.ok(games.includes(launcher), `missing launcher: ${launcher}`);
  }
});

test("live monitor refreshes local hardware readings and cleans up on navigation", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /setInterval\(refreshMonitor,2000\)/);
  assert.match(ui, /function stopLiveMonitor\(\)/);
  assert.match(ui, /pc_analysis/);
});

test("streaming center detects OBS locally without reading stream secrets", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const analyzer = await read("../../src-tauri/src/analyzer.rs");
  assert.match(ui, /invoke\("streaming_status"\)/);
  assert.match(analyzer, /obs64\.exe/);
  assert.match(analyzer, /obs\.exe/);
  assert.match(analyzer, /does not inspect stream keys/);
  assert.match(analyzer, /Get-PnpDevice -Class AudioEndpoint -Status OK/);
  assert.match(analyzer, /pub audio_devices: Vec<String>/);
  assert.match(ui, /Available audio endpoints/);
});

test("macro import and saved local data validate every step shape", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /function isValidMacroStepShape\(step\)/);
  assert.match(ui, /function isValidMacroShape\(macro\)/);
  assert.match(ui, /value\.filter\(isValidMacroShape\)/);
  assert.match(ui, /data\.macros\.every\(isValidMacroShape\)/);
});

test("Macro Studio validates HTTPS links before saving or importing", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /function isValidMacroHttpsUrl\(value\)/);
  assert.match(ui, /parsed\.protocol!==\"https:\"/);
  assert.match(ui, /authority\.includes\(\"@\"\)/);
  assert.match(ui, /x00-\\x7f/);
  assert.match(ui, /parts\[0\]\.toLowerCase\(\)!==host\.toLowerCase\(\)/);
  assert.match(ui, /if\(step\.type===\"open_url\"\)return isValidMacroHttpsUrl\(step\.url\)/);
  assert.match(ui, /Enter a valid HTTPS website address/);
});

test("Macro Studio confirms before replacing existing macros during import", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const start = ui.indexOf("async function importMacroProfiles(){");
  const end = ui.indexOf("\nfunction showSuccess", start);
  assert.ok(start >= 0 && end > start, "macro import function is present");
  const importer = ui.slice(start, end);
  const confirmation = importer.indexOf("window.confirm(");
  const mutation = importer.indexOf("macroProfiles=imported.map");
  assert.ok(confirmation >= 0 && mutation > confirmation, "confirmation must happen before replacing saved macros");
  assert.match(importer, /Export them first if you want to keep a separate copy/);
});

test("Macro Studio caps locally saved profiles at 200", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /value\.filter\(isValidMacroShape\)\.slice\(0,200\)/);
  assert.match(ui, /macroProfiles\.length>=200/);
  assert.match(ui, /up to 200 macros/);
  const start = ui.indexOf("function isSupportedMacroImport(data){");
  const end = ui.indexOf("async function importMacroProfiles(){", start);
  const validate = runInNewContext(ui.slice(start, end) + "\nisSupportedMacroImport", {
    isValidMacroShape: macro => macro && macro.valid === true,
    Number,
    Array
  });
  assert.equal(validate({ format: "lio-macro-studio", macros: Array(200).fill({ valid: true }), version: 1 }), true);
  assert.equal(validate({ format: "lio-macro-studio", macros: Array(201).fill({ valid: true }), version: 1 }), false);
});

test("Macro Studio text limits match the native UTF-8 byte limit", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const start = ui.indexOf("function utf8ByteLength(value){");
  const end = ui.indexOf("function isValidMacroShape(macro){", start);
  assert.ok(start >= 0 && end > start, "UTF-8 macro validator is present");
  const validate = runInNewContext(ui.slice(start, end) + "\nisValidMacroStepShape", { TextEncoder });
  assert.equal(validate({ type: "copy_text", text: "a".repeat(10000) }), true);
  assert.equal(validate({ type: "copy_text", text: "a".repeat(10001) }), false);
  assert.equal(validate({ type: "copy_text", text: "é".repeat(5000) }), true);
  assert.equal(validate({ type: "copy_text", text: "é".repeat(5001) }), false, "multibyte text is measured in bytes");
});

test("Macro Studio import rejects unsupported profile versions", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const start = ui.indexOf("function isSupportedMacroImport(data){");
  const end = ui.indexOf("async function importMacroProfiles(){", start);
  assert.ok(start >= 0 && end > start, "import version validator is present");
  const validate = runInNewContext(ui.slice(start, end) + "\nisSupportedMacroImport", {
    isValidMacroShape: macro => macro && macro.valid === true,
    Number,
    Array
  });
  assert.equal(validate({ format: "lio-macro-studio", macros: [], version: 1 }), true);
  assert.equal(validate({ format: "lio-macro-studio", macros: [] }), true, "legacy profiles without a version remain supported");
  assert.equal(validate({ format: "lio-macro-studio", macros: [], version: 1.0 }), true);
  for (const version of [0, 2, 1.5, "1", null]) {
    assert.equal(validate({ format: "lio-macro-studio", macros: [], version }), false, "rejected unsupported version " + version);
  }
  assert.equal(validate({ format: "other", macros: [], version: 1 }), false);
  assert.equal(validate({ format: "lio-macro-studio", macros: [{}], version: 1 }), false, "invalid macro shapes are rejected");
});

test("Macro Studio HTTPS validator accepts safe hosts and rejects malformed authorities", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const start = ui.indexOf("function isValidMacroHttpsUrl(value){");
  const end = ui.indexOf("function isValidMacroStepShape(step){", start);
  assert.ok(start >= 0 && end > start, "HTTPS validator source is present");
  const validate = runInNewContext(ui.slice(start, end) + "\nisValidMacroHttpsUrl", { URL });
  for (const url of ["https://example.com", "https://Example.com:443/path", "https://[2001:db8::1]:8443"]) {
    assert.equal(validate(url), true, "accepted safe URL " + url);
  }
  for (const url of ["http://example.com", "https://user@example.com", "https://-evil.com", "https://example.com:0", "https://example.com:70000", "https://example.com:0443", "https://%65xample.com", "https://éxample.com", "https://example.com\\\\@evil.test", "https://example.com/path\\\\evil", "https://example.com/a b", "https://example.com/line\\nfeed", "https://example.com/café"]) {
    assert.equal(validate(url), false, "rejected unsafe URL " + url);
  }
});

test("macro validation enforces the Windows runner cumulative wait limit", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /const totalWait=macro\.steps\.reduce/);
  assert.match(ui, /return totalWait<=30000/);
  assert.match(ui, /isValidMacroShape\(\{name,steps:macroDraft\}\)/);
  const native = await read("../../src-tauri/src/macros.rs");
  assert.match(native, /total_wait > 30_000/);
});

test("settings expose local change-history management without deleting restore backups", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /CHANGE HISTORY/);
  assert.match(ui, /id="clear-change-history-settings"/);
  assert.match(ui, /Clear local Windows change history\? This does not change Windows settings or remove restore backups/);
});

test("module descriptions match shipped diagnostics and do not advertise completed work as planned", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /traces up to 12 network hops/);
  assert.match(ui, /lists available Windows audio endpoint names/);
  assert.match(ui, /GPU utilization, temperatures and in-game FPS are not available yet/);
  assert.match(ui, /review up to 100 successful Windows setting changes/);
  assert.doesNotMatch(ui, /Route tracing is still being built/);
  assert.doesNotMatch(ui, /audio device checks are still being built/);
  assert.doesNotMatch(ui, /A full change history is still being built/);
});

test("Void AI uses only locally installed Ollama models and offers assistant and coding modes", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/void_ai.rs");
  const commands = await read("../../src-tauri/src/lib.rs");
  assert.match(ui, /invoke\("void_ai_models"\)/);
  assert.match(ui, /invoke\("void_ai_ask"/);
  assert.match(ui, /Void AI Coding Assistant/);
  assert.match(ui, /Local AI can use substantial RAM and CPU/);
  assert.match(native, /127\.0\.0\.1:11434/);
  assert.match(native, /\/api\/tags/);
  assert.match(native, /\/api\/generate/);
  assert.match(native, /contains\("cloud"\)/);
  assert.match(native, /Only local model URLs are accepted|local-only/i);
  assert.match(commands, /void_ai_models, void_ai_ask/);
});

test("successful Windows optimizer changes are recorded locally", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /lio-hub-change-history-v1/);
  assert.match(ui, /function recordChange\(label\)/);
  assert.match(ui, /recordChange\("Enabled Windows Game Mode"\)/);
  assert.match(ui, /recordChange\("Disabled Windows background capture"\)/);
  assert.match(ui, /recordChange\("Restored original Windows power plan"\)/);
  assert.match(ui, /id="clear-change-history"/);
});

test("reports and macro definitions are stored locally", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /lio-hub-reports-v1/);
  assert.match(ui, /lio-hub-macros-v1/);
  assert.match(ui, /slice\(0,30\)/);
});

test("saved diagnostic reports are validated before rendering local history", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /Number\.isFinite\(x\.created_at\)/);
  assert.match(ui, /Number\.isFinite\(x\.cpu_usage\)/);
  assert.match(ui, /x\.memory_total_gb<=0/);
  assert.match(ui, /x\.gpu_names\.length>8/);
  assert.match(ui, /x\.disks\.every/);
  assert.match(ui, /x\.top_processes\.every/);
  assert.match(ui, /x\.cpu_usage>100/);
  assert.match(ui, /x\.ping\.packet_loss_percent>100/);
});

test("offline app security policy has no remote connection origins", async () => {
  const config = JSON.parse(await read("../../src-tauri/tauri.conf.json"));
  const csp = config.app.security.csp;
  assert.match(csp, /connect-src ipc: http:\/\/ipc\.localhost/);
  assert.doesNotMatch(csp, /https?:\/\/(?!ipc\.localhost)/);
  const native = await read("../../src-tauri/src/lib.rs");
  assert.doesNotMatch(native, /open_lio_link|pub mod links/);
});

test("Game Library exposes reversible per-game Windows GPU preferences", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/game_graphics.rs");
  const commands = await read("../../src-tauri/src/lib.rs");
  assert.match(ui, /invoke\("game_gpu_pick_executable"/);
  assert.match(ui, /Choose game executable/);
  assert.match(ui, /lio-hub-game-executables-v1/);
  assert.match(ui, /invoke\("game_gpu_status"/);
  assert.match(ui, /invoke\("game_gpu_status",\{executable,installDirectory\}\)/);
  assert.match(ui, /invoke\("game_gpu_high_performance",\{executable,installDirectory\}\)/);
  assert.match(ui, /invoke\("game_gpu_restore",\{executable,installDirectory\}\)/);
  assert.match(ui, /invoke\("game_gpu_high_performance"/);
  assert.match(ui, /invoke\("game_gpu_restore"/);
  assert.match(ui, /Use high-performance GPU/);
  assert.match(ui, /Restore the original GPU preference before changing this game/);
  assert.match(ui, /status\?\.backed_up\?"disabled"/);
  assert.match(ui, /Restore original/);
  assert.match(ui, /window\.confirm\(.*high-performance GPU/s);
  assert.match(native, /UserGpuPreferences/);
  assert.match(native, /GpuPreference=2;/);
  assert.match(native, /fn validate_executable_path/);
  assert.match(native, /pub fn validate_game_executable/);
  assert.match(native, /fn validate_backup/);
  assert.match(native, /The previous setting was restored/);
  assert.match(commands, /game_gpu_pick_executable/);
  assert.match(commands, /game_gpu_high_performance/);
  assert.match(commands, /game_gpu_restore/);
});


test("dashboard shows detected Windows version and physical CPU core count", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /OPERATING SYSTEM/);
  assert.match(ui, /a\.os_name,a\.os_version/);
  assert.match(ui, /PHYSICAL CORES/);
  assert.match(ui, /a\.cores_physical\?\?"Unknown"/);
});


test("Live Monitor calculates RAM and disk utilization from detected capacity", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const start = ui.indexOf("function monitorContent(){");
  const end = ui.indexOf("function monitorPage(){", start);
  assert.ok(start >= 0 && end > start, "monitor renderer is present");
  const source = ui.slice(start, end);
  assert.match(source, /a\.memory_used_gb\/a\.memory_total_gb\*100/);
  assert.match(source, /memoryPercent\.toFixed\(1\)/);
  assert.match(source, /d\.total_gb-d\.free_gb/);
  assert.match(source, /usedPercent\.toFixed\(1\)/);
  assert.match(source, /Math\.min\(100,Math\.max\(0,/);
  assert.match(source, /GPU utilization, frame rate and temperatures are not yet available/);
});


test("local reports preserve operating system and CPU core details while accepting older snapshots", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /os_name:analysis\.os_name/);
  assert.match(ui, /os_version:analysis\.os_version/);
  assert.match(ui, /cores_physical:analysis\.cores_physical/);
  assert.match(ui, /cores_logical:analysis\.cores_logical/);
  assert.match(ui, /x\.cores_logical!==undefined/);
  assert.match(ui, /x\.os_version!==undefined/);
  assert.match(ui, /physical \/ \$\{r\.cores_logical\?\?"\?"\} logical cores/);
});

test("saved reports expose storage and top-process details without injecting raw names", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const start = ui.indexOf("function reportsPage(){");
  const end = ui.indexOf("function saveCurrentReport(){", start);
  assert.ok(start >= 0 && end > start);
  const source = ui.slice(start, end);
  assert.match(source, /d\.total_gb-d\.free_gb/);
  assert.match(source, /p\.cpu\.toFixed\(1\)/);
  assert.match(source, /p\.memory_mb/);
  assert.match(source, /esc\(d\.mount\)/);
  assert.match(source, /esc\(p\.name\)/);
  assert.match(source, /<details class="report-details">/);
});

test("optimizer modules expose working controls and automatically scan on entry", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /\["optimizer","Game Optimizer".*"READY"\]/);
  assert.match(ui, /\["fps","FPS Optimizer".*"READY"\]/);
  assert.match(ui, /\["streaming","Streaming Center".*"READY"\]/);
  assert.match(ui, /\["monitor","Live Monitor".*"READY"\]/);
  assert.match(ui, /if\(current==="optimizer"\)\{scanGameMode\(\);scanCapture\(\);\}/);
  assert.match(ui, /current==="fps"\)\{if\(powerPlans===null\)scanPowerPlans\(\);if\(fpsAnalysis===null\)scanFpsPc\(\);\}/);
  assert.match(ui, /current==="streaming"&&streamStatus===null\)scanObs\(\)/);
  assert.match(ui, /current==="monitor"&&!monitorTimer\)startLiveMonitor\(\)/);
  assert.match(ui, /<progress max="100" value="\$\{cpuPercent\}"><\/progress>/);
  assert.match(ui, /<progress max="100" value="\$\{memoryPercent\}"><\/progress>/);
  assert.match(ui, /short local test recording before going live/);
  assert.match(ui, /Balanced for everyday use/);
});


test("Live Monitor gives cautious CPU, RAM and low-storage guidance without killing processes or deleting files", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const start = ui.indexOf("function monitorContent(){");
  const end = ui.indexOf("function monitorPage(){", start);
  const source = ui.slice(start, end);
  assert.match(source, /cpuPercent>=85/);
  assert.match(source, /memoryPercent>=85/);
  assert.match(source, /d\.free_gb<10/);
  assert.match(source, /close apps you recognize/);
  assert.match(source, /will not delete your files automatically/);
  assert.match(source, /These are simple thresholds, not a diagnosis/);
});


test("Downloads Center opens only the approved official software sources", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/lib.rs");
  for (const id of ["nvidia-drivers", "amd-drivers", "intel-downloads", "intel-dsa", "obs-download", "windows-drivers", "hp-drivers", "dell-drivers", "lenovo-drivers", "asus-drivers", "acer-drivers", "msi-drivers", "ollama-download"]) {
    assert.ok(ui.includes(id), "missing download resource " + id);
    assert.ok(native.includes('"'+id+'"'), "native allowlist missing " + id);
  }
  assert.match(ui, /function downloadsPage\(\)/);
  assert.match(ui, /open_download_resource/);
  assert.match(native, /fn official_download_url/);
  assert.match(native, /official-source list/);
  assert.match(native, /open_download_resource/);
  assert.match(native, /official_download_url\("https:\/\/evil\.example"\)\.is_err\(\)/);
});


test("Void AI receives a bounded local PC snapshot without replacing the user's prompt", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /function voidAiPcContext\(\)/);
  assert.match(ui, /LOCAL LIO HUB CONTEXT \(read-only snapshots; may be incomplete\)/);
  assert.match(ui, /GPU adapters:/);
  assert.match(ui, /CPU load at last scan/);
  assert.match(ui, /utf8ByteLength\(prompt\)>12000/);
  assert.match(ui, /voidPrompt=userPrompt/);
  assert.match(ui, /optional read-only PC snapshot/);
});


test("Network & Ping detects physical adapters and displays driver details", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/network.rs");
  const commands = await read("../../src-tauri/src/lib.rs");
  assert.match(ui, /invoke\("network_adapters"\)/);
  assert.match(ui, /id="scan-adapters"/);
  assert.match(ui, /Driver:/);
  assert.match(ui, /Link speed:/);
  assert.match(native, /Get-CimInstance -ClassName Win32_NetworkAdapter/);
  assert.match(native, /DriverVersion/);
  assert.match(native, /DriverDate/);
  assert.match(commands, /network_adapters/);
});

test("FPS Optimizer changes one reversible setting at a time", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const start = ui.indexOf("async function applyFpsBoost(){");
  const end = ui.indexOf("\\nasync function scanFpsPc(){", start);
  const handler = ui.slice(start, end);
  assert.match(ui, /id="apply-fps-boost"/);
  assert.match(ui, /async function applyFpsBoost\\(\\)/);
  assert.match(ui, /Enable Game Mode/);
  assert.match(handler, /invoke\\("game_mode_enable"\\)/);
  assert.doesNotMatch(handler, /capture_disable|power_plan_apply|power_plans/);
  assert.match(handler, /recordChange\\("Enabled Windows Game Mode"\\)/);
  assert.match(ui, /Those remain separate controls so you can test each change individually/);
});

test("FPS Optimizer includes a hardware scan and cautious actionable recommendations", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /function fpsRecommendations\(\)/);
  assert.match(ui, /id="scan-fps-pc"/);
  assert.match(ui, /invoke\("pc_analysis"\)/);
  assert.match(ui, /This short system sample does not prove the game is CPU-limited/);
  assert.match(ui, /GPU load, temperature and in-game FPS are not measured here/);
  assert.match(ui, /Top background processes/);
});

test("Streaming Center checks recording storage and links to official OBS download", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /Recording storage/);
  assert.match(ui, /streamAnalysis\.disks/);
  assert.match(ui, /id="open-obs-download"/);
  assert.match(ui, /openDownloadResource\("obs-download"\)/);
  assert.match(ui, /Select the recording location inside OBS/);
  assert.match(ui, /does not test microphone audio/);
});

test("Void AI can use available game, ping, DNS, route, optimizer and streaming context", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  assert.match(ui, /Detected games:/);
  assert.match(ui, /Latest ping test:/);
  assert.match(ui, /Latest DNS lookup:/);
  assert.match(ui, /Latest route trace:/);
  assert.match(ui, /Windows Game Mode:/);
  assert.match(ui, /Windows power plan:/);
  assert.match(ui, /OBS:/);
  assert.match(ui, /void-prompt-shortcut/);
  assert.match(ui, /Troubleshoot ping/);
  assert.match(ui, /Optimize Fortnite/);
  assert.match(ui, /Treat all readings as snapshots/);
});

test("Void AI explains local Ollama setup and opens its official installer page", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/lib.rs");
  assert.match(ui, /Set up Void AI/);
  assert.match(ui, /id="open-ollama-download"/);
  assert.match(ui, /openDownloadResource\("ollama-download"\)/);
  assert.match(native, /"ollama-download" => Ok\("https:\/\/ollama\.com\/download"\)/);
});

test("Downloads Center recommends the detected PC maker without guessing a driver", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const analyzer = await read("../../src-tauri/src/analyzer.rs");
  assert.match(analyzer, /system_manufacturer/);
  assert.match(analyzer, /system_model/);
  assert.match(analyzer, /Win32_ComputerSystem/);
  assert.match(ui, /function detectedOemDownloadId\(\)/);
  assert.match(ui, /Open matching manufacturer support/);
  assert.match(ui, /Choose the PC manufacturer below and confirm the exact model/);
  assert.match(ui, /PC MODEL/);
});

test("Streaming Center can explicitly launch OBS from a verified standard install path", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/analyzer.rs");
  const lib = await read("../../src-tauri/src/lib.rs");
  assert.match(ui, /id="launch-obs"/);
  assert.match(ui, /addEventListener\("click",launchObs\)/);
  assert.match(native, /fn obs_executable_candidates/);
  assert.match(native, /canonicalize\(\)/);
  assert.match(native, /Command::new\(&executable\)/);
  assert.match(lib, /async fn launch_obs\(\)/);
  assert.match(lib, /launch_obs, streaming_status/);
});

test("Live Monitor opens Windows Task Manager through a fixed System32 path", async () => {
  const ui = await read("../../ui/js/rebuild.js");
  const native = await read("../../src-tauri/src/analyzer.rs");
  const lib = await read("../../src-tauri/src/lib.rs");
  assert.match(ui, /id="open-task-manager"/);
  assert.match(ui, /addEventListener\("click",launchTaskManager\)/);
  assert.match(ui, /invoke\("launch_task_manager"\)/);
  assert.match(native, /fn task_manager_executable_path/);
  assert.match(native, /System32.*Taskmgr\.exe/);
  assert.match(native, /canonicalize\(\)/);
  assert.match(lib, /async fn launch_task_manager\(\)/);
  assert.match(lib, /launch_task_manager, launch_obs/);
});
