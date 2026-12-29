// Shared helpers for the capsule and settings pages.
import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { t, tb, locale } from "./i18n.js";

export { invoke, listen };
export { t, tb, setLang, lang, locale, localizePage } from "./i18n.js";

export const $ = (s, el = document) => el.querySelector(s);
export const $$ = (s, el = document) => [...el.querySelectorAll(s)];

/** Names, monograms (shown until / unless the logo loads) and account wording. */
export const AGENTS = {
  claude: { name: "Claude", mono: "C", cli: true, account: "Claude 帳號", site: "claude.ai" },
  codex: { name: "Codex", mono: "X", cli: true, account: "ChatGPT 帳號", site: "chatgpt.com，讀取 Codex 額度" },
  gemini: { name: "Gemini", mono: "G", account: "Google 帳號", button: "連結 Gemini（Google 帳號）", site: "gemini.google.com" },
  cursor: { name: "Cursor", mono: "Cu", account: "Cursor 帳號", site: "cursor.com，讀取本期方案額度" },
  windsurf: { name: "Windsurf", mono: "W", account: "Windsurf 帳號", site: "windsurf.com，讀取每日／每週額度" },
  deepseek: { name: "DeepSeek", mono: "D", account: "DeepSeek 帳號", site: "platform.deepseek.com，讀取 API 餘額（DSH）" },
  antigravity: { name: "Antigravity", mono: "A", local: true, account: "Antigravity", site: "打開 Antigravity 時自動讀取，不需要登入" },
  dw: { name: "DW Bar", mono: "DW" },
};

/**
 * Antigravity's model groups, as its own app names them, in each language. A group DW Bar
 * doesn't know is shown as Antigravity spells it.
 */
const GROUPS = { "claude and gpt models": "Claude / GPT 模型", "gemini models": "Gemini 模型" };
export function groupName(group) {
  const key = GROUPS[String(group ?? "").trim().toLowerCase()];
  return key ? t(key) : String(group ?? "");
}

/**
 * A window's label with its model group spelled out: "Claude / GPT 模型 · 5 小時".
 * Labels of AIs without groups are just translated.
 */
export function windowLabel(w) {
  if (!w) return "";
  const label = String(w.label ?? "");
  if (!w.group) return tb(label);
  const prefix = `${w.group} · `;
  const rest = label.startsWith(prefix) ? label.slice(prefix.length) : label === w.group ? "" : label;
  return rest ? `${groupName(w.group)} · ${tb(rest)}` : groupName(w.group);
}

/** True once a window's reset time has passed (the reading is older than the reset). */
export const resetPassed = (w) => !!w?.resets_at && w.resets_at <= Date.now() / 1000;

/**
 * Remaining percent (the prototype shows what is left, not what is used). A window whose
 * reset time has already passed counts as full until the next refresh brings new numbers.
 */
export const left = (w) => (w ? (resetPassed(w) ? 100 : Math.max(0, Math.min(100, 100 - w.used_percent))) : null);

/** ok ≥ 50 % left, warn ≥ 20 %, crit below. */
export function level(remaining) {
  if (remaining == null) return "none";
  if (remaining >= 50) return "ok";
  if (remaining >= 20) return "warn";
  return "crit";
}

/**
 * A device's battery level, the same everywhere: 50 % and up "ok" (green), 20 to 49 % "warn"
 * (orange), 19 % and below "crit" (red). In Low Power Mode / energy saver there is no green:
 * 20 % and up is "warn". Bluetooth devices have no such mode, so they never set `low_power`.
 */
export function batteryLevel(b) {
  const lv = level(b?.percent);
  return b?.low_power && lv === "ok" ? "warn" : lv;
}

export const win = (reading, period) => reading?.windows?.find((w) => w.period === period) || null;
/** Outer circle: the short window (5 h, else daily). Inner circle: the long one (week, else month). */
export const shortWin = (r) => win(r, "five_hour") || win(r, "day");
export const longWin = (r) => win(r, "week") || win(r, "month");

/** "14:30" today, "明天 {time}" tomorrow, "週四 09:00" within the week, "10/31 09:00" later. */
export function resetText(unix) {
  if (!unix) return "";
  const d = new Date(unix * 1000);
  const now = new Date();
  const hm = d.toLocaleTimeString(locale(), { hour: "2-digit", minute: "2-digit", hour12: false });
  // Calendar days between local midnights (rounded so a DST change doesn't skew it).
  const midnight = (x) => new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime();
  const days = Math.round((midnight(d) - midnight(now)) / 86400000);
  if (days === 0) return hm;
  if (days === 1) return t("明天 {time}", { time: hm });
  if (days >= 2 && days <= 6) return `${d.toLocaleDateString(locale(), { weekday: "short" })} ${hm}`;
  return `${d.getMonth() + 1}/${d.getDate()} ${hm}`;
}

/** "剛剛" / "12 分鐘前" / "3 小時前" / "2 天前". */
export function agoText(unix) {
  if (!unix) return "";
  const s = Math.max(0, Date.now() / 1000 - unix);
  if (s < 90) return t("剛剛");
  if (s < 3600) return t("{n} 分鐘前", { n: Math.round(s / 60) });
  if (s < 86400) return t("{n} 小時前", { n: Math.floor(s / 3600) });
  return t("{n} 天前", { n: Math.floor(s / 86400) });
}

/** "來自 Mac mini · 5 分鐘前" under numbers another computer of the account read. */
export function fromText(q) {
  const names = q.remote ? q.sources || [] : q.device ? [q.device] : [];
  return names.length || q.remote ? `${t("來自 {device}", { device: names.join(t("、")) })} · ${agoText(q.updated)}` : "";
}

/** "還有 2 小時 14 分" */
export function untilText(unix) {
  if (!unix) return "";
  let s = Math.max(0, unix - Date.now() / 1000);
  const d = Math.floor(s / 86400); s -= d * 86400;
  const h = Math.floor(s / 3600); s -= h * 3600;
  const m = Math.floor(s / 60);
  if (d) return t("{d} 天 {h} 小時", { d, h });
  if (h) return t("{h} 小時 {m} 分", { h, m });
  return t("{m} 分", { m });
}

// Ring geometry (夜紫琥珀): outer full circle = the short window (5 h), inner circle =
// the long one (weekly), a filled centre behind the letter / logo.
const R_OUT = 43;
const R_IN = 29.5;
const R_CTR = 25.5;

/**
 * Each AI's own icon, loaded at runtime from its official site (the same icon its
 * browser tab shows). Nothing is bundled with DW Bar; if every source fails the ring
 * keeps its monogram.
 *
 * The second value is how 極簡線條 finds the mark in that picture (the `dw-line-…` filters
 * below). Some sites serve the bare mark, others a mark on a filled square, and only the
 * mark may stay: "clear" = see-through background, "dim" = dark mark on a light square,
 * "bright" = light mark on a dark square, "coral" = white mark on Claude's orange.
 */
const LOGOS = {
  claude: [["https://claude.ai/apple-touch-icon.png", "coral"], ["https://claude.ai/favicon.ico", "clear"]],
  codex: [["https://chatgpt.com/apple-touch-icon.png", "dim"], ["https://chatgpt.com/favicon.ico", "dim"], ["https://www.google.com/s2/favicons?domain=chatgpt.com&sz=128", "dim"]],
  gemini: [["https://gemini.google.com/favicon.ico", "clear"], ["https://www.google.com/s2/favicons?domain=gemini.google.com&sz=64", "clear"]],
  antigravity: [["https://antigravity.google/favicon.ico", "clear"], ["https://www.google.com/s2/favicons?domain=antigravity.google&sz=64", "clear"]],
  cursor: [["https://cursor.com/apple-touch-icon.png", "bright"], ["https://cursor.com/favicon.ico", "bright"]],
  windsurf: [["https://windsurf.com/apple-touch-icon.png", "dim"], ["https://windsurf.com/favicon.ico", "dim"]],
  deepseek: [["https://www.deepseek.com/favicon.ico", "clear"], ["https://chat.deepseek.com/favicon.svg", "clear"]],
  dw: [["/logo.png", "clear"]],
};
const LINE = new Map(Object.values(LOGOS).flat());
const badLogos = new Set();

// <img> errors don't bubble, but they do pass the document in the capture phase.
document.addEventListener(
  "error",
  (e) => {
    const img = e.target;
    if (!(img instanceof HTMLImageElement) || !img.classList.contains("logo-img")) return;
    badLogos.add(img.getAttribute("src"));
    const next = (img.dataset.alt || "").split("|").filter((u) => u && !badLogos.has(u));
    if (next.length) {
      img.dataset.alt = next.slice(1).join("|");
      img.dataset.line = LINE.get(next[0]) || "clear";
      img.src = next[0];
    } else {
      // No picture: its letter underneath comes back.
      const box = img.parentElement;
      box?.previousElementSibling?.querySelector(".mono.under")?.classList.remove("under");
      box?.remove();
    }
  },
  true,
);

// Line style: `dw-line-…` keep the mark (in white; ring.css turns it dark on light themes) and
// make the icon's own background see-through. The last matrix row is the opacity: how far the
// pixel is from that background. The pictures come from other sites, so the page can't read
// their pixels; a filter can still work on them.
const lineFilter = (name, alpha) => `<filter id="dw-line-${name}" x="0" y="0" width="1" height="1" color-interpolation-filters="sRGB">
      <feColorMatrix values="0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  ${alpha}"/>
      <feComposite operator="in" in2="SourceGraphic"/></filter>`;

// Pixel style: an SVG filter that turns the icon into a coarse dot matrix.
if (!document.getElementById("dw-defs")) {
  const defs = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  defs.id = "dw-defs";
  defs.setAttribute("width", "0");
  defs.setAttribute("height", "0");
  defs.style.position = "absolute";
  defs.innerHTML = `<filter id="dw-px" x="0" y="0">
      <feFlood x="1" y="1" height="1" width="1"/><feComposite width="3" height="3"/>
      <feTile result="grid"/><feComposite in="SourceGraphic" in2="grid" operator="in"/>
      <feMorphology operator="dilate" radius="1"/></filter>
    ${lineFilter("clear", "0 0 0 0 1")}
    ${lineFilter("dim", "-0.266 -0.894 -0.09 0 1.15")}
    ${lineFilter("bright", "0.266 0.894 0.09 0 -0.15")}
    ${lineFilter("coral", "0 0 1.9 0 -0.7")}`;
  (document.body || document.documentElement).append(defs);
}

/** Logo style for every ring: mono / neon / acrylic / pixel / color. */
export function applyIconStyle(style) {
  document.documentElement.dataset.icons = style || "mono";
}

function logoHTML(agent) {
  const urls = (LOGOS[agent] || []).map(([u]) => u).filter((u) => !badLogos.has(u));
  if (!urls.length) return "";
  return `<span class="logo${agent === "dw" ? " own" : ""}"><img class="logo-img" alt="" draggable="false" referrerpolicy="no-referrer"
    src="${urls[0]}" data-line="${LINE.get(urls[0])}" data-alt="${urls.slice(1).join("|")}"></span>`;
}

/** A custom picture (自訂工作列), kept in its own colours. Only data: URLs are used. */
export function imageHTML(src) {
  if (!/^data:image\//.test(src || "")) return "";
  return `<span class="logo custom"><img alt="" draggable="false" src="${String(src).replace(/"/g, "&quot;")}"></span>`;
}

/**
 * The middle of a ring: `icon` is "auto" (official logo over its letter), "letter",
 * "custom" (`image`) or "none". Returns [letter shown in the SVG?, HTML laid over it].
 * A letter under a logo ("under") stays hidden unless the logo can't load: the line style
 * and see-through icons would let it show.
 */
function center(agent, { icon = "auto", image = "" } = {}) {
  if (icon === "letter") return [true, ""];
  if (icon === "none") return [false, ""];
  if (icon === "custom" && image) return [false, imageHTML(image)];
  return [true, logoHTML(agent)];
}

/** The letter in the middle of a ring (a 100×100 box). */
function monogram(agent, under) {
  const mono = AGENTS[agent]?.mono || agent.slice(0, 1).toUpperCase();
  return `<text class="mono${mono.length > 1 ? " mono-2" : ""}${under ? " under" : ""}" x="50" y="50" dominant-baseline="central" text-anchor="middle">${mono}</text>`;
}

/** Just the AI's logo (with its letter underneath as a fallback), for the battery style. */
export function logoOnly(agent, opts) {
  const [letter, over] = center(agent, opts);
  const text = letter ? monogram(agent, !!over) : "";
  return `<svg viewBox="0 0 100 100" aria-hidden="true"><circle class="mini-bg" cx="50" cy="50" r="50"/>
    ${text}</svg>${over}`;
}

let batSeq = 0;
/**
 * iPhone / Mac style battery: the fill is what is usable now (5-hour window, or the weekly
 * one for weekly-only AIs), coloured like the rings (grey when the weekly limit is spent);
 * the number sits inside and turns white over the fill. A thin line underneath is the
 * weekly limit when there is a 5-hour one. `lv`: another level colour (a device in Low Power Mode).
 */
export function batterySVG(reading, { number = true, lv = "" } = {}) {
  const g = gauge(reading);
  const v = Math.max(0, Math.min(100, g.main ?? 0));
  const id = `bat${++batSeq}`;
  const W = 33;
  const fillW = (W * v) / 100;
  const n = g.main == null ? "–" : Math.round(v);
  const txt = (cls) => `<text class="${cls}" x="19.5" y="10.4" dominant-baseline="central" text-anchor="middle">${n}</text>`;
  const weekly = g.mode === "split" && g.wk != null
    ? `<rect class="bat-wtrk" x="1" y="20.4" width="37" height="1.6" rx="0.8"/><rect class="bat-wk" x="1" y="20.4" width="${(37 * Math.max(0, Math.min(100, g.wk))) / 100}" height="1.6" rx="0.8"/>`
    : "";
  return `<svg viewBox="0 0 44 22.5" aria-hidden="true">
    <defs><clipPath id="${id}"><rect x="3" y="3.5" width="${fillW}" height="13"/></clipPath></defs>
    <rect class="bat-body" x="1" y="1.5" width="37" height="17" rx="5"/>
    <rect class="bat-nub" x="39.4" y="7" width="3" height="6" rx="1.5"/>
    <rect class="bat-fill lv-${lv || g.level}" x="3" y="3.5" width="${fillW}" height="13" rx="3.2"/>
    ${number ? txt("bat-num") + `<g clip-path="url(#${id})">${txt("bat-num on-fill")}</g>` : ""}
    ${weekly}</svg>`;
}

/** A computer glyph (laptop on macOS, monitor elsewhere) in a 100×100 box. */
function computerGlyph(os) {
  return os === "macos"
    ? `<g class="pc-glyph"><rect x="33" y="37" width="34" height="22" rx="3"/><path d="M27 64h46"/></g>`
    : `<g class="pc-glyph"><rect x="31" y="35" width="38" height="25" rx="3"/><path d="M44 66h12M50 60v6"/></g>`;
}

/** This computer's battery as a ring: one full circle in the level colour, a computer inside. */
export function computerRingSVG(battery, os) {
  const v = Math.max(0, Math.min(100, battery.percent));
  const bolt = battery.charging ? chargingBadge() : "";
  return `<svg viewBox="0 0 100 100" aria-hidden="true">
    <circle class="trk trk-5" cx="50" cy="50" r="${R_OUT}"/>
    <circle class="arc arc-5 lap lv-${batteryLevel(battery)}" cx="50" cy="50" r="${R_OUT}" pathLength="100" transform="rotate(-90 50 50)" style="stroke-dashoffset:${100 - v}"/>
    <circle class="mini-bg" cx="50" cy="50" r="30"/>
    ${computerGlyph(os)}${bolt}</svg>`;
}

/** A small lightning badge at the lower right (plugged in). */
function chargingBadge() {
  return `<g class="pc-charge"><circle cx="76" cy="76" r="15"/><path d="M78 64 L69 78 H76 L73 89 L83 74 H76 Z"/></g>`;
}

/** Just the computer glyph on a disc, for the battery style. */
export function computerOnly(os, charging = false) {
  return `<svg viewBox="0 0 100 100" aria-hidden="true"><circle class="mini-bg" cx="50" cy="50" r="50"/>
    <g transform="translate(50 50) scale(1.35) translate(-50 -50)">${computerGlyph(os)}</g>${charging ? chargingBadge() : ""}</svg>`;
}

/** An AI's ring. `opts` (自訂工作列): { icon, image } for the picture in the middle. */
export function ringSVG(agent, reading, opts) {
  const [letter, over] = center(agent, opts);
  return ringOnly(reading, letter ? monogram(agent, !!over) : "") + over;
}

function ringOnly(reading, label) {
  const g = gauge(reading);
  const off = (v) => (v == null ? 100 : 100 - v);
  if (g.mode === "laps") {
    // One long window as two laps: the outer circle is the first half, the inner the second.
    const outer = Math.max(0, Math.min(100, (g.main - 50) * 2));
    const inner = Math.max(0, Math.min(100, g.main * 2));
    return `<svg viewBox="0 0 100 100" aria-hidden="true">
    <circle class="trk trk-5" cx="50" cy="50" r="${R_OUT}"/>
    <circle class="arc arc-5 lap lv-${g.level}" cx="50" cy="50" r="${R_OUT}" pathLength="100" transform="rotate(-90 50 50)" style="stroke-dashoffset:${off(outer)}"/>
    <circle class="ctr" cx="50" cy="50" r="${R_CTR}"/>
    <circle class="trk trk-w" cx="50" cy="50" r="${R_IN}"/>
    <circle class="arc lap lap-i lv-${g.level}" cx="50" cy="50" r="${R_IN}" pathLength="100" transform="rotate(-90 50 50)" style="stroke-dashoffset:${off(inner)}"/>
    ${label}</svg>`;
  }
  return `<svg viewBox="0 0 100 100" aria-hidden="true">
    <circle class="trk trk-5" cx="50" cy="50" r="${R_OUT}"/>
    <circle class="arc arc-5 lv-${g.level}" cx="50" cy="50" r="${R_OUT}" pathLength="100" transform="rotate(-90 50 50)" style="stroke-dashoffset:${off(g.h5)}"/>
    <circle class="ctr" cx="50" cy="50" r="${R_CTR}"/>
    <circle class="trk trk-w" cx="50" cy="50" r="${R_IN}"/>
    <circle class="arc arc-w" cx="50" cy="50" r="${R_IN}" pathLength="100" transform="rotate(-90 50 50)" style="stroke-dashoffset:${off(g.wk)}"/>
    ${label}</svg>`;
}

/**
 * How a reading is drawn and judged.
 * - "split": the short window (5 h / day) as the outer circle, the long one (week / month) inside.
 *   When the long window is spent the short one can't be used, so it is `blocked` (drawn grey).
 * - "laps": only a long window (some AIs dropped the 5-hour limit): two full circles in the
 *   level colour — green while more than half is left, then the usual yellow / red.
 * `main` is the number to show; `effective` is what is really usable (0 when blocked).
 */
export function gauge(reading) {
  const s = shortWin(reading);
  const l = longWin(reading);
  const h5 = left(s);
  const wk = left(l);
  if (!s && l) return { mode: "laps", main: wk, wk, h5: null, blocked: false, level: level(wk), effective: wk };
  const blocked = s != null && wk != null && wk < 0.5;
  return { mode: "split", main: h5 ?? wk, h5, wk, blocked, level: blocked ? "off" : level(h5), effective: blocked ? 0 : h5 ?? wk };
}

/** Colour of one window's bar: "off" (blocked), "wk" (weekly purple) or the level. */
export function windowLevel(reading, w) {
  const g = gauge(reading);
  const long = w.period === "week" || w.period === "month";
  if (!long && g.blocked) return "off";
  if (long && g.mode === "split") return "wk";
  return level(left(w));
}

/** Apply the configured theme: "auto" follows Windows (prefers-color-scheme). */
export function applyTheme(theme) {
  const root = document.documentElement;
  if (theme === "dark" || theme === "light") root.dataset.theme = theme;
  else delete root.dataset.theme;
}

export function tooltip(reading) {
  const name = reading.name;
  if (!reading.ok) return `${name}\n${tb(reading.notice) || t("沒有資料")}`;
  const lines = [name];
  if (gauge(reading).blocked) lines.push(t("每週額度已用完，要等每週重置後才能再用"));
  for (const w of reading.windows) {
    const r = left(w);
    const reset = resetPassed(w) ? t("（已重置）") : w.resets_at ? t("（{time} 重置）", { time: resetText(w.resets_at) }) : "";
    lines.push(`${windowLabel(w)}　${t("剩 {n}%", { n: Math.round(r) })}${reset}`);
  }
  if (reading.device) lines.push(fromText(reading));
  if (reading.plan) lines.push(`${t("方案")}　${reading.plan}`);
  if (reading.balance) lines.push(`${t("餘額")}　${tb(reading.balance)}`);
  return lines.join("\n");
}

const escHtml = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/**
 * 額度條 (the bar from the logo): the short window (5 h, or the only window) as a thick
 * bar in its status colour, the weekly one as a thin purple bar with "剩 n%" after it, and
 * any other window as a thin bar in its own level colour. Empty for readings without windows.
 */
export function quotaBars(q) {
  if (!q?.ok || !q.windows?.length) return "";
  const s = shortWin(q);
  const l = longWin(q);
  const main = s || l || q.windows[0];
  const row = (w, thick, lv) => {
    const r = left(w);
    const val = thick ? "" : `<span class="qval">${escHtml(t("剩 {n}%", { n: Math.round(r) }))}</span>`;
    return `<div class="qrow${thick ? " main" : ""}"><span class="qlbl">${escHtml(windowLabel(w))}</span><span class="qbar${thick ? "" : " thin"}"><i class="lv-${lv}" style="width:${r}%"></i></span>${val}</div>`;
  };
  const out = [row(main, true, windowLevel(q, main))];
  if (s && l && main === s) out.push(row(l, false, "wk"));
  for (const w of q.windows) if (w !== main && !(w === l && s)) out.push(row(w, false, level(left(w))));
  return `<div class="qbars">${out.join("")}</div>`;
}

/** The one big number of a card: the usable percent of the main window, or null. */
export function bigNumber(q) {
  if (!q?.ok || !q.windows?.length) return null;
  const g = gauge(q);
  const main = shortWin(q) || longWin(q) || q.windows[0];
  return { value: Math.round(left(main)), blocked: g.blocked, label: windowLabel(main) };
}

/** The AI's own icon on a small rounded tile (cards, account rows). */
export function aiTile(agent, opts) {
  return `<span class="ring mini tile">${logoOnly(agent, opts)}</span>`;
}
