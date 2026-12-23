// 自訂工作列: which blocks the capsule shows, in what order and how each one looks.
// Shared by the capsule (drawing) and the settings page (editor + live preview).
import { AGENTS, gauge, t, imageHTML } from "./common.js";

/** Glyphs for device blocks, drawn in a 100×100 box with the `.pc-glyph` stroke. */
export const GLYPHS = {
  monitor: `<rect x="31" y="35" width="38" height="25" rx="3"/><path d="M44 66h12M50 60v6"/>`,
  laptop: `<rect x="33" y="37" width="34" height="22" rx="3"/><path d="M27 64h46"/>`,
  phone: `<rect x="39" y="30" width="22" height="40" rx="5"/><path d="M47 64h6"/>`,
  tablet: `<rect x="33" y="29" width="34" height="42" rx="4"/><path d="M46 65h8"/>`,
  headphones: `<path d="M33 60v-8a17 17 0 0 1 34 0v8"/><rect x="29" y="56" width="9" height="14" rx="3"/><rect x="62" y="56" width="9" height="14" rx="3"/>`,
  mouse: `<rect x="38" y="31" width="24" height="38" rx="12"/><path d="M50 37v8"/>`,
  keyboard: `<rect x="27" y="38" width="46" height="25" rx="4"/><path d="M35 46h2M43 46h2M51 46h2M59 46h2M65 46h1M37 55h26"/>`,
  gamepad: `<path d="M36 42h28a9 9 0 0 1 9 9l2 9a5 5 0 0 1-8 4l-6-5H39l-6 5a5 5 0 0 1-8-4l2-9a9 9 0 0 1 9-9z"/><path d="M38 48v8M34 52h8"/><path d="M61 50h.5M65 54h.5"/>`,
};
/** What a Bluetooth device's kind looks like. */
const KIND_GLYPH = { headphones: "headphones", mouse: "mouse", trackpad: "mouse", keyboard: "keyboard", gamepad: "gamepad", phone: "phone" };

export const KINDS = ["device", "ai", "logo", "split", "widget", "divider"];

/** A new block with every option at its default. */
export function blank(kind, id = "") {
  return { kind, id, icon: "auto", image: "", number: "follow", ring: true, charging: true, label: "" };
}

/** The built-in layout: this computer's battery (if on), then every detected AI. */
export function defaultItems(state) {
  const items = [];
  if (state.config.show_battery) items.push(blank("device", "this"));
  for (const q of state.quotas || []) if (q.installed) items.push(blank("ai", q.agent));
  return items;
}

/** The blocks to draw: the user's own list, or the built-in one. */
export function layoutItems(state) {
  const bar = state.config.bar;
  if (bar?.custom) return bar.items.map((i) => ({ ...blank(i.kind), ...i }));
  return defaultItems(state);
}

/** A device block's data: { name, percent, charging, low_power, glyph } or null when it can't be read. */
export function deviceData(item, state) {
  if (item.id === "this") {
    const b = state.battery;
    const glyph = state.platform === "macos" ? "laptop" : "monitor";
    return b ? { name: t("這台電腦"), percent: b.percent, charging: b.charging, low_power: !!b.low_power, glyph } : null;
  }
  const d = (state.devices || []).find((x) => x.id === item.id);
  return d ? { name: d.name, percent: d.percent, charging: d.charging, glyph: KIND_GLYPH[d.kind] || "phone" } : null;
}

/** The name a block goes by in the editor and in its tooltip. */
export function itemName(item, state) {
  if (item.kind === "split") return t("新膠囊");
  if (item.kind === "divider") return t("分隔線");
  if (item.kind === "widget") {
    const w = (state.widgets?.items || []).find((x) => x.id === item.id);
    return w ? w.name || t("小工具") : t("（已刪除的小工具）");
  }
  if (item.kind === "logo") return item.label || t("Logo");
  if (item.kind === "ai") return AGENTS[item.id]?.name || item.id;
  if (item.id === "this") return t("這台電腦");
  const d = (state.devices || []).find((x) => x.id === item.id);
  return d?.name || item.name || t("藍牙裝置");
}

const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);

/** The first letter of a word, for the "letter" icon. */
export function letterOf(text) {
  const ch = [...String(text || "").trim()][0] || "?";
  return ch.toUpperCase();
}

export function letterSVG(ch) {
  return `<text class="mono" x="50" y="50" dominant-baseline="central" text-anchor="middle">${esc(ch)}</text>`;
}

/**
 * The middle of a device ring: glyph, letter, custom picture or nothing. `mini` fills the
 * whole box (battery style, or no ring), as the battery style's computer did before.
 */
export function deviceCenter(item, data, name, charging, mini = false) {
  const badge = charging ? chargingBadge() : "";
  const disc = mini ? `<circle class="mini-bg" cx="50" cy="50" r="50"/>` : `<circle class="mini-bg" cx="50" cy="50" r="30"/>`;
  if (item.icon === "none") return { svg: badge, html: "" };
  if (item.icon === "letter") return { svg: `${disc}${letterSVG(letterOf(item.label || name))}${badge}`, html: "" };
  if (item.icon === "custom" && item.image) return { svg: badge, html: imageHTML(item.image) };
  const g = `<g class="pc-glyph">${GLYPHS[item.icon] || GLYPHS[data?.glyph] || GLYPHS.monitor}</g>`;
  const glyph = mini ? `<g transform="translate(50 50) scale(1.35) translate(-50 -50)">${g}</g>` : g;
  return { svg: `${disc}${glyph}${badge}`, html: "" };
}

export function chargingBadge() {
  return `<g class="pc-charge"><circle cx="76" cy="76" r="15"/><path d="M78 64 L69 78 H76 L73 89 L83 74 H76 Z"/></g>`;
}

/** A device's battery as one full circle in its level colour `lv` (no circle when ring is off). */
export function deviceRingSVG(percent, center, ring = true, lv = "none") {
  const v = Math.max(0, Math.min(100, percent ?? 0));
  const arc = ring
    ? `<circle class="trk trk-5" cx="50" cy="50" r="43"/>
       <circle class="arc arc-5 lap lv-${lv}" cx="50" cy="50" r="43" pathLength="100" transform="rotate(-90 50 50)" style="stroke-dashoffset:${100 - v}"/>`
    : "";
  return `<svg viewBox="0 0 100 100" aria-hidden="true">${arc}${center.svg}</svg>${center.html}`;
}

/** Whether the number beside a block is shown, from its own choice and the global switch. */
export function wantsNumber(item, showPercent) {
  if (item.number === "off") return false;
  if (item.number === "on" || item.number === "weekly") return true;
  return !!showPercent;
}

/** The number an AI block shows: { value, level } or null. */
export function aiNumber(item, reading) {
  if (!reading?.ok) return null;
  const g = gauge(reading);
  if (item.number === "weekly" && g.wk != null) return { value: g.wk, level: g.mode === "laps" ? g.level : "wk" };
  return g.main == null ? null : { value: g.main, level: g.level };
}

/** Split the blocks into capsules at every "split" ("divider" stays inside one). Empty capsules are dropped. */
export function groups(items) {
  const out = [[]];
  for (const i of items) {
    if (i.kind === "split") out.push([]);
    else out[out.length - 1].push(i);
  }
  return out.filter((g) => g.length);
}
