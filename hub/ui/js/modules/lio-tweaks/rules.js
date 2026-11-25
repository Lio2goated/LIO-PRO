// FPS recommendations from the basic PC analysis. Pure functions (no screen code), so they
// can be tested directly. Recommendations are honest: they explain what was measured and what
// to do, and never promise a specific FPS gain.

const pct = (a, b) => (b > 0 ? Math.round((a / b) * 100) : 0);

/**
 * @param {object} a  result of pc_analysis
 * @param {string} os windows | macos | ...
 * @returns {{id:string, level:"bad"|"warn"|"ok"|"info", title:string, text:string, windowsOnly?:boolean, action?:{kind:string,label:string,target?:string}}[]}
 */
export function basicRecommendations(a, os) {
  const out = [];
  const add = (r) => out.push(r);
  if (!a) return out;

  // Memory size
  if (a.memory_total_gb < 7.5) add({ id: "ram-size", level: "bad", title: `${a.memory_total_gb} GB of memory`, text: "Fortnite and most current games need at least 8 GB; 16 GB is recommended. Close other apps while playing. Adding memory is the most effective upgrade for this PC." });
  else if (a.memory_total_gb < 15) add({ id: "ram-size", level: "warn", title: `${a.memory_total_gb} GB of memory`, text: "Enough to play, but browsers, Discord and launchers can use a lot of it. Close what you don't need while gaming. 16 GB is recommended." });
  else add({ id: "ram-size", level: "ok", title: `${a.memory_total_gb} GB of memory`, text: "Plenty for gaming." });

  // Memory in use right now
  const used = pct(a.memory_used_gb, a.memory_total_gb);
  if (used >= 85) add({ id: "ram-use", level: "warn", title: `${used}% of memory in use`, text: "Your PC is almost out of free memory, which causes stutter. Close apps you aren't using (browser tabs use a lot)." });

  // CPU busy while idle
  if (a.cpu_usage >= 50) {
    const top = (a.top_processes || []).filter((p) => p.cpu >= 5).slice(0, 3).map((p) => `${p.name} (${Math.round(p.cpu)}%)`);
    add({ id: "cpu-busy", level: "warn", title: `Processor ${Math.round(a.cpu_usage)}% busy before a game is even running`, text: `Something in the background is using your processor${top.length ? `: ${top.join(", ")}` : ""}. Close it or let it finish before you play.` });
  } else add({ id: "cpu-busy", level: "ok", title: `Processor ${Math.round(a.cpu_usage)}% busy`, text: "Nothing heavy is running in the background." });

  // Few cores
  if (a.cores_logical < 4) add({ id: "cpu-cores", level: "warn", title: `${a.cores_logical} processor threads`, text: "Modern games run best with 4 or more. Lower in-game settings that use the processor most (view distance, number of players shown)." });

  // Storage
  const sys = (a.disks || []).find((d) => d.system) || (a.disks || [])[0];
  if (sys) {
    const freePct = pct(sys.free_gb, sys.total_gb);
    if (sys.free_gb < 20 || freePct < 10) add({ id: "disk", level: "warn", title: `Only ${sys.free_gb} GB free on ${sys.mount}`, text: "Games need free space for updates and shader files; a nearly full drive also slows Windows down. Remove games and files you no longer use. " + (os === "windows" ? "Windows' own Storage settings (Settings > System > Storage) can clean temporary files safely." : "") });
    else add({ id: "disk", level: "ok", title: `${sys.free_gb} GB free on ${sys.mount}`, text: "Enough space for game updates." });
  }

  // Long uptime
  if (a.uptime_hours >= 24 * 7) add({ id: "uptime", level: "info", title: `Running for ${Math.round(a.uptime_hours / 24)} days without a restart`, text: "A restart clears memory leaks and finishes pending updates. Restart before a long gaming session." });

  // Windows-only next step
  if (os === "windows") add({ id: "optimizer", level: "info", windowsOnly: true, title: "Check Windows' game settings", text: "Refresh rate, power mode, Game Mode, background recording and Fortnite's own settings are checked by the Lio Tweaks Optimizer (full Windows check).", action: { kind: "tab", label: "Open the Optimizer", target: "optimizer" } });
  return out;
}

/** Turns the engine's full Windows check (health + FPS items) into the same shape. */
export function fullRecommendations(r) {
  const out = [];
  for (const h of r?.health || []) {
    if (h.status === "warn") out.push({ id: `health-${h.key}`, level: "warn", title: `${h.label}: ${h.value}`, text: h.note || "", windowsOnly: true });
  }
  for (const f of r?.fps || []) {
    const level = f.level === "warn" ? "warn" : f.level === "ok" ? "ok" : "info";
    out.push({ id: `fps-${out.length}`, level, title: f.area || "FPS check", text: f.text || "", windowsOnly: true });
  }
  return out;
}

export const LEVEL_ORDER = { bad: 0, warn: 1, info: 2, ok: 3 };
export const sortRecommendations = (list) => list.slice().sort((x, y) => LEVEL_ORDER[x.level] - LEVEL_ORDER[y.level]);
