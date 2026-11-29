/* =========================================================
   LIO TWEAKS — Lio PS5 Optimizer: Quick PS5 Checklist tab
   Builds a personalized PS5 settings checklist with exact menu paths.
   Nothing is changed automatically — players follow the steps on their PS5.
   ========================================================= */
(function (LT) {
  const { $, $$, esc } = LT;
  const FIELDS = ["psDisplay", "psHdr", "psGame", "psGoal", "psNet", "psPad", "psAudio"];
  const STORE_KEY = "lt_ps5_checklist";
  let lastKey = "";

  const read = () => Object.fromEntries(FIELDS.map(id => [id.replace(/^ps/, "").toLowerCase(), $("#" + id).value]));

  const GAME_TIPS = {
    fortnite: {
      name: "Fortnite",
      items: [
        ["Turn on 120 FPS Mode", "Fortnite › Settings › Video › 120 FPS Mode: On (only if your display is 120Hz)."],
        ["Turn off Motion Blur", "Fortnite › Settings › Video › Motion Blur: Off."],
        ["Use Builder Pro", "Settings › Controller Options › Controller Layout: Builder Pro (or Combat Pro for Zero Build)."],
        ["Visualize Sound Effects", "Settings › Audio › Visualize Sound Effects: On — shows footsteps and gunfire on screen."],
        ["Tune sensitivity", "Use the Lio Tweaks Controller Lab for starting look/aim/build/edit values."]
      ]
    },
    cod: {
      name: "Call of Duty",
      items: [
        ["Prefer frame rate", "In Graphics, choose the performance / higher frame rate option and turn on 120Hz if offered."],
        ["Raise field of view", "Graphics › Field of View: wider than default, as long as targets stay clear."],
        ["Turn off motion blur", "Graphics › World and Weapon Motion Blur: Off."],
        ["Lower trigger resistance", "If the game offers trigger effect options, set them to Off for faster shots."]
      ]
    },
    apex: {
      name: "Apex Legends",
      items: [
        ["Choose Performance mode", "Settings › Video › choose the higher frame rate (120Hz) mode if your display supports it."],
        ["Field of view", "Settings › Video › Field of View: raise it gradually (higher shows more)."],
        ["ALC controls", "Settings › Controller › Advanced Look Controls let you fine-tune turning speed."]
      ]
    },
    valorant: {
      name: "Valorant",
      items: [
        ["Performance mode", "Valorant on PS5 offers a higher frame rate mode on 120Hz displays — turn it on."],
        ["Lower sensitivity for precision", "Valorant rewards precise aim; start lower and raise slowly."]
      ]
    },
    minecraft: {
      name: "Minecraft",
      items: [
        ["Render distance", "Settings › Video › Render Distance: lower it if the game stutters in busy worlds."],
        ["Turn off fancy extras", "Disable Beautiful Skies and Fancy Leaves for smoother play."]
      ]
    },
    roblox: {
      name: "Roblox",
      items: [
        ["Graphics quality", "In the Roblox menu, set Graphics Mode to Manual and lower the quality bar if games stutter."],
        ["Close background apps", "Close other apps on the PS5 before playing busy Roblox games."]
      ]
    },
    other: { name: "Other games", items: [["Check each game's settings", "Look for a Performance / Frame Rate mode, turn off motion blur, and turn on 120Hz if offered."]] }
  };

  function plan(s) {
    const sections = [];
    const is120 = s.display === "tv120" || s.display === "monitor";

    // Display
    const display = [
      ["Resolution: Automatic", "Settings › Screen and Video › Video Output › Resolution: Automatic."],
      ["4K Video Transfer Rate: Automatic", "Settings › Screen and Video › Video Output › 4K Video Transfer Rate: Automatic (try −1 or −2 only if the screen flickers)."]
    ];
    if (is120) {
      display.push(["120Hz Output: Automatic", "Settings › Screen and Video › Video Output › 120Hz Output: Automatic."]);
      display.push(["VRR: Automatic", "Settings › Screen and Video › Video Output › VRR: Automatic — smooths frame-rate dips on supported displays."]);
      display.push(["Use the right HDMI port", "Plug into your TV's HDMI 2.1 / 120Hz port with the HDMI cable that came with your PS5."]);
    } else {
      display.push(["Your display is 60Hz", "120 FPS modes won't help on a 60Hz screen — choose each game's most stable mode instead. A 120Hz TV or monitor is the biggest upgrade for smoothness."]);
    }
    if (s.hdr === "yes") display.push(["Adjust HDR", "Settings › Screen and Video › Video Output › Adjust HDR — follow the 3 screens so bright and dark areas look right."]);
    display.push(["TV Game Mode", "On your TV, turn on Game Mode (or 'Auto Low Latency Mode') — it usually reduces the TV's own input delay."]);
    sections.push(["📺 Display & video", display]);

    // Game presets
    sections.push(["🎮 Game presets", [
      [s.goal === "visuals" ? "Prefer Resolution Mode" : "Prefer Performance Mode",
        `Settings › Saved Data and Game/App Settings › Game Presets › Performance Mode or Resolution Mode: ${s.goal === "visuals" ? "Resolution Mode" : "Performance Mode"}. Supported games start in this mode automatically.`]
    ]]);

    // Controller
    const pad = [
      ["Trigger Effect Intensity", `Settings › Accessories › Controllers › Trigger Effect Intensity: ${s.goal === "competitive" ? "Off — no extra trigger resistance" : "Weak or Medium"}.`],
      ["Vibration Intensity", `Settings › Accessories › Controllers › Vibration Intensity: ${s.goal === "competitive" ? "Weak or Off" : "Medium"}.`]
    ];
    if (s.goal === "competitive") pad.push(["Wired controller (optional)", "Settings › Accessories › Controllers › Communication Method: Use USB Cable — connect with a USB-C cable for a direct connection."]);
    if (s.pad === "edge") {
      pad.push(["DualSense Edge profiles", "Settings › Accessories › Controllers (Custom) to set stick curves, deadzones and back-button assignments, then save a profile per game."]);
      pad.push(["Back buttons", "Map jump and your most-used action to the back buttons so your right thumb stays on the aim stick."]);
    } else {
      pad.push(["Remap if needed", "Settings › Accessibility › Controllers › Custom Button Assignments lets you swap buttons system-wide."]);
    }
    pad.push(["Check stick drift", "If the camera moves on its own, raise the in-game deadzone slightly or get the controller repaired."]);
    sections.push(["🕹️ Controller", pad]);

    // Audio
    const audio = s.audio === "headset"
      ? [["Enable 3D Audio", "Settings › Sound › Audio Output › Enable 3D Audio for Headphones: On."],
         ["Adjust 3D Audio Profile", "Settings › Sound › Audio Output › Adjust 3D Audio Profile — pick the profile that sounds most like it's above you."],
         ["Mic level", "Settings › Sound › Microphone › Adjust Microphone Level so teammates hear you clearly."]]
      : [["Enable 3D Audio for TV", "Settings › Sound › Audio Output › Enable 3D Audio for TV Speakers (if available) and run Measure Room Acoustics."],
         ["Consider a headset", "A wired headset plugged into the controller gives much clearer footstep direction than TV speakers."]];
    sections.push(["🎧 Audio", audio]);

    // Network
    const net = s.net === "wired"
      ? [["Test your connection", "Settings › Network › Connection Status › Test Internet Connection — check speed and NAT type (Type 2 is ideal)."]]
      : [["Switch to a cable if you can", "Ethernet is often the biggest fix for lag spikes. If you must use Wi-Fi, keep the PS5 close to the router."],
         ["Test your connection", "Settings › Network › Connection Status › Test Internet Connection — check speed and NAT type (Type 2 is ideal)."]];
    net.push(["Fix NAT Type 3", "If it shows NAT Type 3, turn on UPnP in your router settings."]);
    net.push(["Pause other downloads", "Stop big downloads and 4K streaming on other devices while playing."]);
    sections.push(["📶 Network", net]);

    // System & storage
    sections.push(["⚙️ System & storage", [
      ["Update in Rest Mode", "Settings › System › Power Saving › Features Available in Rest Mode › Stay Connected to the Internet: On — updates install while you're away."],
      ["Keep system software updated", "Settings › System › System Software › System Software Update and Settings."],
      ["Keep free space", "Settings › Storage — leave room for updates; move or delete games you don't play."],
      ["Keep it cool", "Leave space around the vents and dust them every few months."]
    ]]);

    // Game
    const g = GAME_TIPS[s.game] || GAME_TIPS.other;
    sections.push([`🏆 ${g.name} settings`, g.items.filter(([t]) => is120 || !/120/.test(t))]);
    return sections;
  }

  function loadChecks(key) { try { return JSON.parse(localStorage.getItem(STORE_KEY) || "{}")[key] || []; } catch (e) { return []; } }
  function saveChecks(key, list) {
    try { const all = JSON.parse(localStorage.getItem(STORE_KEY) || "{}"); all[key] = list; localStorage.setItem(STORE_KEY, JSON.stringify(all)); } catch (e) { /* ignore */ }
  }

  function render(s) {
    const sections = plan(s);
    lastKey = FIELDS.map(id => $("#" + id).value).join("|");
    const done = new Set(loadChecks(lastKey));
    let n = 0;
    const total = sections.reduce((t, [, items]) => t + items.length, 0);
    $("#psResults").innerHTML =
      `<div class="result-block"><h4>Your PS5 checklist</h4>
        <p style="margin:0 0 8px">Follow these on your PS5 and tick them off as you go. <span class="muted small">(Progress is saved on this device.)</span></p>
        <div class="ps-progress"><div class="ps-bar" id="psBar"></div></div><p class="small muted" id="psCount" style="margin:6px 0 0"></p>
        <div class="btn-row"><button type="button" class="btn small ghost" id="psCopy">Copy checklist</button><button type="button" class="btn small ghost" id="psReset">Clear ticks</button></div></div>` +
      sections.map(([title, items]) => `<div class="result-block"><h4>${esc(title)}</h4><ul class="ps-list">` +
        items.map(([t, d]) => { const id = "c" + (n++); return `<li><label class="ps-item"><input type="checkbox" data-id="${id}" ${done.has(id) ? "checked" : ""}>
          <span><b>${esc(t)}</b><br><span class="muted">${esc(d)}</span></span></label></li>`; }).join("") + "</ul></div>").join("") +
      `<p class="disclaimer">Menu names can change with PS5 system updates. These settings don't guarantee a specific frame rate — they help each game run at its best on your setup. Lio Tweaks download packs are for Windows PCs only.</p>`;

    const update = () => {
      const checked = $$("#psResults input[type=checkbox]:checked").map(c => c.dataset.id);
      saveChecks(lastKey, checked);
      $("#psBar").style.width = Math.round(checked.length / total * 100) + "%";
      $("#psCount").textContent = `${checked.length} of ${total} done${checked.length === total ? " — checklist complete." : ""}`;
    };
    $$("#psResults input[type=checkbox]").forEach(c => c.addEventListener("change", update));
    $("#psReset").onclick = () => { $$("#psResults input[type=checkbox]").forEach(c => c.checked = false); update(); };
    $("#psCopy").onclick = async () => {
      const text = "LIO TWEAKS — PS5 CHECKLIST\n\n" + sections.map(([title, items]) => title + "\n" + items.map(([t, d]) => `[ ] ${t}: ${d}`).join("\n")).join("\n\n");
      try { await navigator.clipboard.writeText(text); LT.toast("Checklist copied — paste it into your notes."); }
      catch (e) { LT.toast("Couldn't copy on this device.", "err"); }
    };
    update();
  }

  document.addEventListener("DOMContentLoaded", () => {
    $("#psForm").addEventListener("submit", (e) => {
      e.preventDefault();
      render(read());
      LT.msg("#psMsg", "Checklist ready.", "ok");
      if (window.innerWidth < 900) $("#psResults").scrollIntoView({ behavior: "smooth" });
    });
  });

  // The #/ps5 page itself is run by ps5-optimizer.js (this checklist is its "Quick Checklist" tab).
  LT.ps5Plan = plan;   // exposed for testing
})(window.LT);
