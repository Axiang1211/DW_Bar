// 小工具 (2.0.3): shared by the capsule blocks, the usage panel's popover, the desktop cards and
// the settings page. Date math mirrors `dwbar_core::widgets` (tested there); the document
// format is docs/widgets-2.0.3.md.
import { t, locale, AGENTS, gauge, level, logoOnly } from "./common.js";
import { encode, svg as codeSVG, canvas as codeCanvas } from "./codes.js";

export const WKINDS = ["countdown", "mix", "code", "clock", "pomodoro", "progress"];
/** Kinds that can be a capsule block (mix is what the capsule already shows). */
export const BAR_KINDS = ["countdown", "code", "clock", "pomodoro", "progress"];
export const KIND_NAME = {
  countdown: "倒數日",
  mix: "電量｜AI",
  code: "QR／條碼方案",
  clock: "世界時鐘",
  pomodoro: "番茄鐘",
  progress: "年度進度",
};
export const KIND_DESC = {
  countdown: "距離某一天還有幾天，或已經過了幾天",
  mix: "裝置電量和 AI 用量放在同一張卡",
  code: "存好的 QR Code 或條碼，點一下就放大",
  clock: "最多 4 個時區的時間",
  pomodoro: "專注與休息的計時器",
  progress: "今年、這個月、這週或今天過了多少",
};
export const COLORS = { amber: "#f8a628", purple: "#8c7cf0", green: "#2fb86e", red: "#ee5a47", blue: "#4f9dff" };

const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

// ───────── document ─────────

/** `w_` / `g_` + 10 random base36 characters. */
export function newId(prefix = "w_") {
  const b = new Uint8Array(10);
  crypto.getRandomValues(b);
  return prefix + [...b].map((x) => "0123456789abcdefghijklmnopqrstuvwxyz"[x % 36]).join("");
}

export function emptyDoc() {
  return { v: 1, groups: [], items: [], deleted: [] };
}

/** Per-kind fields at their defaults (contract). */
export function defaults(kind) {
  switch (kind) {
    case "countdown": return { date: "", time: "", repeat: "none", mode: "auto", start: "", color: "amber" };
    case "mix": return { entries: [] };
    case "code": return { format: "qr", content: "", qr_type: "url", fields: {} };
    case "clock": return { zones: [], h24: true };
    case "pomodoro": return { work: 25, short: 5, long: 15, rounds: 4 };
    case "progress": return { period: "year", start: "", end: "" };
    default: return {};
  }
}

/** A widget with every field it can have filled in. */
export function withDefaults(w) {
  return { ...defaults(w?.kind), ...w };
}

/** The items in their order (contract: `order`, then `id`). */
export function sorted(items) {
  return [...(items || [])].sort((a, b) => (a.order ?? 0) - (b.order ?? 0) || String(a.id).localeCompare(String(b.id)));
}

export function findWidget(state, id) {
  return (state?.widgets?.items || []).find((w) => w.id === id) || null;
}

/** The name shown: its own, or a default per kind. */
export function widgetName(w) {
  if (w?.name) return w.name;
  if (w?.kind === "code") return t(w.format === "qr" ? "QR Code" : "條碼");
  return t(KIND_NAME[w?.kind] || "小工具");
}

export function groupName(state, id) {
  return (state?.widgets?.groups || []).find((g) => g.id === id)?.name || "";
}

// ───────── dates (local time) ─────────

const pad = (n) => String(n).padStart(2, "0");
export const isoDate = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;

export function parseDate(s) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(s ?? "").trim());
  if (!m) return null;
  const d = new Date(+m[1], +m[2] - 1, +m[3]);
  d.setFullYear(+m[1]);
  return d.getMonth() === +m[2] - 1 && d.getDate() === +m[3] ? d : null;
}

function parseTime(s) {
  const m = /^(\d{2}):(\d{2})$/.exec(String(s ?? "").trim());
  return m && +m[1] < 24 && +m[2] < 60 ? [+m[1], +m[2]] : null;
}

const daysIn = (y, m0) => new Date(y, m0 + 1, 0).getDate();
/** Calendar day number (unaffected by daylight saving). */
const dayNum = (d) => Math.round(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 86400000);

/** `d` moved `n` months on, the day clamped to the month's end (31 → 30 / 28 / 29). */
function addMonths(d, n) {
  const total = d.getFullYear() * 12 + d.getMonth() + n;
  const y = Math.floor(total / 12);
  const m0 = total - y * 12;
  return new Date(y, m0, Math.min(d.getDate(), daysIn(y, m0)));
}

function occurrence(date, repeat, n) {
  if (repeat === "weekly") return new Date(date.getFullYear(), date.getMonth(), date.getDate() + 7 * n);
  if (repeat === "monthly") return addMonths(date, n);
  if (repeat === "yearly") return addMonths(date, 12 * n);
  return n === 0 ? date : null;
}

const at = (d, time) => new Date(d.getFullYear(), d.getMonth(), d.getDate(), time[0], time[1]);

/** First occurrence at or after `ref`, or (after = false) the last at or before it. */
function find(date, time, repeat, ref, after) {
  const first = at(date, time).getTime();
  const r = ref.getTime();
  if (!["weekly", "monthly", "yearly"].includes(repeat)) return after ? (first >= r ? date : null) : first <= r ? date : null;
  if (r <= first) return after ? date : r === first ? date : null;
  const guess =
    repeat === "weekly"
      ? Math.floor((dayNum(ref) - dayNum(date)) / 7)
      : repeat === "monthly"
        ? (ref.getFullYear() - date.getFullYear()) * 12 + ref.getMonth() - date.getMonth()
        : ref.getFullYear() - date.getFullYear();
  let last = null;
  for (let n = Math.max(0, guess - 1); n <= guess + 3; n++) {
    const d = occurrence(date, repeat, n);
    const v = at(d, time).getTime();
    if (v >= r) return after ? d : v === r ? d : last;
    last = d;
  }
  return after ? null : last;
}

/**
 * A countdown widget now: { up, days, secs, target, today, progress } or null (no valid date).
 * Same rules as `dwbar_core::widgets::countdown`.
 */
export function countdownOf(w, now = new Date()) {
  const date = parseDate(w.date);
  if (!date) return null;
  const repeat = w.repeat || "none";
  const time = parseTime(w.time);
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  const tm = time || [0, 0];
  const ref = time ? now : today;
  const next = find(date, tm, repeat, ref, true);
  const last = find(date, tm, repeat, ref, false);
  const wantUp = w.mode === "up" ? true : w.mode === "down" ? false : repeat === "none" && !next;
  let up;
  let target;
  if (wantUp && last) [up, target] = [true, last];
  else if (next) [up, target] = [false, next];
  else if (last) [up, target] = [true, last];
  else [up, target] = [false, date];
  let days;
  let secs = null;
  if (!time) days = Math.abs(dayNum(target) - dayNum(today));
  else {
    secs = Math.floor(Math.abs(at(target, time).getTime() - now.getTime()) / 1000);
    days = Math.floor(secs / 86400);
  }
  let progress = null;
  const start = parseDate(w.start);
  if (!up && start && start < target) {
    const total = at(target, tm).getTime() - start.getTime();
    progress = Math.max(0, Math.min(1, (now.getTime() - start.getTime()) / total));
  }
  return { up, days, secs, target, today: !time && dayNum(target) === dayNum(today), progress };
}

/** How much of the period has passed: { fraction, start, end } or null. Weeks start on Monday. */
export function progressOf(w, now = new Date()) {
  const y = now.getFullYear();
  const m = now.getMonth();
  const d = now.getDate();
  let s;
  let e;
  switch (w.period) {
    case "month": s = new Date(y, m, 1); e = new Date(y, m + 1, 1); break;
    case "week": {
      const back = (now.getDay() + 6) % 7;
      s = new Date(y, m, d - back);
      e = new Date(y, m, d - back + 7);
      break;
    }
    case "day": s = new Date(y, m, d); e = new Date(y, m, d + 1); break;
    case "custom": {
      const a = parseDate(w.start);
      const b = parseDate(w.end);
      if (!a || !b) return null;
      s = a;
      e = new Date(b.getFullYear(), b.getMonth(), b.getDate() + 1);
      if (e <= s) return null;
      break;
    }
    default: s = new Date(y, 0, 1); e = new Date(y + 1, 0, 1);
  }
  return { fraction: Math.max(0, Math.min(1, (now - s) / (e - s))), start: s, end: e };
}

/** "2027/1/13（三）" in the page language. */
export function fmtDate(d) {
  return d.toLocaleDateString(locale(), { year: "numeric", month: "numeric", day: "numeric", weekday: "short" });
}

/** What a countdown says: { num, unit, line } — "23" "天", or "今天". */
export function countdownWords(c) {
  if (!c) return { num: "—", unit: "", line: t("還沒有設定日期") };
  if (c.today) return { num: t("今天"), unit: "", line: t("就是今天") };
  if (c.secs != null && c.days === 0) {
    const h = Math.floor(c.secs / 3600);
    const m = Math.floor((c.secs % 3600) / 60);
    const num = h ? `${h}:${pad(m)}` : String(m);
    const unit = h ? t("小時") : t("分");
    return { num, unit, line: c.up ? t("已經過了 {n} {unit}", { n: num, unit }) : t("還有 {n} {unit}", { n: num, unit }) };
  }
  const num = String(c.days);
  return { num, unit: t("天"), line: c.up ? t("已經 {n} 天", { n: num }) : t("還有 {n} 天", { n: num }) };
}

// ───────── clocks ─────────

/** Common time zones for the picker (the full list when the browser has it). */
export function timeZones() {
  try {
    const all = Intl.supportedValuesOf?.("timeZone");
    if (all?.length) return all;
  } catch {}
  return ["Asia/Taipei", "Asia/Kuala_Lumpur", "Asia/Singapore", "Asia/Hong_Kong", "Asia/Shanghai", "Asia/Tokyo", "Asia/Seoul", "Asia/Bangkok", "Asia/Jakarta", "Asia/Manila", "Asia/Kolkata", "Asia/Dubai", "Europe/London", "Europe/Paris", "Europe/Berlin", "Europe/Moscow", "America/New_York", "America/Chicago", "America/Denver", "America/Los_Angeles", "America/Toronto", "America/Vancouver", "America/Sao_Paulo", "Australia/Sydney", "Australia/Perth", "Pacific/Auckland", "UTC"];
}

/** The city part of an IANA id: "Asia/Kuala_Lumpur" → "Kuala Lumpur". */
export const tzCity = (tz) => String(tz || "").split("/").pop().replace(/_/g, " ");

export function zoneTime(tz, h24 = true, now = new Date()) {
  try {
    return new Intl.DateTimeFormat(locale(), { hour: "2-digit", minute: "2-digit", hourCycle: h24 ? "h23" : "h12", timeZone: tz }).format(now);
  } catch {
    return "--:--";
  }
}

export function zoneDay(tz, now = new Date()) {
  try {
    return new Intl.DateTimeFormat(locale(), { month: "numeric", day: "numeric", weekday: "short", timeZone: tz }).format(now);
  } catch {
    return "";
  }
}

// ───────── pomodoro ─────────

/** The timer as shown: { phase, running, left (ms), round, rounds, done, total }. */
export function pomoOf(w, run, nowMs = Date.now()) {
  const v = withDefaults(w);
  const mins = { work: v.work, short: v.short, long: v.long };
  const phase = run?.phase || "work";
  const total = (mins[phase] || 25) * 60000;
  const left = run ? (run.running ? Math.max(0, run.ends_at - nowMs) : run.left || total) : total;
  return { phase, running: !!run?.running, left, total, round: run?.round || 0, rounds: v.rounds, done: !!run?.done, started: !!run };
}

export const mmss = (ms) => {
  const s = Math.ceil(ms / 1000);
  return `${pad(Math.floor(s / 60))}:${pad(s % 60)}`;
};

export const PHASE_NAME = { work: "專注", short: "短休息", long: "長休息" };

// ───────── mix ─────────

const BT_GLYPH = { headphones: "headphones", mouse: "mouse", trackpad: "mouse", keyboard: "keyboard", gamepad: "gamepad", phone: "phone" };

/** The rows of a mix widget: { type, name, percent, charging, glyph, agent, off, offline }. */
export function mixRows(w, state) {
  const myId = state?.cloud?.device_id || "";
  const mine = (dev) => !dev || dev === "this" || dev === myId;
  const remoteDev = (dev) => (state?.remote?.devices || []).find((d) => d.id === dev);
  return (w.entries || []).map((e) => {
    if (e.type === "divider") return { type: "divider" };
    if (e.type === "battery") {
      if (mine(e.device)) {
        const b = state?.battery;
        return { type: "battery", name: t("這台電腦"), percent: b?.percent ?? null, charging: !!b?.charging, glyph: state?.platform === "macos" ? "laptop" : "monitor" };
      }
      const d = remoteDev(e.device);
      const glyphName = d?.os === "ios" ? "phone" : d?.os === "macos" ? "laptop" : "monitor";
      // Offline: its battery is old, so show 斷線 instead of a number.
      if (d && !d.online) return { type: "battery", name: d.name, percent: null, charging: false, glyph: glyphName, offline: true };
      return { type: "battery", name: d?.name || t("裝置"), percent: d?.battery?.percent ?? null, charging: !!d?.battery?.charging, glyph: glyphName };
    }
    if (e.type === "bt") {
      const src = mine(e.device) ? null : remoteDev(e.device);
      const x = mine(e.device) ? (state?.devices || []).find((d) => d.id === e.id) : src?.bluetooth?.find((b) => b.id === e.id);
      // Read by a computer that is offline: the number is old, so show 斷線.
      if (src && !src.online) return { type: "bt", name: x?.name || e.name || t("藍牙裝置"), percent: null, charging: false, glyph: BT_GLYPH[x?.kind] || "headphones", offline: true };
      return { type: "bt", name: x?.name || e.name || t("藍牙裝置"), percent: x?.percent ?? null, charging: !!x?.charging, glyph: BT_GLYPH[x?.kind] || "headphones" };
    }
    if (e.type === "ai") {
      const q = (state?.quotas || []).find((r) => r.agent === e.agent && r.installed && r.ok) || (state?.remote?.agents || []).find((r) => r.agent === e.agent && r.ok);
      const g = q ? gauge({ ...q, windows: (q.windows || []).map((x) => ({ ...x, used_percent: x.used_percent ?? x.used })) }) : null;
      return { type: "ai", agent: e.agent, name: AGENTS[e.agent]?.name || e.agent, percent: g?.main != null ? Math.round(g.main) : null, level: g ? (g.blocked ? "off" : g.level) : "none" };
    }
    return { type: "unknown", name: e.type };
  });
}

// ───────── glyphs ─────────

const G = {
  countdown: `<rect x="20" y="26" width="60" height="54" rx="10"/><path d="M20 44h60M36 17v16M64 17v16"/>`,
  code: `<rect x="20" y="20" width="24" height="24" rx="5"/><rect x="56" y="20" width="24" height="24" rx="5"/><rect x="20" y="56" width="24" height="24" rx="5"/><path d="M58 58h6v6h-6zM72 72h6v6h-6z"/>`,
  barcode: `<path d="M22 24v52M32 24v52M38 24v52M48 24v52M56 24v52M62 24v52M72 24v52M78 24v52"/>`,
  clock: `<circle cx="50" cy="50" r="30"/><path d="M50 32v19l12 8"/>`,
  pomodoro: `<circle cx="50" cy="56" r="27"/><path d="M50 29v-9M38 28l12 7 12-7"/>`,
  mix: `<rect x="16" y="34" width="56" height="32" rx="8"/><path d="M80 44v12M30 44v12M42 44v12"/>`,
  progress: `<circle cx="50" cy="50" r="30"/><path d="M50 20a30 30 0 0 1 30 30"/>`,
  monitor: `<rect x="22" y="26" width="56" height="38" rx="5"/><path d="M40 76h20M50 64v12"/>`,
  laptop: `<rect x="26" y="30" width="48" height="32" rx="4"/><path d="M18 70h64"/>`,
  phone: `<rect x="36" y="20" width="28" height="60" rx="7"/><path d="M46 72h8"/>`,
  headphones: `<path d="M26 64v-12a24 24 0 0 1 48 0v12"/><rect x="20" y="58" width="13" height="20" rx="4"/><rect x="67" y="58" width="13" height="20" rx="4"/>`,
  mouse: `<rect x="34" y="22" width="32" height="56" rx="16"/><path d="M50 32v10"/>`,
  keyboard: `<rect x="16" y="32" width="68" height="36" rx="6"/><path d="M28 44h2M40 44h2M52 44h2M64 44h2M32 56h36"/>`,
  gamepad: `<path d="M30 38h40a12 12 0 0 1 12 12l3 12a7 7 0 0 1-11 6l-8-7H36l-8 7a7 7 0 0 1-11-6l3-12a12 12 0 0 1 12-12z"/><path d="M34 46v10M29 51h10"/>`,
};

/** A line glyph (100×100 box, `currentColor`). `color`: stroke colour instead. */
export function glyph(name, color = "", cls = "wglyph") {
  const stroke = color || "currentColor";
  return `<svg class="${cls}" viewBox="0 0 100 100" aria-hidden="true" fill="none" stroke="${stroke}" stroke-width="7" stroke-linecap="round" stroke-linejoin="round">${G[name] || G.countdown}</svg>`;
}

export function kindGlyph(w, color = "") {
  if (w.kind === "code" && w.format && w.format !== "qr") return glyph("barcode", color);
  return glyph(w.kind, color);
}

/** A small progress ring with the percent inside (`fraction` 0..1). */
export function ringSVG(fraction, color = COLORS.amber, cls = "wring", label = true) {
  const v = Math.max(0, Math.min(1, fraction || 0)) * 100;
  return `<svg class="${cls}" viewBox="0 0 100 100" aria-hidden="true"><circle cx="50" cy="50" r="40" fill="none" stroke="var(--track, #3a3070)" stroke-width="12"/>
    <circle cx="50" cy="50" r="40" fill="none" stroke="${color}" stroke-width="12" stroke-linecap="round" pathLength="100" stroke-dasharray="${v} 100" transform="rotate(-90 50 50)"/>
    ${label ? `<text x="50" y="52" text-anchor="middle" dominant-baseline="middle" font-size="26" font-weight="800" fill="currentColor">${Math.floor(v)}%</text>` : ""}</svg>`;
}

export const PERIOD_NAME = { year: "今年", month: "這個月", week: "這週", day: "今天", custom: "自訂期間" };

/** The code of a code widget, or null when its content is invalid. */
export function codeOf(w) {
  try {
    return encode(w.format || "qr", w.content || "");
  } catch {
    return null;
  }
}

/** One short line under a code: what scanning it does. Never shows a password. */
export function codeCaption(w) {
  if ((w.format || "qr") !== "qr") return "";
  const f = w.fields || {};
  if (w.qr_type === "wifi") return f.ssid ? t("掃描即可連上 Wi-Fi「{ssid}」", { ssid: f.ssid }) : t("掃描即可連上 Wi-Fi");
  if (w.qr_type === "contact") return t("掃描加入聯絡人");
  if (w.qr_type === "url") return String(w.content || "").replace(/^https?:\/\//, "").slice(0, 48);
  return "";
}

/** Copy the code as a PNG; where the clipboard can't take pictures, save the PNG instead. */
export async function copyCodeImage(code, name = "code") {
  const c = codeCanvas(code, 10);
  const blob = await new Promise((res) => c.toBlob(res, "image/png"));
  try {
    if (!blob || !navigator.clipboard?.write || typeof ClipboardItem === "undefined") throw new Error("no clipboard");
    await navigator.clipboard.write([new ClipboardItem({ "image/png": blob })]);
    return "copied";
  } catch {
    const a = document.createElement("a");
    a.href = c.toDataURL("image/png");
    a.download = `${String(name).replace(/[\\/:*?"<>|]+/g, "_") || "code"}.png`;
    document.body.append(a);
    a.click();
    a.remove();
    return "saved";
  }
}

// ───────── the widget drawn as a card (desktop card, panel popover, settings preview) ─────────

function bar(percent, lv) {
  const v = Math.max(0, Math.min(100, percent ?? 0));
  return `<span class="wbar"><i class="lv-${lv}" style="width:${v}%"></i></span>`;
}

/**
 * The body of a widget card (HTML). `opts`: { now (Date), big (panel popover: larger code),
 * controls (pomodoro buttons) }.
 */
export function cardHTML(w0, state, opts = {}) {
  const w = withDefaults(w0);
  const now = opts.now || new Date();
  const group = groupName(state, w.group);
  const tag = (s) => (s ? `<span class="wc-tag">${esc(s)}</span>` : "");
  const head = (g, right = group) => `<header class="wc-head">${g}<b class="wc-name">${esc(widgetName(w))}</b><span class="grow"></span>${tag(right)}</header>`;
  switch (w.kind) {
    case "countdown": {
      const c = countdownOf(w, now);
      const color = COLORS[w.color] || COLORS.amber;
      const words = countdownWords(c);
      const prefix = c?.up && !c.today ? `<span class="wc-pre">${esc(t("已經"))}</span>` : "";
      const prog = c?.progress != null ? `<span class="wbar wc-prog"><i style="width:${c.progress * 100}%;background:${color}"></i></span>` : "";
      const date = c ? fmtDate(c.target) + (w.time ? ` ${w.time}` : "") : "";
      return `${head(glyph("countdown", color), group || (c?.up ? t("正數") : ""))}
        <div class="wc-big" style="color:${color}">${prefix}<b>${esc(words.num)}</b><span>${esc(words.unit)}</span></div>
        <footer class="wc-foot"><span>${esc(date)}</span>${prog}</footer>`;
    }
    case "mix": {
      const rows = mixRows(w, state)
        .map((r) => {
          if (r.type === "divider") return `<li class="wm-div"></li>`;
          const icon = r.type === "ai" ? `<span class="wm-ai">${logoOnly(r.agent)}</span>` : glyph(r.glyph, "", "wglyph wm-g");
          const lv = r.type === "ai" ? r.level : level(r.percent);
          const val = r.offline ? t("斷線") : r.percent == null ? "—" : r.charging && r.percent >= 100 ? t("插電") : `${r.percent}%`;
          return `<li class="${r.percent == null ? "off" : ""}">${icon}<span class="wm-n">${esc(r.name)}</span>${bar(r.percent, lv)}<b class="wm-v${r.charging ? " chg" : ""}">${esc(val)}</b></li>`;
        })
        .join("");
      return `${head(glyph("mix"), group || t("混合"))}<ul class="wm">${rows || `<li class="wm-empty">${esc(t("還沒有加入項目"))}</li>`}</ul>`;
    }
    case "code": {
      const code = codeOf(w);
      const fmt = w.format === "ean13" ? "EAN-13" : w.format === "code128" ? "Code 128" : "QR";
      const cap = codeCaption(w);
      return `${head(kindGlyph(w, COLORS.amber), group || fmt)}
        <div class="wc-code${code?.kind === "bars" ? " bars" : ""}">${code ? codeSVG(code) : `<span class="wc-bad">${esc(t("內容無法產生條碼"))}</span>`}</div>
        ${cap ? `<p class="wc-cap">${esc(cap)}</p>` : ""}`;
    }
    case "clock": {
      const zones = (w.zones || []).length ? w.zones : [{ tz: Intl.DateTimeFormat().resolvedOptions().timeZone, label: "" }];
      const rows = zones
        .map((z) => `<li><span class="wz-l"><b>${esc(z.label || tzCity(z.tz))}</b><small>${esc(zoneDay(z.tz, now))}</small></span><b class="wz-t">${esc(zoneTime(z.tz, w.h24 !== false, now))}</b></li>`)
        .join("");
      return `${head(glyph("clock", COLORS.amber))}<ul class="wz">${rows}</ul>`;
    }
    case "pomodoro": {
      const p = pomoOf(w, state?.pomodoro?.[w.id], opts.nowMs ?? Date.now());
      const color = p.phase === "work" ? COLORS.red : COLORS.green;
      const ctl = opts.controls === false ? "" : `<div class="wp-acts">
          <button class="wbtn primary" data-pomo="toggle" data-id="${esc(w.id)}">${esc(t(p.running ? "暫停" : p.started && p.left < p.total ? "繼續" : "開始"))}</button>
          <button class="wbtn" data-pomo="skip" data-id="${esc(w.id)}">${esc(t("跳過"))}</button>
          <button class="wbtn" data-pomo="reset" data-id="${esc(w.id)}">${esc(t("重來"))}</button></div>`;
      return `${head(glyph("pomodoro", color))}
        <div class="wp${p.done ? " flash" : ""}"><b class="wp-t" style="color:${color}">${mmss(p.left)}</b>
        <span class="wp-s">${esc(t(PHASE_NAME[p.phase]))} · ${esc(t("第 {n}/{m} 輪", { n: Math.min(p.rounds, p.round + (p.phase === "work" ? 1 : 0)) || 1, m: p.rounds }))}</span></div>${ctl}`;
    }
    case "progress": {
      const p = progressOf(w, now);
      const left = p ? Math.max(0, Math.ceil((p.end - now) / 86400000)) : 0;
      const what = w.period === "year" ? t("{y} 年", { y: now.getFullYear() }) : t(PERIOD_NAME[w.period] || "今年");
      return `${head(glyph("progress", COLORS.amber))}
        <div class="wr">${ringSVG(p?.fraction ?? 0, COLORS.amber, "wring big")}
        <span class="wr-t"><b>${esc(t("{what}已過 {n}%", { what, n: Math.floor((p?.fraction ?? 0) * 100) }))}</b><small>${esc(p ? (w.period === "day" ? t("還剩 {h} 小時", { h: Math.max(0, Math.ceil((p.end - now) / 3600000)) }) : t("還剩 {n} 天", { n: left })) : t("請設定開始和結束日期"))}</small></span></div>`;
    }
    default:
      return `${head(glyph("countdown"))}<p class="wc-cap">${esc(t("這個小工具需要較新版本的 DW Bar"))}</p>`;
  }
}

/** The compact text of a capsule block: { glyph, text, ring, time } (time = running pomodoro end). */
export function blockParts(w0, state, nowMs = Date.now()) {
  const w = withDefaults(w0);
  const now = new Date(nowMs);
  switch (w.kind) {
    case "countdown": {
      const c = countdownOf(w, now);
      const words = countdownWords(c);
      const color = COLORS[w.color] || COLORS.amber;
      const n = c?.today ? words.num : c?.up ? t("已 {n} {unit}", { n: words.num, unit: words.unit }) : `${words.num} ${words.unit}`;
      return { glyph: glyph("countdown", color), text: `${widgetName(w)} ${n}`, title: `${widgetName(w)} · ${words.line}` };
    }
    case "clock": {
      const z = (w.zones || [])[0] || { tz: Intl.DateTimeFormat().resolvedOptions().timeZone, label: "" };
      const label = z.label || tzCity(z.tz);
      return { glyph: glyph("clock"), text: `${label} ${zoneTime(z.tz, w.h24 !== false, now)}`, title: (w.zones || []).map((x) => `${x.label || tzCity(x.tz)} ${zoneTime(x.tz, w.h24 !== false, now)}`).join("\n") || label };
    }
    case "progress": {
      const p = progressOf(w, now);
      const n = Math.floor((p?.fraction ?? 0) * 100);
      return { ring: ringSVG(p?.fraction ?? 0, COLORS.amber, "wring", false), text: `${n}%`, title: `${widgetName(w)} · ${n}%` };
    }
    case "pomodoro": {
      const run = state?.pomodoro?.[w.id];
      const p = pomoOf(w, run, nowMs);
      return {
        glyph: glyph("pomodoro", p.phase === "work" ? COLORS.red : COLORS.green),
        text: run ? mmss(p.left) : "",
        time: p.running ? run.ends_at : 0,
        done: p.done,
        title: `${widgetName(w)} · ${t(PHASE_NAME[p.phase])} ${mmss(p.left)}\n${t(p.running ? "點一下暫停" : "點一下開始")}`,
      };
    }
    case "code":
      return { glyph: kindGlyph(w, COLORS.amber), text: widgetName(w), title: `${widgetName(w)}\n${t("點一下放大")}` };
    default:
      return { glyph: glyph("countdown"), text: widgetName(w), title: widgetName(w) };
  }
}
