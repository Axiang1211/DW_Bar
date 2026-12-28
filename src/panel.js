import { $, invoke, listen, shortWin, longWin, applyTheme, applyIconStyle, resetText, untilText, resetPassed, AGENTS, t, tb, setLang, localizePage, locale, gauge, quotaBars, bigNumber, aiTile, windowLabel, agoText, batteryLevel } from "./common.js";
import { applyMaterial } from "./material.js";
import { GLYPHS } from "./bar.js";
import { cardHTML, findWidget, codeOf, copyCodeImage, widgetName } from "./widgets.js";

let state = null;
let focusAgent = null;
let open = false; // only an open panel may resize / show its window
let widgetId = null; // the 小工具 popover shows this widget instead of the AI cards

/** At the next frame. A hidden window on a Mac may get none, and measuring this page is what
    shows its window: then a moment later. */
function soon(f) {
  let done = false;
  const go = () => { if (!done) { done = true; f(); } };
  requestAnimationFrame(go);
  setTimeout(go, 100);
}
function close() {
  open = false;
  invoke("hide_panel");
}
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/** An AI card. `q.remote`: reported by the account's other devices (`q.sources`). */
function card(q) {
  const a = AGENTS[q.agent] || {};
  const s = shortWin(q);
  const l = longWin(q);
  const main = s || l || q.windows?.[0];
  const g = gauge(q);
  const big = bigNumber(q);
  let num = "";
  let body;
  if (q.ok && main) {
    num = `<b class="bignum${big.blocked ? " off" : ""}" title="${esc(t("{label} 剩餘", { label: big.label }))}">${big.value}<small>%</small></b>`;
    // Weekly spent: the 5-hour number can't be used — grey it and say why.
    const blocked = g.blocked ? `<div class="mc-blocked">${esc(t("每週額度已用完，要等每週重置後才能再用"))}</div>` : "";
    const foot = [];
    if (main.resets_at) {
      foot.push(`<span>${resetPassed(main) ? esc(t("已重置 · 等待更新")) : esc(t("{time} 重置 · 還有 {left}", { time: resetText(main.resets_at), left: untilText(main.resets_at) }))}</span>`);
    }
    // The other windows' reset times (e.g. the weekly one), small.
    for (const w of q.windows.filter((w) => w !== main && w.resets_at)) {
      foot.push(`<span>${esc(windowLabel(w))} ${resetPassed(w) ? esc(t("已重置")) : esc(t("{time} 重置", { time: resetText(w.resets_at) }))}</span>`);
    }
    if (q.balance) foot.push(`<span>${t("餘額")} <b>${esc(tb(q.balance))}</b></span>`);
    body = `${blocked}${quotaBars(q)}${foot.length ? `<div class="mc-foot">${foot.join("")}</div>` : ""}`;
  } else if (q.ok) {
    num = `<b class="bignum bal">${esc(tb(q.balance) || "—")}</b>`;
    body = `<div class="mc-foot"><span>${t("餘額")}</span></div>`;
  } else if (q.remote) {
    body = `<div class="mc-note">${esc(tb(q.notice) || t("沒有資料"))}</div>`;
  } else {
    const act = a.local ? `<div class="mc-act"><button class="btn" data-refresh>${t("重新偵測")}</button></div>` : `<div class="mc-act"><button class="btn" data-connect="${q.agent}">${q.connected ? t("重新登入") : t("連結帳號")}</button></div>`;
    body = `<div class="mc-note">${esc(tb(q.notice) || t("沒有資料"))}</div>${act}`;
  }
  const from = q.remote
    ? `<div class="mc-from">${esc(t("來自 {device}", { device: (q.sources || []).join(t("、")) }))} · ${esc(agoText(q.updated))}</div>`
    : "";
  return `<article class="mc${q.agent === focusAgent && !q.remote ? " focus" : ""}${q.remote ? " remote" : ""}">
    <div class="mc-top">${aiTile(q.agent)}<span class="mc-name">${esc(q.name)}</span>${q.plan ? `<span class="chip">${esc(q.plan)}</span>` : ""}<span class="grow"></span>${num}</div>
    ${from}${body}</article>`;
}

/** The glyph of a device of the account (or of one of its Bluetooth devices). */
function glyph(name) {
  return `<svg viewBox="0 0 100 100" aria-hidden="true"><g class="pc-glyph">${GLYPHS[name] || GLYPHS.phone}</g></svg>`;
}
const deviceGlyph = (d) => (d.os === "ios" || d.kind === "phone" ? (/ipad/i.test(d.name) ? "tablet" : "phone") : d.os === "macos" ? "laptop" : "monitor");
const BT_GLYPH = { headphones: "headphones", mouse: "mouse", trackpad: "mouse", keyboard: "keyboard", gamepad: "gamepad", phone: "phone" };

function batteryChip(b, name) {
  // Connected, but its battery can't be read (an iPhone's headphones): never a number.
  if (b.percent == null) return `<span class="dv-nob">${esc(t("讀不到電量"))}</span>`;
  const v = Math.max(0, Math.min(100, b.percent));
  const title = b.low_power ? `${name} · ${t("省電模式")}` : name;
  return `<span class="dv-bat" title="${esc(title)}"><span class="qbar thin"><i class="lv-${batteryLevel(b)}" style="width:${v}%"></i></span>${v}%${b.charging ? ` <span class="bolt" title="${esc(t("充電中"))}">⚡</span>` : ""}</span>`;
}

/** 其他裝置: each other device of the account, its battery and its Bluetooth batteries. */
function others() {
  if (!state.cloud?.signed_in) return "";
  const list = (state.remote?.devices || []).filter((d) => !d.this);
  const rows = list.map((d) => {
    // iOS only lets a phone or tablet upload now and then: its last battery stays, with its age.
    const recent = !d.online && d.battery_fresh && d.battery;
    const when = d.online ? t("在線") : recent ? t("{ago}更新", { ago: agoText(d.updated) }) : d.updated ? t("最後連線 {ago}", { ago: agoText(d.updated) }) : t("斷線");
    // Offline: its battery and Bluetooth numbers are old, so show 斷線 instead of them.
    const bt = (d.online ? d.bluetooth || [] : [])
      .map((x) => `<li><span class="dv-g">${glyph(BT_GLYPH[x.kind] || "phone")}</span><span class="dv-n">${esc(x.name)}</span>${batteryChip(x, x.name)}</li>`)
      .join("");
    return `<div class="dv">
      <div class="dv-top"><span class="dv-g big">${glyph(deviceGlyph(d))}</span>
        <div class="dv-t"><b>${esc(d.name)}</b><small><i class="dot${d.online ? " ok" : ""}"></i>${esc(when)}</small></div>
        <span class="grow"></span>${!d.online && !recent ? `<span class="dv-off">${esc(t("斷線"))}</span>` : d.battery ? batteryChip(d.battery, t("電量")) : ""}</div>
      ${bt ? `<ul class="dv-bt">${bt}</ul>` : ""}</div>`;
  });
  const body = rows.length ? rows.join("") : `<div class="dv-empty">${esc(t("在其他裝置登入同一個 DW Bar 帳號後，會顯示在這裡。"))}</div>`;
  return `<section class="others"><h2>${esc(t("其他裝置"))}</h2>${body}</section>`;
}

/** The 小工具 popover: the widget drawn large (QR code / barcode, countdown, clock, …). */
function renderWidget() {
  const w = findWidget(state, widgetId);
  if (!w) {
    close();
    return;
  }
  $("#wpanel").classList.toggle("big", w.kind === "code");
  $("#wbody").innerHTML = cardHTML(w, state, { big: true });
  $("#wcopy").hidden = !(w.kind === "code" && codeOf(w));
  $("#wfoot").textContent = w.kind === "code" ? t("Esc 或點外面就收起") : "";
}

function render() {
  if (!state) return;
  $("#panel").hidden = !!widgetId;
  $("#wpanel").hidden = !widgetId;
  if (widgetId) {
    setLang(state.config.language);
    localizePage();
    applyTheme(state.config.theme);
    applyIconStyle(state.config.icon_style);
    applyMaterial(state.config.material, { theme: state.config.theme, blur: true, platform: state.platform, round: state.round_corners });
    renderWidget();
    if (open) {
      soon(() => {
        const w = $("#wrap");
        invoke("panel_resize", { width: Math.ceil(w.offsetWidth), height: Math.ceil(w.offsetHeight) });
      });
    }
    return;
  }
  setLang(state.config.language);
  localizePage();
  applyTheme(state.config.theme);
  applyIconStyle(state.config.icon_style);
  applyMaterial(state.config.material, { theme: state.config.theme, blur: true, platform: state.platform, round: state.round_corners });
  const shown = state.quotas.filter((q) => q.installed);
  const newest = Math.max(0, ...state.quotas.filter((q) => q.ok).map((q) => q.updated));
  const time = newest ? new Date(newest * 1000).toLocaleTimeString(locale(), { hour: "2-digit", minute: "2-digit", hour12: false }) : "";
  $("#sub").textContent = t("{n} 個 AI", { n: shown.length }) + (newest ? ` · ${t("上次更新 {time}", { time })}` : "");
  $("#refresh").classList.toggle("spin", !!state.refreshing);
  // The AI that was clicked goes first.
  const ordered = [...shown].sort((a, b) => (b.agent === focusAgent) - (a.agent === focusAgent));
  // AIs only the account's other devices report come after this computer's own.
  const remote = state.cloud?.signed_in ? state.remote?.agents || [] : [];
  $("#cards").innerHTML = (ordered.length || remote.length
    ? ordered.map(card).join("") + remote.map(card).join("")
    : `<div class="empty">${t("還沒有連結任何 AI。")}<br><button class="link" data-goto="agents">${t("連結帳號")}</button></div>`) + others();
  const u = state.update;
  if (u?.state === "ready") {
    $("#foot").innerHTML = `<button class="link" id="doUpdate">${esc(t("新版本 {v} 已下載，點此更新", { v: `v${u.version}` }))}</button>`;
  } else {
    $("#foot").textContent = t("每 {n} 分鐘自動更新", { n: state.config.refresh_minutes });
  }
  if (!open) return;
  soon(() => {
    const w = $("#wrap");
    invoke("panel_resize", { width: Math.ceil(w.offsetWidth), height: Math.ceil(w.offsetHeight) });
    reportClose();
  });
}

/** DeskD's character comes to press the close button: say where it is in the window, without
    the opening animation's scale. Scrolled out of sight: nowhere. */
function reportClose() {
  const panel = $("#panel");
  const p = panel.getBoundingClientRect();
  const b = $("#close").getBoundingClientRect();
  const k = p.width / panel.offsetWidth || 1;
  const [x, y] = [(b.left - p.left) / k, (b.top - p.top) / k];
  const seen = open && !widgetId && p.width > 0 && y >= 0;
  invoke("panel_close_button", { button: seen ? [panel.offsetLeft + x, panel.offsetTop + y, b.width / k, b.height / k] : null });
}
$("#panel").addEventListener("scroll", () => open && reportClose(), { passive: true });
// On a Mac DeskD's character flips through the list: as far as that many notches of a mouse wheel.
listen("panel-turn", (e) => {
  if (open && !widgetId) $("#panel").scrollBy({ top: e.payload * 100, behavior: "smooth" });
});
// DeskD pressed it: show it going down, then really click it.
listen("panel-press-close", () => {
  if (!open || widgetId) return;
  const b = $("#close");
  b.classList.add("down");
  setTimeout(() => { b.classList.remove("down"); if (open) b.click(); }, 180);
});

$("#refresh").addEventListener("click", () => invoke("refresh_quotas"));
$("#settings").addEventListener("click", () => { close(); invoke("show_settings", { page: "usage" }); });
$("#accounts").addEventListener("click", () => { close(); invoke("show_settings", { page: "agents" }); });
$("#close").addEventListener("click", close);
document.addEventListener("click", (e) => {
  const c = e.target.closest("[data-connect]");
  if (c) { close(); invoke("connect_account", { agent: c.dataset.connect }); }
  if (e.target.closest("[data-refresh]")) invoke("refresh_quotas");
  if (e.target.closest("#doUpdate")) invoke("install_update");
  const g = e.target.closest("[data-goto]");
  if (g) { close(); invoke("show_settings", { page: g.dataset.goto }); }
});
document.addEventListener("keydown", (e) => e.key === "Escape" && close());
// Close when the user clicks anywhere else.
window.addEventListener("blur", () => setTimeout(() => open && !document.hasFocus() && close(), 80));

listen("state", (e) => { state = e.payload; render(); });
listen("panel-close", () => (open = false));
listen("panel-widget", async (e) => {
  widgetId = e.payload || null;
  open = true;
  state = await invoke("get_state");
  const p = $("#wpanel");
  p.style.animation = "none"; void p.offsetWidth; p.style.animation = "";
  render();
});
$("#wcopy").addEventListener("click", async () => {
  const w = findWidget(state, widgetId);
  const code = w && codeOf(w);
  if (!code) return;
  const how = await copyCodeImage(code, widgetName(w));
  $("#wfoot").textContent = how === "copied" ? t("已複製圖片") : t("已儲存圖片");
});
$("#wedit").addEventListener("click", () => {
  const id = widgetId;
  close();
  invoke("show_settings", { page: `widgets/${id}` });
});
// Pomodoro buttons in the popover.
document.addEventListener("click", (e) => {
  const b = e.target.closest("[data-pomo]");
  if (b) invoke("pomodoro_action", { id: b.dataset.id, action: b.dataset.pomo });
});
listen("panel-open", async (e) => {
  widgetId = null;
  focusAgent = e.payload || null;
  open = true;
  state = await invoke("get_state");
  const p = $("#panel");
  p.style.animation = "none"; void p.offsetWidth; p.style.animation = "";
  render();
});
invoke("get_state").then((s) => (state = s));
// Keep the countdowns (and windows whose reset has passed) current while the panel is open.
setInterval(() => open && state && !widgetId && render(), 30000);
// The widget popover: a 番茄鐘 ticks every second, clocks / countdowns / progress every 15 s.
let ticks = 0;
setInterval(() => {
  ticks++;
  if (!open || !state || !widgetId) return;
  const kind = findWidget(state, widgetId)?.kind;
  if (kind === "pomodoro" || (kind !== "code" && ticks % 15 === 0)) renderWidget();
}, 1000);
