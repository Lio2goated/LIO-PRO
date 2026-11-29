// Every Lio Hub section. To add one, create its module file and list it here.
import home from "./home.js";
import lioTweaks from "./lio-tweaks/index.js";
import macroStudio from "./macro-studio/index.js";
import { lioController, lioKeyboard, lioMouse } from "./devices.js";
import settings from "./settings.js";

export default [home, lioTweaks, macroStudio, lioController, lioKeyboard, lioMouse, settings];
