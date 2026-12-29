import {
  $, $$, invoke, listen, ringSVG, level, applyTheme, applyIconStyle, resetText, untilText, resetPassed, AGENTS,
  t, tb, setLang, localizePage, locale, batterySVG, gauge, quotaBars, bigNumber, aiTile, shortWin, longWin,
  windowLabel, agoText, fromText,
} from "./common.js";
import { LANGS } from "./i18n.js";
import { KINDS, GRADIENTS, METALS, applyMaterial, osBlurs, prefersDark } from "./material.js";
import { blank, defaultItems, GLYPHS } from "./bar.js";
import { initWidgets, renderWidgets, editWidget, barWidgetOptions } from "./widgets-settings.js";

let state = null;
let config = null;

// ───────── navigation ─────────
function goto(page) {
  // "widgets/<id>": the 小工具 page with that widget's editor open.
  const [base, sub] = String(page || "").split("/");
  page = base;
  if (!document.getElementById("page-" + page)) page = "usage";
  if (page === "widgets" && sub && state) editWidget(sub);
  $$(".page").forEach((p) => p.classList.toggle("on", p.id === "page-" + page));
  $("main").scrollTop = 0;
  $$(".side a").forEach((a) =>
    a.dataset.page === page ? a.setAttribute("aria-current", "page") : a.removeAttribute("aria-current"),
  );
  if (page === "diag") loadLog();
  // The account page shows the account's devices as they are now.
  if (page === "account") invoke("account_refresh").catch(() => {});
  // The device list is read when the page opens (Bluetooth reads take a moment).
  if (page === "bar") invoke("list_devices").then((d) => { if (state) { state.devices = d; renderBar(); } }).catch(() => {});
}
window.addEventListener("hashchange", () => goto(location.hash.slice(1)));
listen("goto", (e) => { location.hash = e.payload; });
listen("account-linked", (e) => {
  toast(t("已連結 {name}", { name: t(AGENTS[e.payload]?.account || "帳號") }));
  location.hash = "usage";
});

// ───────── saving ─────────
/** AirPods models for the pop-up preview (keys of src/podsart.js). */
const PODS_MODELS = [
  ["airpods1", "AirPods"],
  ["airpods2", "AirPods (2)"],
  ["airpods3", "AirPods (3)"],
  ["airpods4", "AirPods 4"],
  ["airpods4_anc", "AirPods 4 ANC"],
  ["airpods5", "AirPods 5"],
  ["pro1", "AirPods Pro"],
  ["pro2", "AirPods Pro 2"],
  ["pro3", "AirPods Pro 3"],
  ["max", "AirPods Max"],
];

let saveTimer = 0;
let saving = false;
// Changes not sent yet. A save can still be on its way when the next change comes in;
// its answer must not wipe that newer change, so renderAll() puts it back on top.
let pending = {};
function save(patch) {
  Object.assign(config, patch);
  Object.assign(pending, patch);
  applyTheme(config.theme);
  applyIconStyle(config.icon_style);
  clearTimeout(saveTimer);
  saveTimer = setTimeout(async () => {
    saveTimer = 0;
    Object.assign(config, pending);
    pending = {};
    saving = true;
    try {
      state = await invoke("save_config", { config });
      toast(t("已儲存"));
      renderAll();
    } catch (err) {
      toast(tb(String(err)));
    } finally {
      saving = false;
    }
  }, 250);
}

function toast(text) {
  const t = $("#toast");
  t.textContent = text;
  t.classList.add("on");
  clearTimeout(toast.t);
  toast.t = setTimeout(() => t.classList.remove("on"), 1600);
}

// ───────── controls bound to config ─────────
function bindControls() {
  $$("#posGrid button").forEach((b) => b.addEventListener("click", () => save({ position: b.dataset.pos })));
  $$(".seg[data-key]").forEach((seg) => {
    seg.addEventListener("click", (e) => {
      const b = e.target.closest("button");
      if (b) save({ [seg.dataset.key]: b.value });
    });
  });
  $$('input[type="checkbox"][data-key]').forEach((cb) => {
    cb.addEventListener("change", () => save({ [cb.dataset.key]: cb.checked }));
  });
  const offset = $("#offset");
  offset.addEventListener("change", () => save({ offset_x: parseInt(offset.value || "0", 10) }));
  $$(".num button").forEach((b) =>
    b.addEventListener("click", () => {
      offset.value = (parseInt(offset.value || "0", 10) + parseInt(b.dataset.step, 10)).toString();
      save({ offset_x: parseInt(offset.value, 10) });
    }),
  );
  $("#refreshMin").addEventListener("change", (e) => save({ refresh_minutes: parseInt(e.target.value, 10) }));
  // AirPods 連線動畫 (2.0.4, Windows): preview any model's pop-up with sample levels.
  $("#podsModel").innerHTML = PODS_MODELS.map(([v, name]) => `<option value="${v}">${name}</option>`).join("");
  $("#podsModel").value = "pro2";
  $("#podsPreview").addEventListener("click", () => invoke("pods_preview", { model: $("#podsModel").value }));

  $("#language").innerHTML = LANGS.map(([v, name]) => `<option value="${v}">${name}</option>`).join("");
  $("#language").addEventListener("change", (e) => save({ language: e.target.value }));
  bindMaterial();
  $("#widgetsToggle").addEventListener("change", async (e) => {
    const show = e.target.checked;
    try {
      toast(tb(await invoke("set_widgets", { show })));
    } catch (err) {
      toast(tb(String(err)));
    }
    state = await invoke("get_state");
    renderAll();
  });
  $("#refresh").addEventListener("click", () => {
    invoke("refresh_quotas");
    $("#refresh").disabled = true;
  });
  $("#quit").addEventListener("click", () => invoke("quit"));
  $("#updateBtn").addEventListener("click", () =>
    invoke(state.update?.state === "ready" ? "install_update" : "check_update"),
  );
  document.addEventListener("click", (e) => {
    const c = e.target.closest("[data-connect]");
    if (c) {
      invoke("connect_account", { agent: c.dataset.connect });
      toast(t("請在跳出的視窗中登入"));
      return;
    }
    if (e.target.closest("[data-allow]")) {
      invoke("allow_antigravity").then((ok) => ok && toast(t("已允許，正在讀取…")), (err) => toast(tb(String(err))));
      return;
    }
    if (e.target.closest("[data-refresh]")) {
      invoke("refresh_quotas");
      toast(t("正在重新偵測…"));
      return;
    }
    const d = e.target.closest("[data-disconnect]");
    if (d) invoke("disconnect_account", { agent: d.dataset.disconnect });
  });
  $("#clearAccounts").addEventListener("click", () => {
    invoke("clear_accounts");
    toast(t("已清除登入資料"));
  });
  bindAccount();
  $("#reloadLog").addEventListener("click", loadLog);
  $("#copyDiag").addEventListener("click", copyDiag);
  $("#openReport").addEventListener("click", () => invoke("open_report"));
}

function syncControls() {
  $$(".seg[data-key]").forEach((seg) => {
    $$("button", seg).forEach((b) => b.setAttribute("aria-pressed", String(config[seg.dataset.key] === b.value)));
  });
  $$('input[type="checkbox"][data-key]').forEach((cb) => (cb.checked = !!config[cb.dataset.key]));
  syncPosition();
  if (document.activeElement !== $("#offset")) $("#offset").value = config.offset_x;
  $("#refreshMin").value = String(config.refresh_minutes);
  $("#language").value = config.language || "auto";
  syncMaterial();
  $("#widgetsToggle").checked = !!state.placement.widgets;
}

// ───────── 背景材質 ─────────
const MAT_DESC = {
  default: "原本的深色／淺色面板，跟著上面的主題切換。",
  frosted: "毛玻璃：後方的桌面會變模糊、透出原本的顏色，文字顏色跟著主題。",
  liquid: "液態玻璃：完全透明、不模糊，只有邊緣的高光和折射色；文字放在淡淡的玻璃卡片上。",
  color: "純色：選一個顏色和不透明度，文字會自動選擇深色或淺色。",
  gradient: "漸層：選一組配色，或自訂兩個顏色和角度。",
  metal: "液態金屬：拋光金屬的光澤，面板打開時高光會緩慢流動。",
};
const mat = () => ({ kind: "default", color: "#3d8bff", opacity: 85, gradient: "aurora", colors: ["#5b8cff", "#c86bff"], angle: 135, metal: "silver", tint: 20, ...(config.material || {}) });
// Preview while dragging a slider; save when it is let go.
let matDraft = null;
function saveMaterial(patch, { draft = false } = {}) {
  const m = { ...mat(), ...patch };
  if (draft) {
    matDraft = m;
    previewMaterial(m);
    return;
  }
  matDraft = null;
  save({ material: m });
  syncMaterial();
}
function scopeMaterial(el, m) {
  applyMaterial(m, { theme: config.theme, target: el });
  el.classList.toggle("light", !prefersDark(config.theme));
  if (osBlurs(m)) el.dataset.simblur = "1";
  else delete el.dataset.simblur;
}
function previewMaterial(m) {
  scopeMaterial($("#matScope"), m);
  $("#matOpVal").textContent = `${m.opacity}%`;
  $("#matAngleVal").textContent = `${m.angle}°`;
  $("#matTintVal").textContent = `${m.tint}%`;
}
/** Tiles and swatches (rebuilt when the language changes). */
function buildMaterialUI() {
  $("#matTiles").innerHTML = KINDS.map(
    ([k, name]) => `<button class="mt" role="radio" data-kind="${k}"><span class="mt-wall"><span class="mt-scope mp-scope"><span class="mt-chip surface"></span></span></span>${t(name)}</button>`,
  ).join("");
  $("#matGrads").innerHTML =
    Object.entries(GRADIENTS)
      .map(([id, g]) => `<button class="sw-btn" data-grad="${id}"><i style="background:linear-gradient(135deg,${g.stops.join(",")})"></i>${t(g.name)}</button>`)
      .join("") + `<button class="sw-btn" data-grad="custom"><i>＋</i>${t("自訂")}</button>`;
  $("#matMetals").innerHTML = Object.entries(METALS)
    .map(([id, m]) => `<button class="sw-btn" data-metal="${id}"><i style="background:linear-gradient(135deg,${m.stops.join(",")})"></i>${t(m.name)}</button>`)
    .join("");
}
function bindMaterial() {
  buildMaterialUI();
  $("#matTile").outerHTML = aiTile("claude");
  $("#matTiles").addEventListener("click", (e) => {
    const t = e.target.closest("[data-kind]");
    if (t) saveMaterial({ kind: t.dataset.kind });
  });
  $("#matGrads").addEventListener("click", (e) => {
    const b = e.target.closest("[data-grad]");
    if (b) saveMaterial({ gradient: b.dataset.grad });
  });
  $("#matMetals").addEventListener("click", (e) => {
    const b = e.target.closest("[data-metal]");
    if (b) saveMaterial({ metal: b.dataset.metal });
  });
  const live = (id, key, parse) => {
    const el = $(id);
    el.addEventListener("input", () => saveMaterial(key(parse(el.value)), { draft: true }));
    el.addEventListener("change", () => saveMaterial(key(parse(el.value))));
  };
  live("#matColor", (v) => ({ color: v }), String);
  live("#matOpacity", (v) => ({ opacity: v }), (v) => parseInt(v, 10));
  live("#matAngle", (v) => ({ angle: v }), (v) => parseInt(v, 10));
  live("#matTint", (v) => ({ tint: v }), (v) => parseInt(v, 10));
  live("#matC1", (v) => ({ colors: [v, (matDraft || mat()).colors[1]] }), String);
  live("#matC2", (v) => ({ colors: [(matDraft || mat()).colors[0], v] }), String);
}
function syncMaterial() {
  const m = matDraft || mat();
  $$("#matTiles .mt").forEach((t) => {
    const k = t.dataset.kind;
    t.setAttribute("aria-checked", String(m.kind === k));
    // Each tile shows its material with the current colour / gradient / metal.
    scopeMaterial($(".mt-scope", t), { ...m, kind: k });
  });
  $$(".mo").forEach((el) => (el.hidden = !el.dataset.mat.split(" ").includes(m.kind)));
  $("#matCustom").hidden = m.gradient !== "custom";
  $$("#matGrads [data-grad]").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.grad === m.gradient)));
  $$("#matMetals [data-metal]").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.metal === m.metal)));
  $("#matDesc").textContent = t(MAT_DESC[m.kind] || "");
  const set = (id, v) => document.activeElement !== $(id) && ($(id).value = v);
  set("#matColor", m.color);
  set("#matOpacity", m.opacity);
  set("#matAngle", m.angle);
  set("#matTint", m.tint);
  set("#matC1", m.colors[0]);
  set("#matC2", m.colors[1]);
  previewMaterial(m);
}

// ───────── 自動更新 ─────────
function renderUpdate() {
  const u = state.update || { state: "idle" };
  const v = u.version ? `v${u.version}` : "";
  $("#updateSwitch").hidden = !state.updater;
  $("#updateDesc").textContent = state.updater
    ? t("有新版本時，開啟 DW Bar 就會自動下載並安裝。")
    : state.appstore
      ? t("Mac App Store 版會由 App Store 自動更新。")
      : state.platform === "windows"
      ? t("Microsoft Store 版會由商店自動更新。")
      : t("這個版本不支援自動更新。");
  const text = {
    checking: t("正在檢查更新…"),
    none: t("目前已是最新版本（v{version}）", { version: state.version }),
    downloading: t("正在下載 {v}…", { v }),
    ready: t("{v} 已下載完成", { v }),
    installing: t("正在安裝 {v}…", { v }),
    error: t("暫時無法檢查更新，稍後會自動再試"),
  }[u.state] || t("目前版本 v{version}", { version: state.version });
  $("#updateStatus").textContent = state.updater ? text : "";
  $("#updateStatus").title = u.error || "";
  const btn = $("#updateBtn");
  btn.hidden = !state.updater || ["checking", "downloading", "installing"].includes(u.state);
  btn.textContent = u.state === "ready" ? t("重新啟動並更新") : t("檢查更新");
  btn.classList.toggle("primary", u.state === "ready");
}

// ───────── 位置（九宮格） ─────────
const POSITIONS = {
  taskbar: ["工作列 · 取代天氣", "嵌在工作列裡，跟著工作列移動和自動隱藏；放在哪一側由下方「工作列位置規則」決定。"],
  tl: ["左上 · 懸浮 HUD", "平常只顯示最需要注意的一個 AI，點一下展開全部，2 分鐘沒操作就收回。"],
  t: ["正上方 · 懸浮 HUD", "橫向排列在螢幕上緣中央。"],
  tr: ["右上 · 懸浮 HUD", "平常只顯示最需要注意的一個 AI，點一下展開全部，2 分鐘沒操作就收回。"],
  l: ["左側 · 懸浮 HUD", "直向排列在螢幕左緣中央。"],
  r: ["右側 · 懸浮 HUD", "直向排列在螢幕右緣中央。"],
  bl: ["左下 · 懸浮 HUD", "平常只顯示最需要注意的一個 AI，點一下展開全部，2 分鐘沒操作就收回。"],
  b: ["正下方 · 懸浮 HUD", "橫向排列在工作列正上方中央。"],
  br: ["右下 · 懸浮 HUD", "平常只顯示最需要注意的一個 AI，點一下展開全部，2 分鐘沒操作就收回。"],
};
const SLOT_DESC = {
  auto: "圖示置中時放在工作列最左邊（原生天氣的位置）；圖示靠左時自動移到系統匣左邊，不會蓋到開始按鈕。",
  left: "一律放在工作列最左邊。",
  tray: "一律放在系統匣（時鐘）左邊。",
};

const onWindows = () => (state?.platform || "windows") === "windows";

function syncPosition() {
  const pos = config.position || "taskbar";
  if (!onWindows()) {
    // macOS: no taskbar — the centre cell floats just above the Dock.
    POSITIONS.taskbar = ["Dock 上方 · 懸浮膠囊", "懸浮在 Dock 正上方中央，跟著你切換的每個桌面空間。"];
    POSITIONS.b = ["正下方 · 懸浮 HUD", "橫向排列在 Dock 正上方中央。"];
  }
  $$("#posGrid button").forEach((b) => {
    const on = b.dataset.pos === pos;
    b.setAttribute("aria-checked", String(on));
    b.classList.toggle("on", on);
    b.setAttribute("aria-label", t(POSITIONS[b.dataset.pos][0]));
  });
  $("#posTitle").textContent = t(POSITIONS[pos][0]);
  $("#posDesc").textContent = t(POSITIONS[pos][1]);
  $("#taskbarRules").hidden = pos !== "taskbar" || !onWindows();
  $("#slotDesc").textContent = t(SLOT_DESC[config.slot] || "");
}

// ───────── 用量 ─────────
/** "15:20 重置 · 還有 1 小時 20 分" for one window ("" when it has no reset time). */
function resetLine(w) {
  if (resetPassed(w)) return t("已重置 · 等待更新");
  return w.resets_at ? t("{time} 重置 · 還有 {left}", { time: resetText(w.resets_at), left: untilText(w.resets_at) }) : "";
}

function connectButton(agent, primary = true) {
  const a = AGENTS[agent];
  return `<button class="btn${primary ? " primary" : ""}" data-connect="${agent}">${a.button ? t(a.button) : t("連結 {account}", { account: t(a.account) })}</button>`;
}

function renderUsage() {
  const cards = $("#cards");
  const shown = state.quotas.filter((q) => q.installed);
  $("#refresh").disabled = state.refreshing;
  $("#refresh").textContent = state.refreshing ? t("更新中…") : t("立即更新");
  const newest = Math.max(0, ...state.quotas.filter((q) => q.ok).map((q) => q.updated));
  $("#usageHint").textContent = newest
    ? t("上次更新 {time}，每 {n} 分鐘自動更新。", { time: new Date(newest * 1000).toLocaleTimeString(locale(), { hour12: false }), n: config.refresh_minutes })
    : state.refreshing ? t("正在讀取各家 AI 的額度…") : "";
  if (!shown.length) {
    cards.innerHTML = state.refreshing && !state.quotas.length
      ? `<div class="empty">${t("正在偵測…")}</div>`
      : `<article class="card welcome">
          <b>${t("連結你的 AI 帳號")}</b>
          <p>${t("登入後，工作列就會顯示 5 小時與每週額度。登入是在官方網站上完成，DW Bar 不會看到你的密碼。")}</p>
          <div class="acts">${Object.keys(AGENTS).filter((id) => id !== "dw" && !AGENTS[id].local).map((id, i) => connectButton(id, i === 0)).join("")}</div>
        </article>`;
    return;
  }
  cards.innerHTML = shown
    .map((q) => {
      let body;
      let num = "";
      if (q.ok && q.windows.length) {
        const big = bigNumber(q);
        num = `<b class="bignum${big.blocked ? " off" : ""}" title="${escapeHtml(t("{label} 剩餘", { label: big.label }))}">${big.value}<small>%</small></b>`;
        const blocked = gauge(q).blocked ? `<div class="card-blocked">${escapeHtml(t("每週額度已用完，要等每週重置後才能再用"))}</div>` : "";
        // Every window's reset time, labelled.
        const resets = q.windows
          .map((w) => [w, resetLine(w)])
          .filter(([, r]) => r)
          .map(([w, r]) => `<li><span>${escapeHtml(windowLabel(w))}</span>${escapeHtml(r)}</li>`)
          .join("");
        body = `${blocked}${quotaBars(q)}${resets ? `<ul class="resets">${resets}</ul>` : ""}`;
      } else if (q.ok) {
        num = `<b class="bignum bal">${escapeHtml(tb(q.balance) || "—")}</b>`;
        body = "";
      } else {
        const cta = AGENTS[q.agent]?.local
          ? `<button class="btn" data-refresh>${t("重新偵測")}</button>`
          : q.connected
            ? `<button class="btn" data-connect="${q.agent}">${t("重新登入")}</button>`
            : connectButton(q.agent);
        body = `<div class="notice">${escapeHtml(tb(q.notice) || t("沒有資料"))}</div><div class="acts">${cta}</div>`;
      }
      const src = q.source === "account" ? t("帳號") : q.source === "cli" ? t("命令列") : q.device ? q.device : "";
      const meta = [
        `<span>${t("餘額")} <b>${q.balance ? escapeHtml(tb(q.balance)) : "—"}</b></span>`,
        src && `<span class="src">${t("來源")} ${escapeHtml(src)}</span>`,
      ].filter(Boolean).join("");
      return `<article class="card">
        <div class="card-head">${aiTile(q.agent)}
          <div class="card-name"><b>${escapeHtml(q.name)}${q.plan ? `<span class="chip" title="${escapeHtml(t("方案"))}">${escapeHtml(q.plan)}</span>` : ""}</b><span>${escapeHtml(q.account || "")}</span></div>
          ${num}</div>
        ${body}
        <div class="meta">${meta}</div>
      </article>`;
    })
    .join("");
}

/** Sidebar: the AI with the least usable quota, as one bar. */
function renderLowest() {
  const ok = state.quotas.filter((q) => q.installed && q.ok && q.windows.length);
  const box = $("#lowest");
  if (!ok.length) {
    box.hidden = true;
    return;
  }
  const q = [...ok].sort((a, b) => (gauge(a).effective ?? 101) - (gauge(b).effective ?? 101))[0];
  const g = gauge(q);
  const main = shortWin(q) || longWin(q) || q.windows[0];
  const n = Math.round(g.effective ?? 0);
  box.hidden = false;
  $("#lowestName").textContent = t("最低剩餘 · {name}", { name: q.name });
  const bar = $("#lowestBar");
  bar.className = "lv-" + (g.blocked ? "off" : level(n));
  bar.style.width = `${n}%`;
  const when = resetPassed(main) ? t("已重置") : main.resets_at ? t("{left}後重置", { left: untilText(main.resets_at) }) : "";
  $("#lowestLine").textContent = when ? `${n}% · ${when}` : `${n}%`;
}

// ───────── AI 帳號 ─────────
function renderAgents() {
  const box = $("#agentRows");
  if (box.dataset.built !== "1") {
    box.innerHTML = Object.entries(AGENTS)
      .filter(([id]) => id !== "dw")
      .map(([id, a]) => `<div class="row agent" data-agent="${id}">
        ${aiTile(id)}
        <div class="lbl">
          <b>${a.name}</b>
          <span class="acct"></span>
          <span class="where"></span>
          <details${a.cli ? "" : " hidden"}><summary>${t("進階：指定命令列工具路徑")}</summary>
            <input class="path" placeholder="${escapeHtml(t("選填，例如 C:\\Users\\你\\.local\\bin\\{exe}.exe", { exe: id === "claude" ? "claude" : "codex" }))}" spellcheck="false" />
          </details>
        </div>
        <div class="acts col"><span class="link-btn"></span>
          <label class="switch" title="${t("在工作列顯示")}"><input type="checkbox" /><i></i></label></div>
      </div>`)
      .join("");
    $$(".row", box).forEach((row) => {
      const id = row.dataset.agent;
      $('input[type="checkbox"]', row).addEventListener("change", (e) =>
        save({ [id]: { ...config[id], enabled: e.target.checked } }),
      );
      $(".path", row).addEventListener("change", (e) =>
        save({ [id]: { ...config[id], custom_path: e.target.value.trim() || null } }),
      );
    });
    box.dataset.built = "1";
  }
  $$(".row", box).forEach((row) => {
    const id = row.dataset.agent;
    const a = AGENTS[id];
    const q = state.quotas.find((x) => x.agent === id);
    const c = config[id];
    $('input[type="checkbox"]', row).checked = c.enabled;
    const path = $(".path", row);
    if (document.activeElement !== path) path.value = c.custom_path || "";
    // The Mac App Store version can't run other apps' command-line tools.
    $("details", row).hidden = !a.cli || state.appstore;
    const acct = $(".acct", row);
    if (a.local) {
      acct.innerHTML = q?.ok
        ? `<i class="dot ok"></i>${q.device ? escapeHtml(fromText(q)) : t("正在讀取 Antigravity")}${q.account ? `（${escapeHtml(q.account)}）` : ""}`
        : `<i class="dot"></i>${escapeHtml(state.antigravity_locked ? t("按「允許讀取」一次，之後打開 Antigravity 時就會自動讀取，不需要登入") : t(a.site))}`;
      $(".link-btn", row).innerHTML = state.antigravity_locked && !q?.ok ? `<button class="btn primary" data-allow="${id}">${t("允許讀取")}</button>` : "";
    } else if (c.connected) {
      acct.innerHTML = `<i class="dot ok"></i>${escapeHtml(t("已連結 {account}", { account: t(a.account) }))}${q?.account ? `（${escapeHtml(q.account)}）` : ""}`;
      $(".link-btn", row).innerHTML = `<button class="btn" data-disconnect="${id}">${t("中斷連結")}</button>`;
    } else {
      acct.innerHTML = `<i class="dot"></i>${escapeHtml(t("尚未連結 {account}（{site}）", { account: t(a.account), site: t(a.site) }))}`;
      $(".link-btn", row).innerHTML = connectButton(id);
    }
    const found = [q?.app && t("桌面 App"), q?.cli && t("命令列工具")].filter(Boolean);
    $(".where", row).textContent = found.length
      ? t("這台電腦上有：{list}", { list: found.join(t("、")) })
      : t("這台電腦上沒有偵測到它的 App，連結帳號就能顯示用量。");
  });
}

// ───────── 診斷 ─────────
function renderDiag() {
  const p = state.placement;
  const rect = (r) => (r ? `${r.left}, ${r.top} → ${r.right}, ${r.bottom}（${r.right - r.left}×${r.bottom - r.top}）` : "—");
  const rows = [
    ["版本", state.version],
    ["工作列", t(p.found_taskbar ? "已找到" : "找不到（Explorer 未就緒？）")],
    ["工作列對齊", t(p.centered ? "置中" : "靠左")],
    ["小工具按鈕", t(p.widgets ? "顯示" : "隱藏")],
    ["附著方式", t(p.embedded ? "嵌入工作列" : p.fallback ? "浮貼（嵌入被拒，已自動改用）" : "浮貼")],
    ["縮放", p.scale ? `${Math.round(p.scale * 100)}%` : "—"],
    ["工作列範圍", rect(p.taskbar)],
    ["膠囊範圍", rect(p.capsule)],
    ["全螢幕", t(state.fullscreen ? "是（膠囊已隱藏）" : "否")],
    ["設定檔", state.config_path],
    ["紀錄檔", state.log_path],
    ["線上規則", state.rules_version ? `v${state.rules_version}` : t("內建")],
  ];
  $("#kv").innerHTML = rows.map(([k, v]) => `<dt>${t(k)}</dt><dd>${escapeHtml(String(v))}</dd>`).join("");
  $("#placeHint").textContent = p.fallback ? t("Windows 拒絕了嵌入，目前改用「浮貼在上方」。") : "";
}

async function loadLog() {
  const lines = await invoke("read_log", { lines: 200 });
  const log = $("#log");
  log.textContent = lines.join("\n") || t("（還沒有紀錄）");
  log.scrollTop = log.scrollHeight;
}

async function copyDiag() {
  const lines = await invoke("read_log", { lines: 80 });
  const kv = $$("#kv dt").map((dt) => `${dt.textContent}: ${dt.nextElementSibling.textContent}`);
  const text = [t("DW Bar 診斷"), ...kv, "", ...lines].join("\n");
  try {
    await navigator.clipboard.writeText(text);
    toast(t("已複製"));
  } catch {
    toast(t("無法存取剪貼簿"));
  }
}

// ───────── misc ─────────
function escapeHtml(s) {
  return String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
}

// ───────── 帳號 (DW Bar account) ─────────
const PROVIDER_NAME = { google: "Google", apple: "Apple" };
/** What a sign-in / account error code means. "" = nothing worth saying. */
function accountError(code) {
  if (!code || code === "cancelled") return "";
  const known = {
    not_configured: "登入暫時無法使用",
    network: "連不到 DW Bar 伺服器，請檢查網路後再試一次。",
    timeout: "等太久沒有完成登入，請再試一次。",
    access_denied: "登入被取消了。",
    browser: "打不開瀏覽器，請確認已設定預設瀏覽器。",
    busy: "已經有一個登入正在進行。",
    signed_out: "登入已過期，請重新登入。",
    rate_limited: "太頻繁了，請稍後再試。",
  };
  return known[code] ? t(known[code]) : t("登入失敗（{code}）", { code });
}

function bindAccount() {
  $$("[data-signin]").forEach((b) =>
    b.addEventListener("click", async () => {
      const provider = b.dataset.signin;
      try {
        state = await invoke("account_sign_in", { provider });
        renderAll();
        toast(t("已登入 DW Bar 帳號"));
      } catch (err) {
        const msg = accountError(String(err));
        if (msg) toast(msg);
        else if (String(err) === "cancelled") toast(t("已取消登入"));
      }
    }),
  );
  $("#acctCancel").addEventListener("click", () => invoke("account_cancel"));
  $("#acctSignOut").addEventListener("click", async () => {
    if (!confirm(t("要登出 DW Bar 帳號嗎？這台電腦上傳的資料會從帳號移除。"))) return;
    state = await invoke("account_sign_out");
    renderAll();
    toast(t("已登出"));
  });
  $("#acctDelete").addEventListener("click", () => {
    $("#delEmail").textContent = state.cloud?.email || "";
    $("#delDialog").returnValue = "";
    $("#delDialog").showModal();
  });
  $("#delDialog").addEventListener("close", async () => {
    if ($("#delDialog").returnValue !== "delete") return;
    try {
      state = await invoke("account_delete");
      renderAll();
      toast(t("帳號已刪除"));
    } catch (err) {
      toast(accountError(String(err)) || t("刪除失敗，請稍後再試"));
    }
  });
  $("#acctDevices").addEventListener("click", async (e) => {
    const b = e.target.closest("[data-remove]");
    if (!b) return;
    const name = b.dataset.name || "";
    if (!confirm(t("要從帳號移除「{name}」嗎？那台裝置要重新登入才會再同步。", { name }))) return;
    try {
      state = await invoke("account_remove_device", { id: b.dataset.remove });
      renderAll();
      toast(t("已移除 {name}", { name }));
    } catch (err) {
      toast(accountError(String(err)) || t("移除失敗，請稍後再試"));
    }
  });
}

const OS_NAME = { windows: "Windows", macos: "macOS", ios: "iOS" };
const deviceGlyph = (d) => (d.os === "ios" || d.kind === "phone" ? (/ipad/i.test(d.name) ? "tablet" : "phone") : d.os === "macos" ? "laptop" : "monitor");

function renderAccount() {
  const c = state.cloud || {};
  $("#acctOut").hidden = !!c.signed_in;
  $("#acctIn").hidden = !c.signed_in;
  const waiting = !!c.signing_in;
  $("#acctBtns").hidden = waiting;
  $("#acctWait").hidden = !waiting;
  if (waiting) $("#acctWaitText").textContent = t("請在瀏覽器完成 {provider} 登入…", { provider: PROVIDER_NAME[c.signing_in] || c.signing_in });
  const err = c.signed_in ? "" : accountError(c.error);
  $("#acctErr").hidden = !err;
  $("#acctErr").textContent = err;
  if (!c.signed_in) return;
  $("#acctEmail").textContent = c.email || t("DW Bar 帳號");
  const methods = (c.providers?.length ? c.providers : [c.method]).filter(Boolean).map((p) => PROVIDER_NAME[p] || p);
  $("#acctMethod").textContent = methods.length ? t("登入方式：{list}", { list: methods.join(t("、")) }) : "";
  $("#acctSync").textContent = c.sync_error
    ? t("上傳失敗（{code}），稍後會自動再試", { code: c.sync_error })
    : c.uploaded
      ? t("這台電腦已同步 · {time}", { time: new Date(c.uploaded * 1000).toLocaleTimeString(locale(), { hour: "2-digit", minute: "2-digit", hour12: false }) })
      : t("等待第一次同步…");
  $("#acctSync").classList.toggle("err", !!c.sync_error);
  const devices = state.remote?.devices || [];
  // Before /api/state answers, this computer is listed on its own.
  const list = devices.length ? devices : [{ id: c.device_id, name: c.device_name, os: state.platform, kind: "computer", this: true, online: true, updated: c.uploaded || 0 }];
  $("#acctDevices").innerHTML = list
    .map((d) => {
      const os = [OS_NAME[d.os] || d.os, d.app_version && `DW Bar ${d.app_version}`].filter(Boolean).join(" · ");
      const recent = !d.this && !d.online && d.battery_fresh; // a phone between its background uploads
      const when = d.this || d.online ? t("在線") : recent ? t("{ago}更新", { ago: agoText(d.updated) }) : d.updated ? t("斷線") : t("還沒有同步");
      const last = d.updated && !d.this && !recent ? ` · ${t("最後更新 {time}", { time: new Date(d.updated * 1000).toLocaleString(locale(), { month: "numeric", day: "numeric", hour: "2-digit", minute: "2-digit", hour12: false }) })}` : "";
      const act = d.this ? `<span class="chip">${escapeHtml(t("這台電腦"))}</span>` : `<button class="btn small" data-remove="${escapeHtml(d.id)}" data-name="${escapeHtml(d.name)}">${escapeHtml(t("移除"))}</button>`;
      return `<div class="row dev">
        <span class="dev-g"><svg viewBox="0 0 100 100" aria-hidden="true"><g class="pc-glyph">${GLYPHS[deviceGlyph(d)]}</g></svg></span>
        <div class="lbl"><b>${escapeHtml(d.name)}</b><span><i class="dot${d.online || d.this ? " ok" : ""}"></i>${escapeHtml(when)}${escapeHtml(last)}</span><span>${escapeHtml(os)}</span></div>
        ${act}</div>`;
    })
    .join("");
}

function renderIconPreview() {
  const box = $("#iconPrev");
  if (box.dataset.built === "1") return;
  const demo = (used5, usedW) => ({ ok: true, windows: [{ period: "five_hour", used_percent: used5 }, { period: "week", used_percent: usedW }] });
  box.innerHTML = Object.keys(AGENTS)
    .filter((id) => id !== "dw")
    .map((id, i) => `<figure><span class="ring">${ringSVG(id, demo((i * 23) % 90, (i * 37) % 80))}</span><figcaption>${AGENTS[id].name}</figcaption></figure>`)
    .join("");
  box.dataset.built = "1";
}

let shownLang = null;
function renderAll() {
  // Changes still waiting to be saved stay on top of the saved snapshot.
  config = Object.assign(structuredClone(state.config), pending);
  const l = setLang(config.language);
  if (l !== shownLang) {
    // Text built once (static HTML, agent rows, material tiles) is redone in the new language.
    shownLang = l;
    localizePage();
    $("#agentRows").dataset.built = "";
    buildMaterialUI();
    renderWidgets(state, { relabel: true });
  }
  // Hide options that only exist on Windows (taskbar rules, the weather widget, …).
  $$("[data-os=windows]").forEach((el) => {
    if (!onWindows()) el.hidden = true;
  });
  // Wording that names the taskbar / Start menu is swapped for the Mac's Dock / Applications.
  if (!onWindows()) {
    $("#posHint").textContent = t("九宮格八向定位：中間是 Dock 上方，其他位置會變成懸浮膠囊。");
    $("#themeHint").textContent = t("跟隨系統會依 macOS 的深色／淺色模式切換。");
    $("#autostartNote").textContent = t("macOS 還沒允許。到「系統設定 → 一般 → 登入項目」把 DW Bar 打開，登入後就會自動啟動。");
    $("#quitDesc").textContent = t("關閉膠囊與背景更新。之後可從「應用程式」檔案夾或 Launchpad 再開啟。");
  }
  if (state.appstore) $("#refreshHint").textContent = t("多久向各家讀一次用量。");
  applyTheme(config.theme);
  applyIconStyle(config.icon_style);
  const bat = config.gauge_style === "battery";
  $("#legendBattery").hidden = !bat;
  $("#legendRings").hidden = bat;
  if (bat) $("#legendBat").innerHTML = batterySVG({ ok: true, windows: [{ period: "five_hour", used_percent: 36 }, { period: "week", used_percent: 45 }] });
  $("#ver").textContent = "v" + state.version;
  $("#autostartNote").hidden = !state.autostart_blocked;
  renderUpdate();
  syncControls();
  renderUsage();
  renderLowest();
  renderAgents();
  renderIconPreview();
  renderAccount();
  renderDiag();
  renderBar();
  renderWidgets(state);
}

$("#legendRing").innerHTML = ringSVG("dw", { windows: [{ period: "five_hour", used_percent: 32 }, { period: "week", used_percent: 55 }] });
bindControls();
initWidgets({ toast: (s) => toast(s) });
listen("state", (e) => {
  // Don't clobber an edit that is about to be saved (or being saved) with an older snapshot.
  if (saveTimer || saving) return;
  state = e.payload;
  renderAll();
});
// Keep the countdowns (and windows whose reset has passed) current on the usage page.
setInterval(() => {
  if (!state || !config || saveTimer) return;
  renderLowest();
  if ($("#page-usage").classList.contains("on")) renderUsage();
}, 30000);
invoke("get_state").then((s) => {
  state = s;
  renderAll();
  goto(location.hash.slice(1) || "usage");
});

// ───────── 工作列內容 (custom capsule layout) ─────────
const ICONS = {
  device: [["auto", "自動"], ["monitor", "螢幕"], ["laptop", "筆電"], ["phone", "手機"], ["headphones", "耳機"], ["mouse", "滑鼠"], ["keyboard", "鍵盤"], ["gamepad", "手把"], ["letter", "文字首字"], ["custom", "自己的圖片"], ["none", "不顯示"]],
  ai: [["auto", "官方圖示"], ["letter", "字母"], ["custom", "自己的圖片"], ["none", "不顯示"]],
  logo: [["auto", "DW Bar 標誌"], ["letter", "文字首字"], ["custom", "自己的圖片"], ["none", "不顯示"]],
};
const NUMBERS = {
  device: [["follow", "跟著「顯示百分比」"], ["on", "顯示"], ["off", "不顯示"]],
  ai: [["follow", "跟著「顯示百分比」"], ["on", "顯示（5 小時）"], ["weekly", "顯示每週"], ["off", "不顯示"]],
};
const KIND_NAME = { device: "裝置", ai: "AI", logo: "Logo", split: "新膠囊", widget: "小工具", divider: "分隔線" };

const barItems = () => (config.bar?.custom ? config.bar.items.map((i) => ({ ...blank(i.kind), ...i })) : defaultItems({ ...state, config }));
function saveBar(items, custom = true) {
  save({ bar: { custom, items } });
  renderBar();
}

const opt = (list, value) => list.map(([v, label]) => `<option value="${v}"${v === value ? " selected" : ""}>${escapeHtml(t(label))}</option>`).join("");

/** Which device or AI a block shows. Saved ids that can't be seen right now stay listed. */
function idSelect(it) {
  if (it.kind === "ai") {
    const list = Object.keys(AGENTS).filter((a) => a !== "dw").map((a) => {
      const q = state.quotas.find((x) => x.agent === a);
      return [a, AGENTS[a].name + (q?.installed ? "" : ` ${t("（未偵測到）")}`)];
    });
    return `<select data-f="id" aria-label="${escapeHtml(t("AI"))}">${list.map(([v, n]) => `<option value="${v}"${v === it.id ? " selected" : ""}>${escapeHtml(n)}</option>`).join("")}</select>`;
  }
  const list = [["this", t("這台電腦") + (state.battery ? "" : ` ${t("（沒有電池）")}`)]];
  for (const d of state.devices || []) list.push([d.id, `${d.name} · ${d.percent}%`]);
  if (!list.some(([v]) => v === it.id)) list.push([it.id, `${it.label || t("藍牙裝置")} ${t("（未連線）")}`]);
  return `<select data-f="id" aria-label="${escapeHtml(t("裝置"))}">${list.map(([v, n]) => `<option value="${escapeHtml(v)}"${v === it.id ? " selected" : ""}>${escapeHtml(n)}</option>`).join("")}</select>`;
}

/** Which saved 小工具 a widget block shows (one that is gone stays listed). */
function widgetSelect(it) {
  const list = barWidgetOptions(state);
  if (!list.some(([v]) => v === it.id)) list.push([it.id, t("（已刪除的小工具）")]);
  return `<select data-f="id" aria-label="${escapeHtml(t("小工具"))}">${list.map(([v, n]) => `<option value="${escapeHtml(v)}"${v === it.id ? " selected" : ""}>${escapeHtml(n)}</option>`).join("")}</select>`;
}

function blockRow(it, i, n) {
  const k = it.kind;
  const head = k === "device" || k === "ai" ? idSelect(it) : `<b>${escapeHtml(t(KIND_NAME[k]))}</b>`;
  const acts = `<span class="blk-acts">
      <button class="ico" data-mv="-1" ${i === 0 ? "disabled" : ""} aria-label="${escapeHtml(t("往前"))}" title="${escapeHtml(t("往前"))}">↑</button>
      <button class="ico" data-mv="1" ${i === n - 1 ? "disabled" : ""} aria-label="${escapeHtml(t("往後"))}" title="${escapeHtml(t("往後"))}">↓</button>
      <button class="ico" data-del aria-label="${escapeHtml(t("刪除"))}" title="${escapeHtml(t("刪除"))}">✕</button></span>`;
  if (k === "split") {
    return `<div class="row blk split" data-i="${i}"><span class="blk-kind">${escapeHtml(t("新膠囊"))}</span><div class="blk-main"><div class="blk-top"><span class="split-line">${escapeHtml(t("從這裡開始另一顆膠囊"))}</span>${acts}</div></div></div>`;
  }
  if (k === "divider") {
    return `<div class="row blk" data-i="${i}"><span class="blk-kind">${escapeHtml(t("分隔線"))}</span><div class="blk-main"><div class="blk-top"><span class="split-line">${escapeHtml(t("膠囊裡的一條細線 ｜"))}</span>${acts}</div></div></div>`;
  }
  if (k === "widget") {
    const label = `<label>${escapeHtml(t("文字"))}<input type="text" data-f="label" maxlength="24" value="${escapeHtml(it.label)}" placeholder="${escapeHtml(t("（自動）"))}"></label>`;
    return `<div class="row blk" data-i="${i}"><span class="blk-kind">${escapeHtml(t("小工具"))}</span>
      <div class="blk-main"><div class="blk-top">${widgetSelect(it)}${acts}</div><div class="blk-opts">${label}</div></div></div>`;
  }
  const opts = [
    `<label>${escapeHtml(t("圖示"))}<select data-f="icon">${opt(ICONS[k], it.icon)}</select></label>`,
    it.icon === "custom"
      ? `<span class="pick">${it.image ? `<img src="${escapeHtml(it.image)}" alt="">` : ""}<button class="btn small" data-pick>${escapeHtml(t(it.image ? "換圖片…" : "選擇圖片…"))}</button></span>`
      : "",
    NUMBERS[k] ? `<label>${escapeHtml(t("數字"))}<select data-f="number">${opt(NUMBERS[k], it.number)}</select></label>` : "",
    k !== "logo" ? `<label class="chk"><input type="checkbox" data-f="ring" ${it.ring ? "checked" : ""}>${escapeHtml(t("圓環"))}</label>` : "",
    k === "device" ? `<label class="chk"><input type="checkbox" data-f="charging" ${it.charging ? "checked" : ""}>${escapeHtml(t("充電標誌"))}</label>` : "",
    `<label>${escapeHtml(t("文字"))}<input type="text" data-f="label" maxlength="24" value="${escapeHtml(it.label)}" placeholder="${escapeHtml(t("（不顯示）"))}"></label>`,
  ].join("");
  return `<div class="row blk" data-i="${i}"><span class="blk-kind">${escapeHtml(t(KIND_NAME[k]))}</span>
    <div class="blk-main"><div class="blk-top">${head}${acts}</div><div class="blk-opts">${opts}</div></div></div>`;
}

let previewReady = false;
function renderBar() {
  if (!state) return;
  const custom = !!config.bar?.custom;
  $("#barCustom").checked = custom;
  $("#barEditor").classList.toggle("off", !custom);
  const items = barItems();
  // Don't rebuild the list under the cursor while a text box is being typed in.
  const typing = document.activeElement?.closest?.("#barItems") && document.activeElement.type === "text";
  if (!typing) {
    $("#barItems").innerHTML = items.length
      ? items.map((it, i) => blockRow(it, i, items.length)).join("")
      : `<div class="row"><span class="lbl"><span>${escapeHtml(t("膠囊是空的。按下面的按鈕加入區塊。"))}</span></span></div>`;
    $$("#barItems select, #barItems input, #barItems button").forEach((el) => (el.disabled = el.disabled || !custom));
  }
  $("#barDevHint").textContent = (state.devices || []).length
    ? t("找到 {n} 個有電量的藍牙裝置。", { n: state.devices.length })
    : t("沒找到有電量的藍牙裝置。耳機、滑鼠、鍵盤連上後會出現在「裝置」的選單裡。");
  postPreview();
}

function postPreview() {
  const frame = $("#barPrev");
  if (!previewReady || !frame?.contentWindow) return;
  // The capsule as it will look, edits not saved yet included. Demo numbers fill in the
  // AIs that have no reading, so every block can be seen before it is linked.
  const demo = (agent, i) => ({ agent, name: AGENTS[agent]?.name || agent, installed: true, ok: true, windows: [{ period: "five_hour", used_percent: (i * 29 + 18) % 90, label: "5 小時" }, { period: "week", used_percent: (i * 17 + 12) % 70, label: "每週" }] });
  const quotas = Object.keys(AGENTS).filter((a) => a !== "dw").map((a, i) => {
    const q = state.quotas.find((x) => x.agent === a);
    return q?.installed && q.ok ? q : demo(a, i);
  });
  const battery = state.battery || { percent: 80, charging: true };
  frame.contentWindow.postMessage({ type: "dwbar-preview", state: { ...state, config, quotas, battery } }, location.origin);
}
window.addEventListener("message", (e) => {
  if (e.origin !== location.origin || e.data?.type !== "dwbar-preview-ready") return;
  previewReady = true;
  postPreview();
});

let pickIndex = -1;
function bindBar() {
  $("#barCustom").addEventListener("change", (e) => {
    // Switching it on starts from what the capsule shows now.
    const items = e.target.checked && !(config.bar?.items || []).length ? defaultItems({ ...state, config }) : config.bar?.items || [];
    saveBar(items, e.target.checked);
  });
  $("#barReset").addEventListener("click", () => {
    if (!confirm(t("要把工作列內容還原成預設嗎？你加的區塊和圖片會刪掉。"))) return;
    saveBar([], false);
  });
  $$(".baradd [data-add]").forEach((b) =>
    b.addEventListener("click", () => {
      const kind = b.dataset.add;
      const items = barItems();
      if (kind === "widget" && !barWidgetOptions(state).length) {
        toast(t("先到「小工具」頁新增一個倒數日、QR／條碼、時鐘、番茄鐘或年度進度"));
        return;
      }
      if (kind === "widget") {
        const opts = barWidgetOptions(state);
        const free = opts.find(([id]) => !items.some((i) => i.kind === "widget" && i.id === id)) || opts[0];
        items.push(blank("widget", free[0]));
        return saveBar(items);
      }
      const id = kind === "device" ? (state.devices?.[0]?.id ?? "this") : kind === "ai" ? (state.quotas.find((q) => q.installed && !items.some((i) => i.kind === "ai" && i.id === q.agent))?.agent ?? "claude") : "";
      items.push(blank(kind, id));
      saveBar(items);
    }),
  );
  const box = $("#barItems");
  box.addEventListener("click", (e) => {
    const row = e.target.closest(".blk");
    if (!row) return;
    const i = +row.dataset.i;
    const items = barItems();
    const mv = e.target.closest("[data-mv]");
    if (mv) {
      const j = i + +mv.dataset.mv;
      if (j < 0 || j >= items.length) return;
      [items[i], items[j]] = [items[j], items[i]];
      return saveBar(items);
    }
    if (e.target.closest("[data-del]")) {
      items.splice(i, 1);
      return saveBar(items);
    }
    if (e.target.closest("[data-pick]")) {
      pickIndex = i;
      $("#barFile").value = "";
      $("#barFile").click();
    }
  });
  box.addEventListener("change", (e) => {
    const el = e.target.closest("[data-f]");
    const row = e.target.closest(".blk");
    if (!el || !row) return;
    const items = barItems();
    const it = items[+row.dataset.i];
    const f = el.dataset.f;
    it[f] = el.type === "checkbox" ? el.checked : el.value;
    if (f === "id" && it.kind === "device" && it.id !== "this") it.name = (state.devices || []).find((d) => d.id === it.id)?.name || "";
    if (f === "icon" && it.icon === "custom" && !it.image) {
      pickIndex = +row.dataset.i;
      $("#barFile").value = "";
      $("#barFile").click();
    }
    saveBar(items);
  });
  $("#barFile").addEventListener("change", async (e) => {
    const file = e.target.files?.[0];
    if (!file || pickIndex < 0) return;
    try {
      const items = barItems();
      items[pickIndex].image = await shrinkImage(file, 96);
      items[pickIndex].icon = "custom";
      saveBar(items);
    } catch {
      toast(t("這張圖片讀不出來，換一張試試"));
    }
  });
}

/** The picked picture as a square PNG data: URL, `size` px, kept whole (letterboxed). */
function shrinkImage(file, size) {
  // Read as a data: URL (the app's content policy allows data: pictures, not blob:).
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(new Error("read"));
    reader.onload = () => {
      const img = new Image();
      img.onload = () => {
        const c = document.createElement("canvas");
        c.width = c.height = size;
        const w0 = img.naturalWidth || size;
        const h0 = img.naturalHeight || size;
        const s = Math.min(size / w0, size / h0);
        c.getContext("2d").drawImage(img, (size - w0 * s) / 2, (size - h0 * s) / 2, w0 * s, h0 * s);
        resolve(c.toDataURL("image/png"));
      };
      img.onerror = () => reject(new Error("image"));
      img.src = reader.result;
    };
    reader.readAsDataURL(file);
  });
}
bindBar();
