// What each platform can ACTUALLY do. This is the single source of truth the
// interface uses to show, limit or hide features - never promise more than this.
//
// Levels:
//   yes      - supported
//   partial  - supported with limits (see the note)
//   no       - the platform doesn't allow it
//   planned  - waits on something that doesn't exist yet (e.g. a Lio device)

export const PLATFORMS = ["windows", "macos", "ios", "android"];
export const PLATFORM_NAMES = { windows: "Windows", macos: "macOS", ios: "iOS", android: "Android", linux: "Linux", other: "this system" };
export const LEVELS = ["yes", "partial", "no", "planned"];

const DEVICE_NOTE = "Waits on the device: Lio devices haven't been released yet.";

export const FEATURES = {
  account: {
    label: "Lio Tweaks account and Pro membership",
    windows: "yes", macos: "yes", ios: "yes", android: "yes",
  },
  guides: {
    label: "Fortnite settings and gaming guides",
    windows: "yes", macos: "yes", ios: "yes", android: "yes",
  },
  optimizer: {
    label: "Lio Tweaks Windows optimizations (FPS, ping, Windows settings)",
    windows: "yes", macos: "no", ios: "no", android: "no",
    notes: { macos: "These are Windows settings.", ios: "Phones don't allow system changes.", android: "Phones don't allow system changes." },
  },
  analyzer: {
    label: "PC performance analyzer",
    windows: "yes", macos: "partial", ios: "no", android: "no",
    notes: { macos: "Basic readings only (CPU, memory, storage)." },
  },
  macros: {
    label: "Record and play keyboard and mouse macros in other apps",
    windows: "yes", macos: "partial", ios: "no", android: "no",
    notes: {
      macos: "Needs the Accessibility and Input Monitoring permissions.",
      ios: "Apple doesn't allow apps to control other apps.",
      android: "Android only allows this through accessibility services, which Google Play restricts.",
    },
  },
  macroKeys: {
    label: "Assign macros to keyboard and mouse buttons",
    windows: "yes", macos: "yes", ios: "no", android: "no",
  },
  macroController: {
    label: "Assign macros to controller buttons",
    windows: "yes", macos: "partial", ios: "no", android: "no",
    notes: { macos: "Depends on the controller." },
  },
  controllerTest: {
    label: "Controller test (drift, buttons, triggers)",
    windows: "yes", macos: "yes", ios: "yes", android: "yes",
    notes: { ios: "Inside the app only.", android: "Inside the app only." },
  },
  lioDevices: {
    label: "Lio Controller, Keyboard and Mouse settings, remapping and RGB",
    windows: "planned", macos: "planned", ios: "planned", android: "planned",
    notes: { windows: DEVICE_NOTE, macos: DEVICE_NOTE, ios: DEVICE_NOTE + " Bluetooth devices only.", android: DEVICE_NOTE },
  },
  profiles: {
    label: "Saved profiles",
    windows: "yes", macos: "yes", ios: "yes", android: "yes",
  },
};

/** Support level of a feature on an OS. Unknown OSes (and Linux developer builds) get "no". */
export function support(feature, os) {
  const f = FEATURES[feature];
  if (!f) throw new Error(`Unknown feature: ${feature}`);
  return PLATFORMS.includes(os) ? f[os] : "no";
}

export function note(feature, os) {
  return FEATURES[feature]?.notes?.[os] || "";
}

/** true for "yes" and "partial" */
export function canUse(feature, os) {
  const s = support(feature, os);
  return s === "yes" || s === "partial";
}
