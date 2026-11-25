// Lio device hubs. The devices are still being planned, so these pages say so
// plainly and show NO controls: device settings appear only once a real device
// and its communication protocol exist.
import { h } from "../core/dom.js";
import { ICONS } from "../core/icons.js";
import { pageHeader, platformSupport, comingList } from "./common.js";

function devicePage({ id, name, order, icon, summary, planned }) {
  return {
    id, name, group: "devices", order, icon, status: "planned", summary,
    features: ["lioDevices", "profiles"],
    mount(el, ctx) {
      el.append(
        pageHeader(this),
        h("div", { class: "notice", role: "status", "data-test": "device-not-released" },
          h("strong", { text: `${name} hasn't been released yet. ` }),
          "Its settings will appear here once the device and its software support are ready. Nothing on this page changes any device."),
        h("div", { class: "two-col" },
          comingList("Planned", planned),
          platformSupport(this.features, ctx.info.os),
        ),
      );
    },
  };
}

export const lioController = devicePage({
  id: "lio-controller", name: "Lio Controller", order: 10, icon: ICONS.controller,
  summary: "Settings, button remapping, RGB and profiles for the Lio Controller.",
  planned: ["Stick deadzones and response curves", "Trigger and vibration settings", "Button and paddle remapping", "RGB lighting", "Saved profiles"],
});
export const lioKeyboard = devicePage({
  id: "lio-keyboard", name: "Lio Keyboard", order: 20, icon: ICONS.keyboard,
  summary: "Key remapping, RGB and profiles for the Lio Keyboard.",
  planned: ["Key remapping and layers", "Assign Macro Studio macros to keys", "RGB lighting effects", "Saved profiles"],
});
export const lioMouse = devicePage({
  id: "lio-mouse", name: "Lio Gaming Mouse", order: 30, icon: ICONS.mouse,
  summary: "DPI, button remapping, RGB and profiles for the Lio Gaming Mouse.",
  planned: ["DPI levels and polling rate", "Button remapping", "Assign Macro Studio macros to buttons", "RGB lighting", "Saved profiles"],
});
