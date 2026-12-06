# Builds public/void-products.json (display-only Void store catalog). Change lists mirror the tested engine (97c67f0).
# Run: python3 tools/make_void_catalog.py
import json
C = {  # every change the tested engine (lio-hub-rebuild 97c67f0) really makes; wording from its built-in explanations
 "refresh-rate": ("Monitor refresh rate (check only)", "Nothing. It checks whether each monitor runs at the highest refresh rate it supports and shows you how to change it yourself. It never changes your display.", "Read only. You change it in Settings > System > Display > Advanced display.", False, "check"),
 "power-plan": ("High-performance power mode", "Switches Windows to a high-performance power plan, or the Best performance power mode on laptops.", "Windows power settings.", False, "undo"),
 "fortnite-gpu": ("Fortnite uses your strongest graphics card", "Tells Windows to run Fortnite on your strongest graphics card. This matters on PCs with two graphics chips.", "Settings > System > Display > Graphics, for Fortnite only.", False, "undo"),
 "fortnite-settings": ("Fortnite performance settings", "Changes Fortnite's own video settings: V-Sync off, motion blur off, frame cap set to your screen's rate, and lighter effects depending on the preset. It never lowers your frame cap.", "Fortnite's settings file (the same settings as its menu), only while Fortnite is closed. A copy of the file is kept first.", False, "undo"),
 "windowed-opt": ("Optimizations for windowed and borderless games", "Turns on Windows optimizations for windowed and borderless games.", "Windows graphics settings (your account).", False, "undo"),
 "game-dvr": ("Background game recording off", "Stops Xbox Game Bar recording gameplay in the background. Game Bar clips stop working until you undo it.", "Windows gaming settings (your account).", False, "undo"),
 "game-mode": ("Game Mode on", "Turns on Windows Game Mode, which gives your game priority and pauses some background work.", "Settings > Gaming > Game Mode.", False, "undo"),
 "gpu-scheduling": ("Hardware-accelerated GPU scheduling", "Turns on hardware-accelerated GPU scheduling on supported graphics cards (Windows 10 version 2004 or newer).", "Windows graphics settings.", True, "undo"),
 "visual-effects": ("Snappier Windows (fewer animations)", "Reduces window animations and transparency so Windows feels snappier. Windows looks a little plainer.", "Windows appearance settings (your account).", False, "undo"),
 "windows-tips": ("Windows tips and suggestion pop-ups off", "Turns off Windows tips, suggestions and \"finish setting up\" pop-ups.", "Windows notification settings (your account).", False, "undo"),
 "temp-clean": ("App cleanup (its own old files only)", "Deletes the app's own old log files. It never touches your files, Windows Temp folders or any backup.", "The app's own folder only (C:\\ProgramData\\LioTweaks).", False, "none"),
 "usb-suspend": ("USB devices stay awake", "Stops Windows putting USB devices (mouse, keyboard, controller) to sleep to save power.", "Power plan setting.", False, "undo"),
 "mouse-accel": ("Mouse acceleration off", "Turns off \"Enhance pointer precision\" so the cursor moves the same distance for the same hand movement.", "Settings > Bluetooth & devices > Mouse (your account).", False, "undo"),
 "keyboard-repeat": ("Fastest keyboard repeat", "Sets the shortest delay and fastest speed for held keys.", "Control Panel > Keyboard (your account).", False, "undo"),
 "accessibility-popups": ("Sticky Keys pop-ups off", "Stops the Sticky Keys and Filter Keys pop-up when you press Shift five times. If you use Sticky Keys, it stays on.", "Accessibility settings (your account).", False, "undo"),
 "nic-power": ("Network adapter power saving off", "Stops Windows turning off your network adapter to save power.", "Device Manager > network adapter > Power Management.", True, "undo"),
 "delivery-optimization": ("Windows Update background uploading off", "Stops Windows Update uploading updates to other PCs over your connection. Windows still downloads and installs every update.", "Windows Update delivery settings.", False, "undo"),
 "network-throttling": ("Multimedia network throttling off", "Turns off a Windows limit on network traffic while media plays.", "Windows multimedia settings.", True, "undo"),
 "flush-dns": ("DNS cache flush", "Clears Windows' saved list of website addresses so it looks them up fresh.", "Windows DNS cache.", False, "none-needed"),
 "dns-cloudflare": ("Cloudflare DNS (optional, off unless you choose it)", "Uses Cloudflare DNS (1.1.1.1) to look up website and game server addresses instead of your internet provider. It doesn't change ping to game servers. Some school or work networks need their own DNS.", "Network adapter DNS settings.", False, "undo"),
}
PACK = {
 "fps": ["refresh-rate", "power-plan", "fortnite-gpu", "fortnite-settings", "windowed-opt", "game-dvr", "game-mode", "gpu-scheduling", "visual-effects", "windows-tips", "temp-clean"],
 "input": ["refresh-rate", "windowed-opt", "game-dvr", "game-mode", "usb-suspend", "mouse-accel", "keyboard-repeat", "accessibility-popups"],
 "network": ["nic-power", "delivery-optimization", "network-throttling", "flush-dns", "dns-cloudflare"],
}
ALL = list(dict.fromkeys(PACK["fps"] + PACK["input"] + PACK["network"]))
def changes(ids): return [{"id": i, "name": C[i][0], "what": C[i][1], "where": C[i][2], "restart": C[i][3], "undo": C[i][4]} for i in ids]

COMPAT_ENGINE = [
  "Windows 10 or Windows 11 PC (uses Windows PowerShell 5.1, which is built in)",
  "Administrator permission. On a family or school PC, someone with the administrator password can approve the prompt, and the app then changes your own account",
  "Desktops and laptops. On laptops, high-performance power mode means more heat, fan noise and shorter battery life",
  "Not for Mac, Linux, PlayStation, Xbox or phones",
]
INSTALL_ENGINE = [
  "Sign in with the account you bought with, open Downloads and download the zip file.",
  "Right-click the zip and choose Extract All. Don't run anything from inside the zip.",
  "Open the extracted folder and double-click the launcher (.bat file). Click Yes when Windows asks for permission.",
  "Click the scan button. Click any change to read what it does, where it changes Windows, the risk, and whether a restart is needed.",
  "Apply the changes you want, or pick a preset. The app checks each change after applying it and shows the result.",
  "Restart if the app asks you to. A few changes only take full effect after a restart.",
]
BACKUP_ENGINE = [
  "Before changing anything, the app saves the current value of every setting it will touch. If that backup can't be saved, nothing is changed.",
  "Backups are kept in C:\\ProgramData\\LioTweaks. The folder keeps its earlier name so backups made by older versions still work.",
  "A Windows restore point is created first when System Restore is turned on.",
  "Fortnite's settings file is copied before it is changed.",
  "If a backup is ever damaged or unreadable, the app stops and keeps it. It never replaces it with an empty one.",
]
UNDO_ENGINE = [
  "Undo any single change from its row, or click Undo All to put everything back.",
  "Undo works later too: close the app, reopen it days or months later, and Undo All still restores your saved values.",
  "Each undo is checked, and the result is shown as Restored or Failed with a reason. Nothing is reported as restored unless it was.",
  "If you ever need it, the Windows restore point is a second way back.",
  "Monitor refresh rate is never changed, so there is nothing to undo. An old refresh-rate record from an earlier version shows the steps to set it yourself, and is only cleared after you confirm.",
]
NEVER = ["Antivirus and Windows Defender", "Firewall", "Windows Update security updates", "User Account Control (UAC)", "Anti-cheat software", "Game program files (only Fortnite's settings file, with a copy kept)", "Your display resolution and refresh rate", "BIOS or firmware"]

def engine_product(**k):
    k.setdefault("compatibility", COMPAT_ENGINE); k.setdefault("install", INSTALL_ENGINE)
    k.setdefault("backups", BACKUP_ENGINE); k.setdefault("undo", UNDO_ENGINE); k.setdefault("neverTouched", NEVER)
    k.setdefault("status", "in-testing"); return k

PLANNED_NOTE = "This product is in development. The list below is the planned scope, not a finished download. Each change will be written, made reversible and tested on real Windows 10 and 11 PCs before it is listed as a real change, and the list may change."
products = [
 engine_product(slug="ultimate-bundle", name="Ultimate Bundle", category="bundle", featured=True,
   price=79.99, priceStatus="verified", priceType="one-time",
   tagline="Every Void PC pack released when you buy, in one purchase.",
   summary="The Ultimate Bundle gives you each released Void PC product as its own download: Void Optimizer, FPS Boost, Zero Delay and Ping Reducer. You can run them one at a time, and every change keeps a backup and can be undone. It includes the products that are released and listed here on the day you buy. Products released later are not added to the bundle automatically; Void Pro includes every product while you are a member.",
   includes=["void-optimizer", "fps-boost", "zero-delay", "ping-reducer"],
   files=["One zip per included product (Void Optimizer, FPS Boost, Zero Delay, Ping Reducer)", "Each zip: the launcher (.bat), the app scripts (.ps1, readable in Notepad), a read-me and a safety file"],
   changes=changes(ALL), extra=["Everything in Void Optimizer, including the read-only PC check and presets"]),
 engine_product(slug="void-optimizer", name="Void Optimizer", category="app",
   price=49.99, priceStatus="verified", priceType="one-time",
   tagline="The whole PC optimized from one app: scan, apply, verify, undo.",
   summary="Void Optimizer is one Windows app with every Void PC change in it. It scans your PC, recommends changes, lets you read each one before applying, applies your choice or a preset, checks every change, and keeps a backup so you can undo one change or all of them. It also includes a read-only PC check that reports likely bottlenecks without changing anything.",
   files=["Void Optimizer zip: the launcher (.bat), the app scripts (.ps1, readable in Notepad), a read-me and a safety file"],
   changes=changes(ALL),
   extra=["Read-only PC check: driver age, memory, disk space, Wi-Fi, battery and heavy background apps. Reported only, never changed", "Three presets you can review first: Balanced Gaming, Performance Mode and Competitive Gaming", "Read-only connection test: ping, jitter and packet loss", "One-click Optimize, Undo All and a restore point"]),
 engine_product(slug="fps-boost", name="FPS Boost", category="pack",
   price=None, priceStatus="pending", priceType="one-time",
   tagline="Fixes the Windows and Fortnite settings that commonly hold games back.",
   summary="FPS Boost changes the Windows settings that most often get in the way of smooth gameplay: power mode, Game Mode, background recording, GPU scheduling and visual effects. If Fortnite is installed, it also sets Fortnite to use your strongest graphics card and applies performance settings to Fortnite's own settings file. Results depend on your PC; we don't promise a specific FPS number.",
   files=["FPS Boost zip: the launcher (.bat), the app scripts (.ps1), a read-me and a safety file"],
   changes=changes(PACK["fps"]), extra=["Fortnite changes are skipped automatically if Fortnite isn't installed"]),
 engine_product(slug="zero-delay", name="Zero Delay", category="pack",
   price=None, priceStatus="pending", priceType="one-time",
   tagline="More consistent mouse, keyboard and controller response.",
   summary="Zero Delay turns off Windows behaviours that make input feel inconsistent: mouse acceleration, USB devices going to sleep, slow key repeat, and Sticky Keys pop-ups in the middle of a game. It also turns on Game Mode and the windowed-game optimizations, and turns off background recording. It can't remove all input delay, which also depends on your monitor, mouse and game.",
   files=["Zero Delay zip: the launcher (.bat), the app scripts (.ps1), a read-me and a safety file"],
   changes=changes(PACK["input"])),
 engine_product(slug="ping-reducer", name="Ping Reducer", category="pack",
   price=None, priceStatus="pending", priceType="one-time",
   tagline="Stops Windows causing lag spikes in the background, and tests your connection.",
   summary="Ping Reducer stops Windows from doing things that can cause lag spikes: putting your network adapter to sleep, uploading updates to other PCs, and limiting network traffic while media plays. It includes a read-only connection test for ping, jitter and packet loss. It can't lower the distance to a game server or fix a slow internet plan.",
   files=["Ping Reducer zip: the launcher (.bat), the app scripts (.ps1), a read-me and a safety file"],
   changes=changes(PACK["network"]), extra=["Read-only connection test: ping, jitter and packet loss, before and after"]),
]
def planned(slug, name, price, tagline, summary, plan):
    return {"slug": slug, "name": name, "category": "coming", "price": price, "priceStatus": "verified", "priceType": "one-time",
            "status": "in-development", "tagline": tagline, "summary": summary, "plannedNote": PLANNED_NOTE, "planned": plan,
            "compatibility": ["Planned: Windows 10 or Windows 11 PC, with administrator permission", "Final compatibility is confirmed during testing"],
            "install": ["Installation steps are published with the first tested release."],
            "backups": ["It will use the same backup system as the released packs: every original value saved first, and nothing changed if the backup can't be saved."],
            "undo": ["Every planned change must have a tested Undo before it is released. Anything that can't be undone safely won't be included."],
            "neverTouched": NEVER, "files": ["No download yet"]}
products += [
 planned("process-reducer", "Process Reducer", 14.99, "Fewer background apps while you play.", "Process Reducer is planned to close background apps you choose while you play and reopen them when you finish. It will also help you review apps that start with Windows, without deleting anything.",
   ["Game session: close only the background apps you pick, then reopen them afterwards", "Startup review: see what starts with Windows and switch items off or back on", "Safety labels so system processes are never closed"]),
 planned("gpu-optimization", "GPU Optimization", 17.99, "Graphics card preferences, per game.", "GPU Optimization is planned to set per-game graphics card preferences and the Windows graphics settings that affect games, with a read-only view of your graphics card.",
   ["Choose the high-performance graphics card for each game you add", "Hardware-accelerated GPU scheduling where supported", "Read-only graphics card and driver information"]),
 planned("cpu-optimization", "CPU Optimization", 17.99, "Processor and power settings that can be checked and undone.", "CPU Optimization is planned to adjust Windows processor and power settings that can affect games. It will only include settings that can be verified after applying and fully undone.",
   ["Processor power settings within your power plan", "Read-only processor load and clock readings", "Each change verified, with a saved original to restore"]),
 planned("controller-optimizer", "Controller Optimizer", 19.99, "Measure and tune your controller on Windows.", "Controller Optimizer is planned to measure your controller's report rate and jitter on Windows and apply the Windows settings that affect it, with saved profiles.",
   ["Report-rate and jitter tests on your PC", "USB power settings for your controller", "Saved profiles, with the original settings backed up"]),
 planned("keyboard-mouse-optimizer", "Keyboard & Mouse Optimizer", 19.99, "Measure and tune keyboard and mouse settings.", "Keyboard & Mouse Optimizer is planned to measure your mouse and keyboard report rates and apply the Windows input settings that affect them, with saved profiles.",
   ["Report-rate tests for mouse and keyboard", "Windows mouse and keyboard settings, each backed up first", "Saved device profiles"]),
]
cat = {"note": "Void Gaming Tweaks store catalog (display only). Not used by payments: Stripe and the webhook still read products.json. Prices: verified = read clearly from the reference store on 5 Dec 2026; pending = not verified yet, no price is shown.",
       "asOf": "2026-12-05", "pro": {"name": "Void Pro", "price": 15, "priceType": "monthly", "route": "#/pro"}, "products": products}
import pathlib
json.dump(cat, open(pathlib.Path(__file__).resolve().parents[1] / "public" / "void-products.json", "w"), indent=1, ensure_ascii=False)
print(len(products), "products")
