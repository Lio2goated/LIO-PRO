import { startHub } from "./core/app.js";
import modules from "./modules/index.js";
import { h } from "./core/dom.js";

const root = document.getElementById("app");
startHub({ root, modules }).catch((e) => {
  console.error(e);
  root.replaceChildren(h("div", { class: "fatal", role: "alert" },
    h("h1", { text: "Lio Hub couldn't start" }),
    h("p", { text: "Please close and reopen Lio Hub. If this keeps happening, contact Lio Tweaks support on Discord." })));
});
