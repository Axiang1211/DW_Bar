// Live preview for 設定 → 工作列內容: the settings page posts its state (with the edits not
// saved yet) and this page draws the capsule with the same code, without clicks.
import { applyTheme, applyIconStyle, setLang } from "./common.js";
import { applyMaterial } from "./material.js";
import { drawBar } from "./bardraw.js";

const bar = document.getElementById("bar");
window.addEventListener("message", (e) => {
  if (e.origin !== location.origin || e.source !== parent || e.data?.type !== "dwbar-preview") return;
  const state = e.data.state;
  setLang(state.config.language);
  applyTheme(state.config.theme);
  applyIconStyle(state.config.icon_style);
  applyMaterial(state.config.material, { theme: state.config.theme });
  document.documentElement.dataset.gauge = state.config.gauge_style === "battery" ? "battery" : "ring";
  drawBar(bar, state, {});
});
parent.postMessage({ type: "dwbar-preview-ready" }, location.origin);
