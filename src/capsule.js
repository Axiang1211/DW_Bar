import { $, invoke, listen, ringSVG, left, shortWin, longWin, level, tooltip, applyTheme, applyIconStyle, t, setLang, localizePage, gauge, logoOnly, batterySVG, computerRingSVG, computerOnly } from "./common.js";
import { applyMaterial } from "./material.js";

const cap = $("#cap");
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
cap.addEventListener("pointermove", () => expanded && armCollapse());

/** The AI that most needs attention: least usable quota (0 when its weekly limit is spent). */
function mostUrgent(list) {
  const score = (q) => (q.ok ? gauge(q).effective ?? 101 : 102);
  return [...list].sort((a, b) => score(a) - score(b))[0];
}

let lastLang = null;
function render(state) {
  last = state;
  batteryStyle = state.config.gauge_style === "battery";
  document.documentElement.dataset.gauge = batteryStyle ? "battery" : "ring";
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

  let shown = state.quotas.filter((q) => q.installed);
  const collapsed = corner && !expanded && shown.length > 1;
  if (collapsed) shown = [mostUrgent(shown)];
  cap.replaceChildren();

  if (!shown.length) {
    // Nothing detected yet: one brand ring that opens account linking.
    const b = item("dw", null, state.refreshing && !state.quotas.length ? t("正在偵測 AI…") : t("DW Bar：點一下連結你的 AI 帳號"));
    b.addEventListener("click", () => invoke("show_settings", { page: "agents" }));
    cap.append(b);
  } else {
    if (state.battery && state.config.show_battery && !collapsed) cap.append(batteryItem(state.battery, state.platform, vertical));
    shown.forEach((q, i) => {
      const el = item(q.agent, q, collapsed ? `${tooltip(q)}\n${t("（點一下展開全部）")}` : tooltip(q));
      if (!q.ok) el.classList.add("off");
      if (!collapsed && corner) el.style.animationDelay = `${i * 40}ms`;
      if (q.ok && !q.windows.length && q.balance) {
        // Balance-only AIs (DeepSeek API) have no rings to fill; show the balance itself.
        if (!vertical) el.append(text("pct", q.balance));
      } else if (state.config.show_percent && q.ok && !vertical && !batteryStyle) {
        const g = gauge(q);
        const r = g.main;
        if (r != null) {
          const p = text(`pct lv-${g.level}`, "");
          p.innerHTML = `${Math.round(r)}<small>%</small>`;
          el.append(p);
        }
      }
      el.addEventListener("click", () => {
        invoke("hide_tip").catch(() => {});
        if (collapsed) {
          expanded = true;
          armCollapse();
          render(state);
        } else {
          invoke("open_panel", { agent: q.agent });
        }
      });
      cap.append(el);
    });
    cap.classList.toggle("expanding", corner && !collapsed);
  }
  cap.classList.toggle("spin", !!state.refreshing && !state.quotas.length);
  requestAnimationFrame(reportSize);
}

function text(cls, value) {
  const s = document.createElement("span");
  s.className = cls;
  s.textContent = value;
  return s;
}

// Hover card: a separate DW Bar window shows the usage of the ring under the pointer.
let tipTimer = 0;
function hoverOn(el, agent) {
  el.addEventListener("pointerenter", () => {
    clearTimeout(tipTimer);
    const r = el.querySelector(".ring").getBoundingClientRect();
    invoke("show_tip", { agent, left: r.left, top: r.top, width: r.width, height: r.height }).catch(() => {});
  });
  el.addEventListener("pointerleave", () => {
    clearTimeout(tipTimer);
    tipTimer = setTimeout(() => invoke("hide_tip").catch(() => {}), 120);
  });
}
window.addEventListener("blur", () => invoke("hide_tip").catch(() => {}));

function item(agent, reading, title) {
  const b = document.createElement("button");
  b.className = "item";
  b.setAttribute("aria-label", title.split("\n").join("，"));
  if (agent !== "dw") hoverOn(b, agent);
  const ring = document.createElement("span");
  // Battery style: the AI's logo, then a battery (except for the DW Bar placeholder).
  const battery = batteryStyle && agent !== "dw" && reading && (reading.windows?.length || !reading.ok);
  ring.className = battery ? "ring mini" : "ring";
  ring.innerHTML = battery ? logoOnly(agent) : ringSVG(agent, reading);
  b.append(ring);
  if (battery) {
    const bat = document.createElement("span");
    bat.className = "battery";
    bat.innerHTML = batterySVG(reading, { number: !!last?.config.show_percent && reading.ok });
    b.append(bat);
  }
  return b;
}
let batteryStyle = false;

/** This computer's battery, first in the capsule (laptops; can be turned off in settings). */
function batteryItem(battery, os, vertical) {
  const b = document.createElement("button");
  b.className = "item pc";
  const label = t("電腦電量 {n}%", { n: battery.percent }) + (battery.charging ? ` · ${t("充電中")}` : "");
  b.setAttribute("aria-label", label);
  b.title = label;
  const ring = document.createElement("span");
  if (batteryStyle) {
    ring.className = "ring mini";
    ring.innerHTML = computerOnly(os, battery.charging);
    b.append(ring);
    const bat = document.createElement("span");
    bat.className = "battery";
    const reading = { ok: true, windows: [{ period: "five_hour", used_percent: 100 - battery.percent }] };
    bat.innerHTML = batterySVG(reading, { number: !!last?.config.show_percent });
    b.append(bat);
  } else {
    ring.className = "ring";
    ring.innerHTML = computerRingSVG(battery, os);
    b.append(ring);
    if (last?.config.show_percent && !vertical) {
      const p = text(`pct lv-${level(battery.percent)}`, "");
      p.innerHTML = `${battery.percent}<small>%</small>`;
      b.append(p);
    }
  }
  return b;
}

/** Tell Rust how big the capsule wants to be (logical px); it sizes and places the window. */
function reportSize() {
  const r = cap.getBoundingClientRect();
  const w = Math.ceil(r.width);
  const h = Math.ceil(r.height);
  const key = `${w}x${h}`;
  if (w && h && key !== lastSize) {
    lastSize = key;
    invoke("capsule_resize", { width: w, height: h }).catch(() => {});
  }
}

new ResizeObserver(reportSize).observe(cap);
listen("state", (e) => render(e.payload));
invoke("get_state").then(render);
// Reset times in tooltips go stale; re-render once a minute.
setInterval(() => invoke("get_state").then(render), 60_000);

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
