// 設定 → 小工具 (2.0.3): categories, the list (drag to reorder), the editor for each of the six
// kinds with a live preview, 放到桌面 (desktop cards). The document is saved through
// `widgets_save`, which merges it over the app's copy and uploads it when signed in.
import { $, $$, invoke, t, AGENTS } from "./common.js";
import {
  WKINDS, KIND_NAME, KIND_DESC, COLORS, PERIOD_NAME, newId, emptyDoc, defaults, withDefaults, sorted, widgetName,
  kindGlyph, glyph, cardHTML, blockParts, codeOf, copyCodeImage, timeZones, tzCity, countdownOf, countdownWords,
  progressOf, isoDate, boardHTML, boardLayout, boardCols, newCell, defaultBoardCells, cellData, CELL_TYPES, CELL_NAME,
  CELL_STYLES, STYLE_NAME, BOARD_MAX_CELLS,
} from "./widgets.js";
import { wifiContent, vcardContent, invalid as codeInvalid } from "./codes.js";

let state = null;
let doc = emptyDoc();
let toast = () => {};
let saving = 0;
let group = ""; // the chip shown: "" = 全部
let draft = null; // the widget being edited
let isNew = false;
let groupForm = null; // { id: "" (new) | group id, name }
let dragId = null;
let selCell = ""; // 組合看板: the cell being edited (its key)
let dragCell = ""; // 組合看板: the cell being dragged in the preview

const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const now = () => Date.now();
const onDesktop = (id) => (state?.config?.cards || []).some((c) => c.id === id);

/** Save the document (merged by the app) and show what came back. */
async function commit() {
  saving++;
  try {
    doc = await invoke("widgets_save", { doc });
  } catch (err) {
    toast(String(err) === "too_large" ? t("小工具太多或內容太大，無法儲存") : t("無法儲存小工具"));
  } finally {
    saving--;
  }
  renderList();
}

function remove(id) {
  doc.items = doc.items.filter((w) => w.id !== id);
  doc.deleted = [...(doc.deleted || []).filter((d) => d.id !== id), { id, at: now() }];
}

// ───────── list ─────────

/** A short line about a widget for the list. */
function subline(w0) {
  const w = withDefaults(w0);
  const parts = [t(KIND_NAME[w.kind] || "小工具")];
  if (w.kind === "countdown" && w.date) parts.push(w.date.replace(/-/g, "/"));
  if (w.kind === "code") parts.push(w.format === "ean13" ? "EAN-13" : w.format === "code128" ? "Code 128" : "QR");
  if (w.kind === "clock") parts.push((w.zones || []).map((z) => z.label || tzCity(z.tz)).join("、"));
  if (w.kind === "progress") parts.push(t(PERIOD_NAME[w.period] || "今年"));
  if (w.kind === "pomodoro") parts.push(t("{w} 分鐘專注", { w: w.work }));
  if (w.kind === "mix") parts.push(t("{n} 個項目", { n: (w.entries || []).filter((e) => e.type !== "divider").length }));
  if (w.kind === "board") parts.push(t("{n} 格", { n: (w.cells || []).length }));
  if (onDesktop(w.id)) parts.push(t("已放到桌面"));
  if (w.local) parts.push(t("只存在這台電腦"));
  return parts.filter(Boolean).join(" · ");
}

function valueOf(w0) {
  const w = withDefaults(w0);
  if (w.kind === "countdown") {
    const c = countdownOf(w);
    if (!c) return "";
    const words = countdownWords(c);
    return { text: c.today ? words.num : `${words.num} ${words.unit}`, color: COLORS[w.color] || COLORS.amber };
  }
  if (w.kind === "progress") {
    const p = progressOf(w);
    return p ? { text: `${Math.floor(p.fraction * 100)}%`, color: COLORS.amber } : "";
  }
  if (w.kind === "clock" && w.zones?.length) return { text: blockParts(w, state).text.split(" ").pop(), color: "" };
  return "";
}

const byOrder = (a, b) => (a.order ?? 0) - (b.order ?? 0) || String(a.id).localeCompare(String(b.id));

function renderChips() {
  // Keep what is being typed in the category name box across re-renders.
  const typing = $("#wGroupName");
  if (groupForm && typing) groupForm.name = typing.value;
  const hadFocus = typing && document.activeElement === typing;
  const groups = [...(doc.groups || [])].sort(byOrder);
  if (group && !groups.some((g) => g.id === group)) group = "";
  const chip = (id, name) => `<button class="wchip" data-group="${esc(id)}" aria-pressed="${group === id}">${esc(name)}</button>`;
  let html = chip("", t("全部")) + groups.map((g) => chip(g.id, g.name || t("未命名"))).join("");
  if (groupForm) {
    html += `<span class="wgform"><input type="text" id="wGroupName" maxlength="30" value="${esc(groupForm.name)}" placeholder="${esc(t("分類名稱"))}" />
      <button class="btn small primary" data-gact="ok">${esc(t("儲存"))}</button><button class="btn small" data-gact="cancel">${esc(t("取消"))}</button></span>`;
  } else {
    html += `<button class="wchip add" data-gact="new">＋ ${esc(t("分類"))}</button>`;
  }
  $("#wChips").innerHTML = html;
  const g = groups.find((x) => x.id === group);
  $("#wGroupActs").innerHTML = g && !groupForm
    ? `<button class="btn small" data-gact="rename">${esc(t("重新命名"))}</button><button class="btn small" data-gact="delete">${esc(t("刪除分類"))}</button>`
    : "";
  if (groupForm && (hadFocus || !typing)) {
    const box = $("#wGroupName");
    box?.focus();
    box?.setSelectionRange(box.value.length, box.value.length);
  }
}

function renderList() {
  if (!state || draft) return;
  renderChips();
  const items = sorted(doc.items).filter((w) => !group || w.group === group);
  const signed = !!state.cloud?.signed_in;
  $("#wHint").textContent = signed
    ? t("登入同一個 DW Bar 帳號的 Windows、Mac 和 iPhone 會共用這份清單。")
    : t("登入 DW Bar 帳號後，這份清單會同步到你的其他電腦和 iPhone。沒有登入也可以使用。");
  $("#wList").innerHTML = items.length
    ? items
        .map((w) => {
          const v = valueOf(w);
          const known = WKINDS.includes(w.kind);
          const desk = onDesktop(w.id);
          return `<div class="row wrow" draggable="true" data-id="${esc(w.id)}">
            <span class="whandle" aria-hidden="true">⋮⋮</span>
            <span class="wtile">${kindGlyph(w, w.kind === "countdown" ? COLORS[w.color] || COLORS.amber : "")}</span>
            <div class="lbl"><b>${esc(widgetName(w))}</b><span>${esc(subline(w))}</span></div>
            ${v ? `<b class="wval" style="${v.color ? `color:${v.color}` : ""}">${esc(v.text)}</b>` : ""}
            <span class="wrow-acts">
              ${known ? `<button class="btn small${desk ? "" : " primary"}" data-card="${esc(w.id)}" data-on="${desk ? "0" : "1"}">${esc(t(desk ? "從桌面移除" : "放到桌面"))}</button>` : ""}
              <button class="ico" data-del="${esc(w.id)}" title="${esc(t("刪除"))}" aria-label="${esc(t("刪除"))}">✕</button>
            </span></div>`;
        })
        .join("")
    : `<div class="row"><span class="lbl"><span>${esc(group ? t("這個分類還沒有小工具。") : t("還沒有小工具。按「＋ 新增小工具」做一個倒數日、QR Code、世界時鐘……"))}</span></span></div>`;
}

function renderKinds() {
  $("#wKinds").innerHTML = WKINDS.map(
    (k) => `<button class="wkind" data-kind="${k}"><span class="wtile">${glyph(k === "code" ? "code" : k, k === "countdown" ? COLORS.amber : "")}</span>
      <span><b>${esc(t(KIND_NAME[k]))}</b><small>${esc(t(KIND_DESC[k]))}</small></span></button>`,
  ).join("");
}

// ───────── editor ─────────

function openEditor(w, fresh) {
  draft = structuredClone(withDefaults(w));
  if (draft.kind === "code") draft.fields = { ...(draft.fields || {}) };
  if (draft.kind === "board") draft.cells = (draft.cells || []).map((c) => (c && typeof c === "object" ? c : null)).filter(Boolean);
  selCell = draft.kind === "board" ? draft.cells[0]?.key || "" : "";
  $(".wed")?.classList.toggle("board", draft.kind === "board");
  isNew = fresh;
  $("#wListView").hidden = true;
  $("#wEditView").hidden = false;
  $("#wKinds").hidden = true;
  $("#wEdTitle").textContent = (fresh ? t("新增") : t("編輯")) + " · " + t(KIND_NAME[draft.kind] || "小工具");
  renderForm();
}

function closeEditor() {
  draft = null;
  $("#wListView").hidden = false;
  $("#wEditView").hidden = true;
  renderList();
}

// A <div>, not a <label>: a click on the caption must not press the first button of a segmented control.
const field = (label, input, note = "") => `<div class="wf" role="group" aria-label="${esc(label)}"><span class="wf-l">${esc(label)}</span>${input}${note ? `<small class="wf-n">${esc(note)}</small>` : ""}</div>`;
const text = (k, v, attrs = "") => `<input type="text" data-k="${k}" value="${esc(v ?? "")}" ${attrs} />`;
const seg = (k, v, list) => `<div class="seg" data-seg="${k}">${list.map(([val, name]) => `<button type="button" value="${esc(val)}" aria-pressed="${String(v) === String(val)}">${esc(t(name))}</button>`).join("")}</div>`;
const num = (k, v, min, max) => `<input type="number" data-k="${k}" data-num="1" min="${min}" max="${max}" value="${esc(v)}" />`;

function commonFields() {
  const groups = [...(doc.groups || [])].sort(byOrder);
  const gsel = `<select data-k="group"><option value="">${esc(t("沒有分類"))}</option>${groups.map((g) => `<option value="${esc(g.id)}"${g.id === draft.group ? " selected" : ""}>${esc(g.name)}</option>`).join("")}</select>`;
  const why = draft.kind === "code" ? t("Wi-Fi 密碼、會員號碼這類資料，可以只存在這台電腦：不會上傳到 DW Bar 帳號，也不會出現在其他裝置。") : t("打開後不會上傳，也不會出現在其他裝置。");
  return field(t("名稱"), text("name", draft.name, `maxlength="60" placeholder="${esc(t(KIND_NAME[draft.kind] || ""))}"`)) +
    field(t("分類"), gsel) +
    `<div class="wf wf-row"><span class="lbl"><b>${esc(t("只存在這台電腦"))}</b><span>${esc(why)}</span></span><label class="switch"><input type="checkbox" data-k="local" ${draft.local ? "checked" : ""}/><i></i></label></div>`;
}

const REPEATS = [["none", "不重複"], ["weekly", "每週"], ["monthly", "每月"], ["yearly", "每年"]];
const MODES = [["auto", "自動"], ["down", "倒數"], ["up", "正數"]];
const PERIODS = [["year", "今年"], ["month", "這個月"], ["week", "這週"], ["day", "今天"], ["custom", "自訂期間"]];
const QR_TYPES = [["url", "網址"], ["text", "文字"], ["wifi", "Wi-Fi"], ["contact", "聯絡人"]];

function mixOptions() {
  const opts = [["battery|this|", t("這台電腦的電量")]];
  const me = state.cloud?.device_id || "this";
  for (const d of state.devices || []) opts.push([`bt|${me}|${d.id}`, `${d.name} · ${t("藍牙")}`]);
  for (const d of (state.remote?.devices || []).filter((x) => !x.this)) {
    if (d.battery) opts.push([`battery|${d.id}|`, t("{name} 的電量", { name: d.name })]);
    for (const b of d.bluetooth || []) opts.push([`bt|${d.id}|${b.id}`, `${b.name} · ${d.name}`]);
  }
  const ais = new Set([...(state.quotas || []).filter((q) => q.installed && q.ok).map((q) => q.agent), ...(state.remote?.agents || []).filter((q) => q.ok).map((q) => q.agent)]);
  for (const a of ais) opts.push([`ai|${a}|`, `${AGENTS[a]?.name || a} · ${t("AI 用量")}`]);
  opts.push(["divider||", t("分隔線 ｜")]);
  return opts;
}

function entryName(e) {
  if (e.type === "divider") return t("分隔線 ｜");
  if (e.type === "ai") return `${AGENTS[e.agent]?.name || e.agent} · ${t("AI 用量")}`;
  if (e.type === "battery") {
    if (!e.device || e.device === "this" || e.device === state.cloud?.device_id) return t("這台電腦的電量");
    const d = (state.remote?.devices || []).find((x) => x.id === e.device);
    return t("{name} 的電量", { name: d?.name || t("裝置") });
  }
  const dev = (state.devices || []).find((x) => x.id === e.id) || (state.remote?.devices || []).flatMap((d) => d.bluetooth || []).find((x) => x.id === e.id);
  return `${dev?.name || e.name || t("藍牙裝置")} · ${t("藍牙")}`;
}

function kindFields() {
  const d = draft;
  switch (d.kind) {
    case "countdown":
      return field(t("日期"), `<input type="date" data-k="date" value="${esc(d.date)}" />`) +
        field(t("時間（選填）"), `<span class="wf-in"><input type="time" data-k="time" value="${esc(d.time)}" />${d.time ? `<button type="button" class="btn small" data-act="notime">${esc(t("整天"))}</button>` : ""}</span>`, t("不填就是整天，用日曆的天數計算。")) +
        field(t("重複"), `<select data-k="repeat">${REPEATS.map(([v, n]) => `<option value="${v}"${v === d.repeat ? " selected" : ""}>${esc(t(n))}</option>`).join("")}</select>`) +
        field(t("計算方式"), seg("mode", d.mode, MODES), t("自動：日期之前倒數，過了之後改成正數（已經幾天）。")) +
        field(t("開始日期（選填）"), `<span class="wf-in"><input type="date" data-k="start" value="${esc(d.start)}" />${d.start ? `<button type="button" class="btn small" data-act="nostart">${esc(t("清除"))}</button>` : ""}</span>`, t("有填就會顯示從開始到這天的進度條。")) +
        field(t("顏色"), `<div class="wcolors">${Object.entries(COLORS).map(([k, c]) => `<button type="button" class="wcolor" data-color="${k}" aria-pressed="${k === d.color}" style="background:${c}" aria-label="${esc(k)}"></button>`).join("")}</div>`);
    case "mix": {
      const rows = (d.entries || [])
        .map((e, i, all) => `<div class="wentry" data-i="${i}"><span>${esc(entryName(e))}</span><span class="blk-acts">
          <button type="button" class="ico" data-mv="-1" ${i === 0 ? "disabled" : ""} aria-label="${esc(t("往前"))}">↑</button>
          <button type="button" class="ico" data-mv="1" ${i === all.length - 1 ? "disabled" : ""} aria-label="${esc(t("往後"))}">↓</button>
          <button type="button" class="ico" data-rm aria-label="${esc(t("刪除"))}">✕</button></span></div>`)
        .join("");
      const full = (d.entries || []).length >= 8;
      return `<div class="wf"><span class="wf-l">${esc(t("項目（最多 8 個）"))}</span><div class="wentries">${rows || `<small class="wf-n">${esc(t("還沒有項目。"))}</small>`}</div>
        <span class="wf-in"><select id="wMixAdd" ${full ? "disabled" : ""}>${mixOptions().map(([v, n]) => `<option value="${esc(v)}">${esc(n)}</option>`).join("")}</select>
        <button type="button" class="btn small" data-act="mixadd" ${full ? "disabled" : ""}>${esc(t("加入"))}</button></span></div>`;
    }
    case "code": {
      const isQR = (d.format || "qr") === "qr";
      let body;
      if (isQR) {
        const f = d.fields || {};
        const type = d.qr_type || "url";
        let form;
        if (type === "wifi") {
          form = field(t("Wi-Fi 名稱"), text("fields.ssid", f.ssid, `maxlength="64" spellcheck="false"`)) +
            field(t("密碼"), `<span class="wf-in"><input type="password" data-k="fields.password" value="${esc(f.password ?? "")}" maxlength="64" spellcheck="false" autocomplete="off" id="wPwd" /><button type="button" class="btn small" data-act="showpwd">${esc(t("顯示密碼"))}</button></span>`) +
            field(t("加密方式"), seg("fields.security", f.security || "WPA", [["WPA", "WPA／WPA2／WPA3"], ["WEP", "WEP"], ["nopass", "無"]])) +
            `<label class="wf wf-chk"><input type="checkbox" data-k="fields.hidden" ${f.hidden ? "checked" : ""} />${esc(t("隱藏的網路"))}</label>`;
        } else if (type === "contact") {
          form = field(t("姓名"), text("fields.name", f.name, `maxlength="80"`)) + field(t("電話"), text("fields.phone", f.phone, `maxlength="40" inputmode="tel"`)) +
            field(t("Email"), text("fields.email", f.email, `maxlength="120" inputmode="email"`)) + field(t("公司／組織"), text("fields.org", f.org, `maxlength="120"`));
        } else if (type === "text") {
          form = field(t("文字"), `<textarea data-k="content" rows="4" maxlength="1000">${esc(d.content)}</textarea>`);
        } else {
          form = field(t("網址"), text("content", d.content, `maxlength="1000" spellcheck="false" placeholder="https://"`));
        }
        body = field(t("類型"), seg("qr_type", type, QR_TYPES)) + form;
      } else {
        body = field(t("條碼格式"), seg("format", d.format, [["code128", "Code 128"], ["ean13", "EAN-13"]])) +
          field(t("號碼"), text("content", d.content, `maxlength="80" spellcheck="false"`), d.format === "ean13" ? t("12 碼（自動加上檢查碼）或 13 碼。") : t("英文字母、數字和符號，最多 80 個字。"));
      }
      return field(t("種類"), seg("codeType", isQR ? "qr" : "bar", [["qr", "QR Code"], ["bar", "條碼"]])) + body + `<p class="wf-err" id="wCodeErr"></p>`;
    }
    case "clock": {
      const zones = d.zones || [];
      const rows = zones
        .map((z, i) => `<div class="wzone" data-i="${i}"><input type="text" list="wTzList" data-z="tz" value="${esc(z.tz)}" spellcheck="false" placeholder="Asia/Taipei" />
          <input type="text" data-z="label" value="${esc(z.label ?? "")}" maxlength="24" placeholder="${esc(t("名稱（選填）"))}" />
          <button type="button" class="ico" data-zrm aria-label="${esc(t("刪除"))}">✕</button></div>`)
        .join("");
      return `<div class="wf"><span class="wf-l">${esc(t("時區（最多 4 個）"))}</span>${rows}
        ${zones.length < 4 ? `<button type="button" class="btn small" data-act="zadd">＋ ${esc(t("新增時區"))}</button>` : ""}
        <datalist id="wTzList">${timeZones().map((z) => `<option value="${esc(z)}">${esc(tzCity(z))}</option>`).join("")}</datalist>
        <small class="wf-n">${esc(t("輸入城市或地區搜尋，例如 Kuala_Lumpur、Taipei、London。"))}</small></div>` +
        `<div class="wf wf-row"><span class="lbl"><b>${esc(t("24 小時制"))}</b></span><label class="switch"><input type="checkbox" data-k="h24" ${d.h24 !== false ? "checked" : ""}/><i></i></label></div>`;
    }
    case "pomodoro":
      return `<div class="wf-grid">` + field(t("專注（分鐘）"), num("work", d.work, 1, 180)) + field(t("短休息（分鐘）"), num("short", d.short, 1, 180)) +
        field(t("長休息（分鐘）"), num("long", d.long, 1, 180)) + field(t("幾輪後長休息"), num("rounds", d.rounds, 1, 12)) + `</div>` +
        `<small class="wf-n">${esc(t("計時只在這台電腦上跑；點工作列上的番茄鐘就會開始或暫停。"))}</small>`;
    case "progress":
      return field(t("期間"), seg("period", d.period, PERIODS), t("一週從星期一開始。")) +
        (d.period === "custom" ? `<div class="wf-grid">${field(t("開始日期"), `<input type="date" data-k="start" value="${esc(d.start)}" />`)}${field(t("結束日期"), `<input type="date" data-k="end" value="${esc(d.end)}" />`)}</div>` : "");
    case "board":
      return boardFields();
    default:
      return `<p class="hint">${esc(t("這個小工具需要較新版本的 DW Bar 才能編輯。"))}</p>`;
  }
}

// ───────── 組合看板 editor ─────────

/** Sources a cell of `type` can show: [[value, name]] (value is what goes in the cell). */
function cellSources(type) {
  const items = (kind) => sorted(doc.items).filter((w) => w.kind === kind).map((w) => [`ref|${w.id}`, widgetName(w)]);
  switch (type) {
    case "countdown": case "code": case "clock":
      return [[`ref|`, t("第一個")], ...items(type)];
    case "progress":
      return [[`ref|`, t("今年")], ...items("progress")];
    case "ai": {
      const ais = new Set([...(state.quotas || []).filter((q) => q.installed && q.ok).map((q) => q.agent), ...(state.remote?.agents || []).filter((q) => q.ok).map((q) => q.agent)]);
      return [...ais].map((a) => [`ai|${a}`, AGENTS[a]?.name || a]);
    }
    case "bt": {
      const me = state.cloud?.device_id || "this";
      const out = (state.devices || []).map((d) => [`bt|${me}|${d.id}`, d.name]);
      for (const d of (state.remote?.devices || []).filter((x) => !x.this)) for (const b of d.bluetooth || []) out.push([`bt|${d.id}|${b.id}`, `${b.name} · ${d.name}`]);
      return out;
    }
    case "battery": {
      const out = [["battery|this", t("這台電腦")]];
      for (const d of (state.remote?.devices || []).filter((x) => !x.this && x.battery)) out.push([`battery|${d.id}`, d.name]);
      return out;
    }
    default:
      return [];
  }
}

function cellSourceValue(c) {
  if (["countdown", "code", "clock", "progress"].includes(c.type)) return `ref|${c.ref || ""}`;
  if (c.type === "ai") return `ai|${c.agent || ""}`;
  if (c.type === "bt") return `bt|${c.device || ""}|${c.id || ""}`;
  if (c.type === "battery") return `battery|${c.device || "this"}`;
  return "";
}

function applySource(c, v) {
  const [kind, a = "", b = ""] = v.split("|");
  if (kind === "ref") c.ref = a;
  else if (kind === "ai") Object.assign(c, { agent: a, device: "" });
  else if (kind === "bt") Object.assign(c, { device: a, id: b });
  else if (kind === "battery") c.device = a || "this";
}

const selected = () => (draft?.cells || []).find((c) => c.key === selCell) || null;

function boardFields() {
  const d = draft;
  const cols = boardCols(d);
  const cells = d.cells || [];
  const full = cells.length >= BOARD_MAX_CELLS;
  const rows = cells
    .map((c, i) => `<div class="wentry${c.key === selCell ? " on" : ""}" data-i="${i}" data-key="${esc(c.key)}"><span>${esc(String(c.label || "").trim() || cellData(c, state).name)} · ${esc(t(CELL_NAME[c.type] || "格子"))}</span><span class="blk-acts">
      <button type="button" class="ico" data-mv="-1" ${i === 0 ? "disabled" : ""} aria-label="${esc(t("往前"))}">↑</button>
      <button type="button" class="ico" data-mv="1" ${i === cells.length - 1 ? "disabled" : ""} aria-label="${esc(t("往後"))}">↓</button>
      <button type="button" class="ico" data-rm aria-label="${esc(t("刪除"))}">✕</button></span></div>`)
    .join("");
  const add = `<span class="wf-in"><select id="wCellAdd" ${full ? "disabled" : ""}>${CELL_TYPES.map((k) => `<option value="${k}">${esc(t(CELL_NAME[k]))}</option>`).join("")}</select>
    <button type="button" class="btn small" data-act="celladd" ${full ? "disabled" : ""}>${esc(t("加入格子"))}</button>
    <button type="button" class="btn small" data-act="autolayout">${esc(t("全部自動排列"))}</button></span>`;
  return field(t("欄數"), seg("cols", cols, [2, 3, 4, 5, 6].map((n) => [n, String(n)])), t("在預覽裡把格子拖到別的位置；點一下格子就能設定它。")) +
    `<div class="wf"><span class="wf-l">${esc(t("格子（最多 {n} 個）", { n: BOARD_MAX_CELLS }))}</span><div class="wentries" id="wCells">${rows || `<small class="wf-n">${esc(t("還沒有格子。"))}</small>`}</div>${add}</div>` +
    cellForm(cols);
}

function cellForm(cols) {
  const c = selected();
  if (!c) return "";
  const sources = cellSources(c.type);
  const src = cellSourceValue(c);
  const srcSel = sources.length
    ? `<select data-cell="source">${sources.map(([v, n]) => `<option value="${esc(v)}"${v === src ? " selected" : ""}>${esc(n)}</option>`).join("")}${sources.some(([v]) => v === src) ? "" : `<option value="${esc(src)}" selected>${esc(cellData(c, state).name)}</option>`}</select>`
    : `<small class="wf-n">${esc(t("還沒有可以選的項目"))}</small>`;
  const styles = CELL_STYLES[c.type] || [];
  const style = styles.includes(c.style) ? c.style : styles[0];
  const zones = c.type === "clock" ? cellData(c, state).zones || [] : [];
  const colorBtns = [["auto", ""], ...Object.entries(COLORS)].map(([k, v]) => k === "auto"
    ? `<button type="button" class="wcolor auto" data-ccolor="auto" aria-pressed="${(c.color || "auto") === "auto"}" aria-label="${esc(t("自動"))}" title="${esc(t("自動"))}">A</button>`
    : `<button type="button" class="wcolor" data-ccolor="${k}" aria-pressed="${k === c.color}" style="background:${v}" aria-label="${esc(k)}"></button>`).join("");
  const chk = (k, name) => `<label class="wf-chk"><input type="checkbox" data-cell="${k}" ${c[k] !== false ? "checked" : ""} />${esc(t(name))}</label>`;
  return `<div class="wcellform"><b class="wf-l">${esc(t("這一格 · {type}", { type: t(CELL_NAME[c.type] || "格子") }))}</b>` +
    field(t("顯示內容"), srcSel) +
    (zones.length > 1 ? field(t("時區"), `<select data-cell="zone">${zones.map((z, i) => `<option value="${i}"${i === (c.zone || 0) ? " selected" : ""}>${esc(z.label || tzCity(z.tz))}</option>`).join("")}</select>`) : "") +
    (styles.length ? field(t("樣式"), seg("cell.style", style, styles.map((k) => [k, STYLE_NAME[k]]))) : "") +
    `<div class="wf-grid">${field(t("寬（格）"), `<input type="number" data-cell="w" min="1" max="${cols}" value="${Math.min(cols, Math.max(1, c.w || 1))}" />`)}${field(t("高（格）"), `<input type="number" data-cell="h" min="1" max="4" value="${Math.min(4, Math.max(1, c.h || 1))}" />`)}</div>` +
    field(t("標題"), `<input type="text" data-cell="label" maxlength="30" value="${esc(c.label || "")}" placeholder="${esc(cellData(c, state).name)}" />`) +
    field(t("顏色"), `<div class="wcolors">${colorBtns}</div>`, t("自動：倒數日用它自己的顏色，AI 和電量依剩餘多少變色。省電模式的裝置 20% 以上是橘黃色，19% 以下是紅色。")) +
    `<div class="wf-in">${chk("show_icon", "圖示")}${chk("show_label", "名稱")}${chk("show_value", "數值")}</div>` +
    `<span class="wf-in"><button type="button" class="btn small" data-act="cellauto" ${c.x >= 0 && c.y >= 0 ? "" : "disabled"}>${esc(t("這一格自動排列"))}</button></span></div>`;
}

/** Drop the dragged cell on the square under the pointer. */
function dropCell(e) {
  const grid = e.target.closest(".wb");
  const c = (draft?.cells || []).find((x) => x.key === dragCell);
  if (!grid || !c) return;
  const r = grid.getBoundingClientRect();
  const cols = boardCols(draft);
  const gap = 8;
  const colW = (r.width - gap * (cols - 1)) / cols;
  const rowH = 80 * (r.width / (cols * 80 + (cols - 1) * gap) || 1);
  const x = Math.max(0, Math.min(cols - 1, Math.floor((e.clientX - r.left) / (colW + gap))));
  const y = Math.max(0, Math.min(63, Math.floor((e.clientY - r.top) / (rowH + gap))));
  // The cell that was there gives up its spot and is placed again automatically.
  const { places } = boardLayout(draft);
  draft.cells.forEach((o, i) => {
    const p = places[i];
    if (o !== c && p && x >= p.x && x < p.x + p.w && y >= p.y && y < p.y + p.h) Object.assign(o, { x: -1, y: -1 });
  });
  Object.assign(c, { x, y });
  selCell = c.key;
  renderForm();
}

function renderForm() {
  $("#wForm").innerHTML = kindFields() + commonFields();
  renderPreview();
}

/** Rebuild the content of a code widget from its form. */
function syncCode() {
  if (draft.kind !== "code" || (draft.format || "qr") !== "qr") return;
  const f = draft.fields || {};
  if (draft.qr_type === "wifi") draft.content = wifiContent(f);
  else if (draft.qr_type === "contact") draft.content = vcardContent(f);
}

const CODE_ERR = {
  empty: "請輸入內容",
  ean_digits: "EAN-13 只能是數字",
  ean_length: "EAN-13 要 12 或 13 碼",
  ean_check: "檢查碼不對：最後一碼應該是 {d}",
  c128_long: "Code 128 最多 80 個字",
  c128_chars: "Code 128 只能用英文字母、數字和一般符號（不能有中文）",
  qr_long: "內容太長，QR Code 放不下",
};

/** What keeps the draft from being saved ("" = fine). */
function problem() {
  if (draft.kind === "countdown" && !draft.date) return t("請選擇日期");
  if (draft.kind === "code") {
    if (draft.qr_type === "wifi" && draft.format === "qr" && !draft.fields?.ssid) return t("請輸入 Wi-Fi 名稱");
    const why = codeInvalid(draft.format || "qr", draft.content);
    if (why) {
      const c = String(draft.content || "").trim();
      const d = why === "ean_check" ? (10 - ([...c.slice(0, 12)].reduce((s, x, i) => s + +x * (i % 2 ? 3 : 1), 0) % 10)) % 10 : "";
      return t(CODE_ERR[why] || "內容無法產生條碼", { d });
    }
  }
  if (draft.kind === "progress" && draft.period === "custom" && !progressOf(draft)) return t("請設定開始和結束日期（結束不能早於開始）");
  if (draft.kind === "clock" && !(draft.zones || []).some((z) => z.tz)) return t("請至少加入一個時區");
  if (draft.kind === "board" && !(draft.cells || []).length) return t("請至少加入一個格子");
  return "";
}

function renderPreview() {
  if (!draft) return;
  syncCode();
  const p = problem();
  const err = $("#wCodeErr");
  if (err) err.textContent = draft.kind === "code" && draft.content ? p : "";
  $("#wPrev").innerHTML = draft.kind === "board"
    ? `<div class="wprev-card"><div class="wcard">${boardHTML(draft, state, new Date(), { edit: true, selected: selCell })}</div></div>`
    : `<div class="wprev-card"><div class="wcard">${cardHTML(draft, state, { controls: false })}</div></div>`;
  const code = draft.kind === "code" ? codeOf(draft) : null;
  $("#wActs").innerHTML = `
    <button class="btn primary" data-act="save" ${p ? "disabled" : ""} title="${esc(p)}">${esc(t(draft.kind === "code" ? "存成方案" : "儲存"))}</button>
    ${code ? `<button class="btn" data-act="copy">${esc(t("複製圖片"))}</button>` : ""}
    <button class="btn" data-act="cancel">${esc(t("取消"))}</button>
    ${!isNew ? `<button class="btn danger-lite" data-act="delete">${esc(t("刪除"))}</button>` : ""}
    <p class="wf-n wprob">${esc(p && !(draft.kind === "code" && draft.content) ? p : "")}</p>`;
}

function setPath(obj, path, value) {
  const keys = path.split(".");
  let o = obj;
  for (const k of keys.slice(0, -1)) o = o[k] = o[k] && typeof o[k] === "object" ? o[k] : {};
  o[keys.at(-1)] = value;
}

function saveDraft() {
  if (!draft || problem()) return;
  syncCode();
  const w = { ...draft, name: String(draft.name || "").trim().slice(0, 60), updated: now() };
  if (w.kind === "clock") w.zones = (w.zones || []).filter((z) => z.tz).slice(0, 4).map((z) => ({ tz: z.tz.trim(), label: String(z.label || "").trim() }));
  if (w.kind === "board") {
    w.cols = boardCols(w);
    w.cells = (w.cells || []).slice(0, BOARD_MAX_CELLS).map((c) => ({ ...c, label: String(c.label || "").trim().slice(0, 30), w: Math.min(w.cols, Math.max(1, +c.w || 1)), h: Math.min(4, Math.max(1, +c.h || 1)) }));
  }
  if (!w.local) delete w.local;
  if (isNew) {
    w.order = Math.max(0, ...doc.items.map((x) => x.order ?? 0)) + 1;
    doc.items.push(w);
  } else {
    // Switched to 只存在這台電腦: a tombstone just before this edit removes the server's copy,
    // while this computer keeps its own (contract: clients keep a tombstone under a local item).
    const before = doc.items.find((x) => x.id === w.id);
    if (w.local && before && !before.local) {
      doc.deleted = [...(doc.deleted || []).filter((d) => d.id !== w.id), { id: w.id, at: w.updated - 1 }];
    }
    doc.items = doc.items.map((x) => (x.id === w.id ? w : x));
  }
  draft = null;
  closeEditor();
  commit();
  toast(t("已儲存"));
}

// ───────── events ─────────

function bindEditor() {
  const form = $("#wForm");
  const onField = (e) => {
    const el = e.target;
    if (!draft) return;
    if (el.dataset.z) {
      const i = +el.closest(".wzone").dataset.i;
      draft.zones[i] = { ...draft.zones[i], [el.dataset.z]: el.value };
      return renderPreview();
    }
    if (el.dataset.cell && draft.kind === "board") {
      const c = selected();
      if (!c) return;
      const k = el.dataset.cell;
      if (k === "source") applySource(c, el.value);
      else if (k === "zone") c.zone = Math.max(0, Math.min(3, parseInt(el.value, 10) || 0));
      else if (k === "w" || k === "h") {
        const max = k === "w" ? boardCols(draft) : 4;
        const n = parseInt(el.value || "1", 10);
        if (!Number.isFinite(n)) return;
        c[k] = Math.max(1, Math.min(max, n));
      } else if (k === "label") c.label = el.value.slice(0, 30);
      else if (el.type === "checkbox") c[k] = el.checked;
      // A text field keeps its focus: only the preview and the list name change while typing.
      if (k === "label" && e.type === "input") return renderPreview();
      return e.type === "change" || el.type === "checkbox" || k === "source" || k === "zone" ? renderForm() : renderPreview();
    }
    const k = el.dataset.k;
    if (!k) return;
    let v = el.type === "checkbox" ? el.checked : el.value;
    if (el.dataset.num) v = Math.max(+el.min || 0, Math.min(+el.max || 999, parseInt(el.value || "0", 10) || +el.min || 1));
    setPath(draft, k, v);
    if (["date", "time", "start"].includes(k) && e.type === "change") return renderForm();
    renderPreview();
  };
  form.addEventListener("input", onField);
  form.addEventListener("change", onField);
  form.addEventListener("click", (e) => {
    if (!draft) return;
    const s = e.target.closest(".seg[data-seg] button");
    if (s) {
      const key = s.closest(".seg").dataset.seg;
      if (key === "codeType") {
        draft.format = s.value === "qr" ? "qr" : draft.format && draft.format !== "qr" ? draft.format : "code128";
        draft.content = "";
      } else if (key === "qr_type") {
        draft.qr_type = s.value;
        if (s.value === "url" || s.value === "text") draft.content = "";
      } else if (key === "format") {
        draft.format = s.value;
      } else if (key === "cols") {
        draft.cols = Math.max(2, Math.min(6, parseInt(s.value, 10) || 4));
        for (const c of draft.cells || []) c.w = Math.min(draft.cols, Math.max(1, c.w || 1));
      } else if (key === "cell.style") {
        const c = selected();
        if (c) c.style = s.value;
      } else {
        setPath(draft, key, s.value);
      }
      return renderForm();
    }
    const cc = e.target.closest("[data-ccolor]");
    if (cc) {
      const c = selected();
      if (c) c.color = cc.dataset.ccolor;
      return renderForm();
    }
    if (draft.kind === "board") {
      const act = e.target.closest("[data-act]")?.dataset.act;
      if (act === "celladd") {
        if ((draft.cells || []).length >= BOARD_MAX_CELLS) return;
        const type = $("#wCellAdd").value;
        const first = cellSources(type)[0]?.[0];
        const cell = newCell(type);
        if (first && !["countdown", "code", "clock", "progress"].includes(type)) applySource(cell, first);
        draft.cells = [...(draft.cells || []), cell];
        selCell = cell.key;
        return renderForm();
      }
      if (act === "autolayout") {
        for (const c of draft.cells || []) Object.assign(c, { x: -1, y: -1 });
        return renderForm();
      }
      if (act === "cellauto") {
        const c = selected();
        if (c) Object.assign(c, { x: -1, y: -1 });
        return renderForm();
      }
      const row = e.target.closest("#wCells .wentry");
      if (row) {
        const i = +row.dataset.i;
        const mv = e.target.closest("[data-mv]");
        if (mv) {
          const j = i + +mv.dataset.mv;
          if (j < 0 || j >= draft.cells.length) return;
          [draft.cells[i], draft.cells[j]] = [draft.cells[j], draft.cells[i]];
        } else if (e.target.closest("[data-rm]")) {
          const [gone] = draft.cells.splice(i, 1);
          if (gone?.key === selCell) selCell = draft.cells[Math.min(i, draft.cells.length - 1)]?.key || "";
        } else selCell = row.dataset.key;
        return renderForm();
      }
    }
    const c = e.target.closest("[data-color]");
    if (c) {
      draft.color = c.dataset.color;
      return renderForm();
    }
    const a = e.target.closest("[data-act]")?.dataset.act;
    if (a === "notime") draft.time = "";
    else if (a === "nostart") draft.start = "";
    else if (a === "showpwd") {
      const p = $("#wPwd");
      p.type = p.type === "password" ? "text" : "password";
      return;
    } else if (a === "zadd") {
      draft.zones = [...(draft.zones || []), { tz: Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC", label: "" }].slice(0, 4);
    } else if (a === "mixadd") {
      const [type, device, id] = $("#wMixAdd").value.split("|");
      const entry = type === "divider" ? { type } : type === "ai" ? { type, agent: device, device: "" } : type === "bt" ? { type, device, id } : { type, device };
      draft.entries = [...(draft.entries || []), entry].slice(0, 8);
    } else if (e.target.closest("[data-zrm]")) {
      draft.zones.splice(+e.target.closest(".wzone").dataset.i, 1);
    } else if (e.target.closest(".wentry")) {
      const i = +e.target.closest(".wentry").dataset.i;
      const mv = e.target.closest("[data-mv]");
      if (mv) {
        const j = i + +mv.dataset.mv;
        if (j < 0 || j >= draft.entries.length) return;
        [draft.entries[i], draft.entries[j]] = [draft.entries[j], draft.entries[i]];
      } else if (e.target.closest("[data-rm]")) draft.entries.splice(i, 1);
      else return;
    } else return;
    renderForm();
  });
  $("#wActs").addEventListener("click", async (e) => {
    const a = e.target.closest("[data-act]")?.dataset.act;
    if (a === "save") saveDraft();
    else if (a === "cancel") closeEditor();
    else if (a === "copy") {
      const code = codeOf(draft);
      if (code) toast((await copyCodeImage(code, widgetName(draft))) === "copied" ? t("已複製圖片") : t("已儲存圖片"));
    } else if (a === "delete") {
      if (!confirm(t("要刪除「{name}」嗎？其他裝置上的也會一起刪除。", { name: widgetName(draft) }))) return;
      remove(draft.id);
      closeEditor();
      commit();
    }
  });
  $("#wBack").addEventListener("click", closeEditor);
  // 組合看板 preview: click a cell to edit it, drag it to another square.
  const prev = $("#wPrev");
  prev.addEventListener("click", (e) => {
    const cell = draft?.kind === "board" && e.target.closest(".wb-cell[data-cell]");
    if (!cell) return;
    selCell = cell.dataset.cell;
    renderForm();
  });
  prev.addEventListener("dragstart", (e) => {
    const cell = draft?.kind === "board" && e.target.closest(".wb-cell[data-cell]");
    if (!cell) return;
    dragCell = cell.dataset.cell;
    cell.classList.add("dragging");
    e.dataTransfer.effectAllowed = "move";
    e.dataTransfer.setData("text/plain", dragCell);
  });
  prev.addEventListener("dragover", (e) => {
    if (dragCell && e.target.closest(".wb")) e.preventDefault();
  });
  prev.addEventListener("drop", (e) => {
    if (!dragCell) return;
    e.preventDefault();
    dropCell(e);
    dragCell = "";
  });
  prev.addEventListener("dragend", () => {
    dragCell = "";
    $$(".wb-cell", prev).forEach((x) => x.classList.remove("dragging"));
  });
}

function bindList() {
  $("#wAddBtn").addEventListener("click", () => {
    if (draft) return;
    const k = $("#wKinds");
    k.hidden = !k.hidden;
  });
  $("#wKinds").addEventListener("click", (e) => {
    const b = e.target.closest("[data-kind]");
    if (!b) return;
    const kind = b.dataset.kind;
    const w = { id: newId("w_"), kind, name: "", group, order: 0, updated: now(), ...defaults(kind) };
    if (kind === "countdown") w.date = isoDate(new Date(Date.now() + 7 * 86400000));
    if (kind === "clock") w.zones = [{ tz: Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC", label: "" }];
    if (kind === "board") w.cells = defaultBoardCells(state);
    if (kind === "mix") w.entries = [{ type: "battery", device: "this" }, { type: "divider" }, ...(state.quotas || []).filter((q) => q.installed && q.ok).slice(0, 3).map((q) => ({ type: "ai", agent: q.agent, device: "" }))];
    openEditor(w, true);
  });
  $("#wChips").addEventListener("click", (e) => {
    const c = e.target.closest("[data-group]");
    if (c) {
      group = c.dataset.group;
      groupForm = null;
      return renderList();
    }
    groupAction(e.target.closest("[data-gact]")?.dataset.gact);
  });
  $("#wGroupActs").addEventListener("click", (e) => groupAction(e.target.closest("[data-gact]")?.dataset.gact));
  $("#wChips").addEventListener("keydown", (e) => {
    if (e.target.id !== "wGroupName") return;
    if (e.key === "Enter") groupAction("ok");
    if (e.key === "Escape") groupAction("cancel");
  });
  const list = $("#wList");
  list.addEventListener("click", (e) => {
    const card = e.target.closest("[data-card]");
    if (card) {
      invoke("card_set", { id: card.dataset.card, on: card.dataset.on === "1" })
        .then(() => toast(t(card.dataset.on === "1" ? "已放到桌面" : "已從桌面移除")))
        .catch(() => toast(t("無法放到桌面")));
      return;
    }
    const del = e.target.closest("[data-del]");
    if (del) {
      const w = doc.items.find((x) => x.id === del.dataset.del);
      if (!w || !confirm(t("要刪除「{name}」嗎？其他裝置上的也會一起刪除。", { name: widgetName(w) }))) return;
      remove(w.id);
      commit();
      return;
    }
    const row = e.target.closest(".wrow");
    const w = row && doc.items.find((x) => x.id === row.dataset.id);
    if (w && WKINDS.includes(w.kind)) openEditor(w, false);
  });
  // Drag to reorder.
  list.addEventListener("dragstart", (e) => {
    const row = e.target.closest(".wrow");
    if (!row) return;
    dragId = row.dataset.id;
    row.classList.add("dragging");
    e.dataTransfer.effectAllowed = "move";
    e.dataTransfer.setData("text/plain", dragId);
  });
  list.addEventListener("dragover", (e) => {
    const row = e.target.closest(".wrow");
    if (!dragId || !row) return;
    e.preventDefault();
    const r = row.getBoundingClientRect();
    $$(".wrow", list).forEach((x) => x.classList.remove("drop-before", "drop-after"));
    if (row.dataset.id !== dragId) row.classList.add(e.clientY < r.top + r.height / 2 ? "drop-before" : "drop-after");
  });
  list.addEventListener("drop", (e) => {
    const row = e.target.closest(".wrow");
    if (!dragId || !row || row.dataset.id === dragId) return;
    e.preventDefault();
    const r = row.getBoundingClientRect();
    move(dragId, row.dataset.id, e.clientY >= r.top + r.height / 2);
  });
  list.addEventListener("dragend", () => {
    dragId = null;
    $$(".wrow", list).forEach((x) => x.classList.remove("dragging", "drop-before", "drop-after"));
  });
}

/** Put `id` before (or after) `target`; every widget whose position changed gets a new order. */
function move(id, target, after) {
  const list = sorted(doc.items);
  const from = list.findIndex((w) => w.id === id);
  if (from < 0) return;
  const [item] = list.splice(from, 1);
  let to = list.findIndex((w) => w.id === target);
  if (to < 0) return;
  if (after) to++;
  list.splice(to, 0, item);
  const t0 = now();
  list.forEach((w, i) => {
    if (w.order !== i) {
      w.order = i;
      w.updated = t0;
    }
  });
  doc.items = list;
  commit();
}

function groupAction(act) {
  if (!act) return;
  const g = (doc.groups || []).find((x) => x.id === group);
  if (act === "new") groupForm = { id: "", name: "" };
  else if (act === "rename" && g) groupForm = { id: g.id, name: g.name };
  else if (act === "cancel") groupForm = null;
  else if (act === "ok") {
    const name = ($("#wGroupName")?.value || "").trim().slice(0, 30);
    if (!name) return;
    if (groupForm.id) doc.groups = doc.groups.map((x) => (x.id === groupForm.id ? { ...x, name, updated: now() } : x));
    else {
      if ((doc.groups || []).length >= 30) return toast(t("最多 30 個分類"));
      const id = newId("g_");
      const order = Math.max(0, ...(doc.groups || []).map((x) => x.order ?? 0)) + 1;
      doc.groups = [...(doc.groups || []), { id, name, order, updated: now() }];
      group = id;
    }
    groupForm = null;
    commit();
    return;
  } else if (act === "delete" && g) {
    if (!confirm(t("要刪除分類「{name}」嗎？裡面的小工具不會刪除，會變成沒有分類。", { name: g.name }))) return;
    const t0 = now();
    doc.groups = doc.groups.filter((x) => x.id !== g.id);
    doc.deleted = [...(doc.deleted || []).filter((d) => d.id !== g.id), { id: g.id, at: t0 }];
    doc.items = doc.items.map((w) => (w.group === g.id ? { ...w, group: "", updated: t0 } : w));
    group = "";
    commit();
    return;
  }
  renderList();
}

// ───────── public ─────────

export function initWidgets(opts) {
  toast = opts.toast;
  renderKinds();
  bindList();
  bindEditor();
}

/** A new snapshot arrived (or the language changed). */
export function renderWidgets(s, { relabel = false } = {}) {
  state = s;
  if (!saving && s.widgets) doc = structuredClone(s.widgets);
  if (relabel) renderKinds();
  if (draft) {
    if (relabel) renderForm();
    else renderPreview();
  } else renderList();
}

/** `widgets/<id>`: open that widget's editor. */
export function editWidget(id) {
  const w = doc.items.find((x) => x.id === id);
  if (w && WKINDS.includes(w.kind)) openEditor(w, false);
}

/** Widgets that can be a capsule block, for the 工作列內容 editor: [[id, name]]. */
export function barWidgetOptions(s) {
  return sorted(s?.widgets?.items || [])
    .filter((w) => ["countdown", "code", "clock", "pomodoro", "progress"].includes(w.kind))
    .map((w) => [w.id, `${widgetName(w)} · ${t(KIND_NAME[w.kind])}`]);
}

