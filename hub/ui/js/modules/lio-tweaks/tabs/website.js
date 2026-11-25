import { h, trustedSvg } from "../../../core/dom.js";
import { ICONS } from "../../../core/icons.js";

export const SITE_LINKS = [
  ["Your dashboard", "#/dashboard", "Your account, purchases and downloads."],
  ["Store", "#/store", "Lio Tweaks products and bundles."],
  ["Lio Tweaks Pro", "#/pro", "Everything included in Pro."],
  ["Download Lio Tweaks", "#/download", "The Windows app download page."],
  ["Optimization Center", "#/optimize", "FPS, network and PC health tools on the website."],
  ["Fortnite Optimizer", "#/fortnite", "Recommended Fortnite settings for your hardware."],
  ["Controller Lab", "#/controller", "Controller sensitivity and deadzone settings."],
  ["Keyboard & Mouse", "#/kbm", "Mouse sensitivity and keyboard settings."],
  ["Lio Aim Optimizer", "#/aim", "Aim training and sensitivity tools."],
  ["Lio Controller Optimizer", "#/controller-optimizer", "Drift, button and vibration tests."],
  ["Lio Macro Studio", "#/macros", "Design productivity and accessibility macros."],
  ["PS5 Optimizer", "#/ps5", "PlayStation 5 settings and network checks."],
  ["System Information", "#/system", "What your browser can tell about your device."],
  ["All guides", "#/guides", "The full guide library."],
];

export default {
  id: "website",
  label: "Website",
  render(el, ctx) {
    const open = (path) => () => ctx.openLioLink(ctx.env.siteUrl + "/" + path).catch((e) => ctx.toast(e.message, "err"));
    el.append(
      h("p", { class: "muted", "data-test": "site-note", text: ctx.env.id === "test"
        ? "Opens the test website in your browser. It's online only while the store-test branch deploy is turned on in Netlify. Lio Hub only opens Lio Tweaks pages."
        : "Opens in your web browser. Lio Hub only opens Lio Tweaks pages." }),
      h("div", { class: "grid link-grid" }, SITE_LINKS.map(([name, path, text]) =>
        h("button", { class: "card tile", type: "button", "data-link": path, onclick: open(path) },
          h("div", { class: "tile-top" }, h("h3", { text: name }), trustedSvg(ICONS.external)), h("p", { text })))),
    );
  },
};
