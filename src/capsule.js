import { $, invoke, listen, applyTheme, applyIconStyle, setLang, localizePage } from "./common.js";
import { applyMaterial } from "./material.js";
import { drawBar } from "./bardraw.js";

// The capsules live in #bar: one pill normally, several when the layout has splits.
const bar = $("#bar");
let lastSize = "";
let last = null;

// Corners show one ring until clicked, then the whole row; back to one after
// 2 minutes without the mouse on it (as in the prototype).
const CORNERS = ["tl", "tr", "bl", "br"];
let expanded = false;
let collapseTimer = 0;
function armCollapse() {
  clearTimeout(collapseTimer);
  collapseTimer = setTimeout(() => {
    expanded = false;
    if (last) render(last);
  }, 120_000);
}
bar.addEventListener("pointermove", () => expanded && armCollapse());

let lastLang = null;
function render(state) {
  last = state;
  document.documentElement.dataset.gauge = state.config.gauge_style === "battery" ? "battery" : "ring";
  const resolved = setLang(state.config.language);
  localizePage();
  // The tray menu and native window titles follow the language the pages resolved.
  if (resolved !== lastLang) {
    lastLang = resolved;
    invoke("set_ui_lang", { lang: resolved }).catch(() => {});
  }
  applyTheme(state.config.theme);
  applyIconStyle(state.config.icon_style);
  applyMaterial(state.config.material, { theme: state.config.theme });
  let pos = state.config.position || "taskbar";
  // Off Windows there is no taskbar: the centre cell is a floating capsule above the Dock.
  if (pos === "taskbar" && state.platform && state.platform !== "windows") pos = "b";
  const vertical = pos === "l" || pos === "r";
  const corner = CORNERS.includes(pos);
  document.body.className = [
    pos === "taskbar" ? "on-taskbar" : "floating",
    vertical ? "vertical" : "",
    `pos-${pos}`,
  ].join(" ");

  const collapsed = drawBar(bar, state, {
    vertical,
    corner,
    expanded,
    live: true,
    onExpand: () => {
      expanded = true;
      armCollapse();
      render(state);
    },
  });
  bar.classList.toggle("expanding", corner && !collapsed);
  bar.classList.toggle("spin", !!state.refreshing && !state.quotas.length);
  requestAnimationFrame(reportSize);
}
window.addEventListener("blur", () => invoke("hide_tip").catch(() => {}));

/** Tell Rust how big the capsule wants to be (logical px); it sizes and places the window. */
function reportSize() {
  const r = bar.getBoundingClientRect();
  const w = Math.ceil(r.width);
  const h = Math.ceil(r.height);
  const key = `${w}x${h}`;
  if (w && h && key !== lastSize) {
    lastSize = key;
    invoke("capsule_resize", { width: w, height: h }).catch(() => {});
  }
}

new ResizeObserver(reportSize).observe(bar);
listen("state", (e) => render(e.payload));
invoke("get_state").then(render);
// Reset times in tooltips (and countdowns / clocks / progress blocks) go stale; re-render once a
// minute, on the minute so clock blocks turn over with the system clock.
setTimeout(() => {
  invoke("get_state").then(render);
  setInterval(() => invoke("get_state").then(render), 60_000);
}, 60_000 - (Date.now() % 60_000) + 300);
// A running 番茄鐘 block counts down every second.
const pad2 = (n) => String(n).padStart(2, "0");
setInterval(() => {
  for (const el of bar.querySelectorAll(".wtime[data-end]")) {
    const s = Math.max(0, Math.ceil((+el.dataset.end - Date.now()) / 1000));
    el.textContent = `${pad2(Math.floor(s / 60))}:${pad2(s % 60)}`;
  }
}, 1000);

// Online reading rules (signed; the app checks the signature): at start and every 6 hours.
const RULES = "https://dwbar.app.dreamsworld.top/rules/v1/";
async function updateRules() {
  try {
    const get = (f) => fetch(RULES + f, { cache: "no-store" }).then((r) => (r.ok ? r.text() : Promise.reject(r.status)));
    const [text, sig] = await Promise.all([get("rules.json"), get("rules.json.sig")]);
    await invoke("apply_rules", { text, sig });
  } catch {
    // Offline, not published yet, or not signed: the built-in rules stay in use.
  }
}
setTimeout(updateRules, 3000);
setInterval(updateRules, 6 * 3600 * 1000);
