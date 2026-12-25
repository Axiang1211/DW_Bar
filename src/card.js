// 桌面浮動小卡 (2.0.3; 組合看板 2.0.6): one widget on the desktop. The window is `card-<id>`, the page `card.html?id=<id>`.
// Drag to move (unless locked); hover for 鎖定 / 透明度 / 大小 / 移除 (right-click keeps them shown).
import { $, invoke, listen, applyIconStyle, setLang, localizePage, t } from "./common.js";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { cardHTML, findWidget, codeOf, copyCodeImage, widgetName, boardLayout } from "./widgets.js";

const id = new URLSearchParams(location.search).get("id") || location.hash.slice(1);
let state = null;
const card = $("#card");

/** A new card's size per kind (same as src-tauri/src/cards.rs), for the 大小 steps. */
function baseSize(w) {
  if (w?.kind === "board") {
    // Same as board_size in src-tauri/src/cards.rs: 80 px squares, 8 px apart.
    const { cols, rows } = boardLayout(w);
    const r = Math.min(8, Math.max(1, rows));
    return [40 + cols * 80 + (cols - 1) * 8, 64 + r * 80 + (r - 1) * 8];
  }
  const zones = Math.min(4, Math.max(1, (w?.zones || []).length));
  return {
    countdown: [300, 168], mix: [300, 250], code: [280, 330], clock: [300, 64 + 46 * zones], pomodoro: [260, 200], progress: [260, 190],
  }[w?.kind] || [280, 180];
}
const cfg = () => (state?.config?.cards || []).find((c) => c.id === id) || { locked: false, opacity: 100, w: 300, h: 180 };

function note(text) {
  const n = $("#note");
  n.textContent = text;
  n.classList.add("on");
  clearTimeout(note.t);
  note.t = setTimeout(() => n.classList.remove("on"), 1400);
}

function render() {
  if (!state) return;
  setLang(state.config.language);
  localizePage();
  // The AI icons follow 外觀 → 圖示風格; the card itself is always the night card.
  applyIconStyle(state.config.icon_style);
  const w = findWidget(state, id);
  if (!w) return; // the app closes this window
  const c = cfg();
  const [bw] = baseSize(w);
  document.documentElement.style.setProperty("--op", String(Math.max(30, Math.min(100, c.opacity)) / 100));
  document.documentElement.style.setProperty("--zoom", String(Math.max(0.6, Math.min(2, (c.w || bw) / bw))));
  card.classList.toggle("locked", !!c.locked);
  $("#tLock").classList.toggle("on", !!c.locked);
  $("#tLock").title = t(c.locked ? "解除鎖定" : "鎖定位置");
  $("#tLockArc").setAttribute("d", c.locked ? "M8 11V8a4 4 0 0 1 8 0v3" : "M8 11V8a4 4 0 0 1 7.5-2");
  $("#tOpacity").title = t("透明度 {n}%", { n: c.opacity });
  $("#tCopy").hidden = !(w.kind === "code" && codeOf(w));
  $("#body").innerHTML = cardHTML(w, state, { now: new Date() });
  fitBoard(w, c);
}

/** 組合看板: when cells are added or made bigger, the window grows (or shrinks) to the board's
 *  rows at the card's zoom, so the bottom row is never cut off. */
let fitAsked = 0;
function fitBoard(w, c) {
  if (w.kind !== "board") return;
  const [bw, bh] = baseSize(w);
  const zoom = Math.max(0.6, Math.min(2, (c.w || bw) / bw));
  const want = Math.round(bh * zoom);
  if (Math.abs((c.h || 0) - want) <= 4 || Date.now() - fitAsked < 1500) return;
  fitAsked = Date.now();
  invoke("card_update", { id, h: Math.min(900, want) });
}

// Drag the card once the pointer has moved a little (a plain click stays a click).
let down = null;
card.addEventListener("mousedown", (e) => {
  if (e.button !== 0 || e.target.closest("button") || cfg().locked) return;
  down = { x: e.screenX, y: e.screenY };
});
window.addEventListener("mousemove", (e) => {
  if (!down || Math.hypot(e.screenX - down.x, e.screenY - down.y) < 4) return;
  down = null;
  getCurrentWindow().startDragging().catch(() => {});
});
window.addEventListener("mouseup", () => (down = null));
card.addEventListener("contextmenu", (e) => {
  e.preventDefault();
  card.classList.toggle("menu");
});
card.addEventListener("mouseleave", () => card.classList.remove("menu"));

card.addEventListener("click", async (e) => {
  const p = e.target.closest("[data-pomo]");
  if (p) return invoke("pomodoro_action", { id, action: p.dataset.pomo });
  if (e.target.closest(".wc-code")) return invoke("open_panel", { agent: null, widget: id });
  // 組合看板: a code cell opens that code large.
  const o = e.target.closest("[data-open]");
  if (o) return invoke("open_panel", { agent: null, widget: o.dataset.open });
});
$("#tLock").addEventListener("click", () => invoke("card_update", { id, locked: !cfg().locked }));
$("#tOpacity").addEventListener("click", () => {
  const steps = [100, 85, 70, 50];
  const cur = cfg().opacity;
  const next = steps[(steps.findIndex((s) => s <= cur) + 1) % steps.length] ?? 100;
  invoke("card_update", { id, opacity: next });
  note(t("透明度 {n}%", { n: next }));
});
$("#tSize").addEventListener("click", () => {
  const w = findWidget(state, id);
  const [bw, bh] = baseSize(w);
  const r = (cfg().w || bw) / bw;
  const next = r < 0.95 ? 1 : r < 1.1 ? 1.2 : 0.85;
  invoke("card_update", { id, w: Math.round(bw * next), h: Math.round(bh * next) });
  note(t(next < 1 ? "小" : next > 1 ? "大" : "中"));
});
$("#tRemove").addEventListener("click", () => invoke("card_set", { id, on: false }));
$("#tCopy").addEventListener("click", async () => {
  const w = findWidget(state, id);
  const code = w && codeOf(w);
  if (code) note((await copyCodeImage(code, widgetName(w))) === "copied" ? t("已複製圖片") : t("已儲存圖片"));
});

listen("state", (e) => {
  state = e.payload;
  render();
});
invoke("get_state").then((s) => {
  state = s;
  render();
});
// Clocks, countdowns and progress turn over; a running 番茄鐘 ticks every second.
let ticks = 0;
setInterval(() => {
  ticks++;
  const w = state && findWidget(state, id);
  if (!w) return;
  const running = w.kind === "pomodoro" && state.pomodoro?.[id]?.running;
  if (running || (w.kind !== "code" && w.kind !== "mix" && ticks % 15 === 0)) render();
}, 1000);
