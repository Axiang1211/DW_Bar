import { $, invoke, listen, shortWin, longWin, applyTheme, applyIconStyle, resetText, untilText, resetPassed, AGENTS, t, tb, setLang, localizePage, locale, gauge, quotaBars, bigNumber, aiTile } from "./common.js";
import { applyMaterial } from "./material.js";

let state = null;
let focusAgent = null;
let open = false; // only an open panel may resize / show its window

function close() {
  open = false;
  invoke("hide_panel");
}
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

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
      foot.push(`<span>${esc(tb(w.label))} ${resetPassed(w) ? esc(t("已重置")) : esc(t("{time} 重置", { time: resetText(w.resets_at) }))}</span>`);
    }
    if (q.balance) foot.push(`<span>${t("餘額")} <b>${esc(tb(q.balance))}</b></span>`);
    body = `${blocked}${quotaBars(q)}${foot.length ? `<div class="mc-foot">${foot.join("")}</div>` : ""}`;
  } else if (q.ok) {
    num = `<b class="bignum bal">${esc(tb(q.balance) || "—")}</b>`;
    body = `<div class="mc-foot"><span>${t("餘額")}</span></div>`;
  } else {
    const act = a.local ? `<div class="mc-act"><button class="btn" data-refresh>${t("重新偵測")}</button></div>` : `<div class="mc-act"><button class="btn" data-connect="${q.agent}">${q.connected ? t("重新登入") : t("連結帳號")}</button></div>`;
    body = `<div class="mc-note">${esc(tb(q.notice) || t("沒有資料"))}</div>${act}`;
  }
  return `<article class="mc${q.agent === focusAgent ? " focus" : ""}">
    <div class="mc-top">${aiTile(q.agent)}<span class="mc-name">${esc(q.name)}</span>${q.plan ? `<span class="chip">${esc(q.plan)}</span>` : ""}<span class="grow"></span>${num}</div>
    ${body}</article>`;
}

function render() {
  if (!state) return;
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
  $("#cards").innerHTML = ordered.length
    ? ordered.map(card).join("")
    : `<div class="empty">${t("還沒有連結任何 AI。")}<br><button class="link" data-goto="agents">${t("連結帳號")}</button></div>`;
  const u = state.update;
  if (u?.state === "ready") {
    $("#foot").innerHTML = `<button class="link" id="doUpdate">${esc(t("新版本 {v} 已下載，點此更新", { v: `v${u.version}` }))}</button>`;
  } else {
    $("#foot").textContent = t("每 {n} 分鐘自動更新", { n: state.config.refresh_minutes });
  }
  if (!open) return;
  requestAnimationFrame(() => {
    const w = $("#wrap");
    invoke("panel_resize", { width: Math.ceil(w.offsetWidth), height: Math.ceil(w.offsetHeight) });
  });
}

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
listen("panel-open", async (e) => {
  focusAgent = e.payload || null;
  open = true;
  state = await invoke("get_state");
  const p = $("#panel");
  p.style.animation = "none"; void p.offsetWidth; p.style.animation = "";
  render();
});
invoke("get_state").then((s) => (state = s));
// Keep the countdowns (and windows whose reset has passed) current while the panel is open.
setInterval(() => open && state && render(), 30000);
