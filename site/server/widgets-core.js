// DW Bar 2.0.3 小工具 (widgets; 組合看板 since 2.0.6) — pure helpers, no Cloudflare imports (unit-tested by
// site/test/widgets.test.js): PUT /api/widgets body validation and the merge.
//
// Contract: docs/widgets-2.0.3.md (shared with the desktop and iOS apps; the merge must stay
// identical on all three).

import { DAY_MS, clip } from './account-core.js';

export const WIDGETS_MAX_BYTES = 64 * 1024;
export const WIDGETS_MAX_ITEMS = 200;
export const WIDGETS_MAX_GROUPS = 30;
export const WIDGETS_PUT_GAP_MS = 2_000; // one PUT per device per 2 s
export const TOMBSTONE_TTL_MS = 30 * DAY_MS;

export const WIDGET_ID = /^[A-Za-z0-9_-]{1,40}$/;
const KIND = /^[A-Za-z0-9_-]{1,32}$/;
const MAX_MS = 4_102_444_800_000; // year 2100
const FIELDS_MAX_BYTES = 2048;

const enc = new TextEncoder();
const bytes = (v) => enc.encode(JSON.stringify(v)).byteLength;
const isObj = (v) => v != null && typeof v === 'object' && !Array.isArray(v);
const num = (v, fallback = 0) => (typeof v === 'number' && Number.isFinite(v) ? v : fallback);
const ms = (v) => Math.floor(Math.min(MAX_MS, Math.max(0, num(v))));
const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, Math.round(v)));

export const emptyDoc = () => ({ v: 1, groups: [], items: [], deleted: [] });

/* ---------------- validation ---------------- */

/** Trim the listed string fields to their limits; a field of another type is removed (clients fill defaults). */
function strings(o, limits) {
  for (const [k, n] of Object.entries(limits)) {
    if (!(k in o)) continue;
    if (typeof o[k] === 'string') o[k] = clip(o[k], n);
    else delete o[k];
  }
}

function numbers(o, limits) {
  for (const [k, [lo, hi]] of Object.entries(limits)) {
    if (!(k in o)) continue;
    if (typeof o[k] === 'number' && Number.isFinite(o[k])) o[k] = clamp(o[k], lo, hi);
    else delete o[k];
  }
}

function bool(o, k) {
  if (k in o && typeof o[k] !== 'boolean') delete o[k];
}

/** Known per-kind fields, normalized in place. Unknown kinds and unknown fields pass through. */
const PER_KIND = {
  countdown(w) {
    strings(w, { date: 10, time: 5, repeat: 16, mode: 16, start: 10, color: 16 });
  },
  mix(w) {
    if (!('entries' in w)) return;
    if (!Array.isArray(w.entries)) return void delete w.entries;
    w.entries = w.entries
      .filter(isObj)
      .slice(0, 8)
      .map((e) => {
        const out = { ...e };
        strings(out, { type: 16, device: 64, id: 80, agent: 32 });
        return out;
      });
  },
  code(w) {
    strings(w, { format: 16, qr_type: 16 });
    // The exact text encoded: vCards carry line breaks, so only the length is limited.
    if ('content' in w) {
      if (typeof w.content === 'string') w.content = w.content.slice(0, 1000);
      else delete w.content;
    }
    if ('fields' in w && (!isObj(w.fields) || bytes(w.fields) > FIELDS_MAX_BYTES)) w.fields = {};
  },
  clock(w) {
    if ('zones' in w) {
      if (!Array.isArray(w.zones)) delete w.zones;
      else {
        w.zones = w.zones
          .filter((z) => isObj(z) && typeof z.tz === 'string')
          .slice(0, 4)
          .map((z) => {
            const out = { ...z };
            strings(out, { tz: 64, label: 60 });
            return out;
          });
      }
    }
    bool(w, 'h24');
  },
  pomodoro(w) {
    numbers(w, { work: [1, 180], short: [1, 180], long: [1, 180], rounds: [1, 12] });
  },
  progress(w) {
    strings(w, { period: 16, start: 10, end: 10 });
  },
  // 組合看板 (2.0.6): a grid of cells.
  board(w) {
    numbers(w, { cols: [2, 6] });
    if (!('cells' in w)) return;
    if (!Array.isArray(w.cells)) return void delete w.cells;
    w.cells = w.cells
      .filter(isObj)
      .slice(0, 16)
      .map((c) => {
        const out = { ...c };
        strings(out, { key: 40, type: 16, ref: 40, agent: 32, device: 64, id: 80, style: 16, color: 16, label: 30 });
        numbers(out, { x: [-1, 63], y: [-1, 63], w: [1, 6], h: [1, 4], zone: [0, 3] });
        for (const k of ['show_label', 'show_value', 'show_icon']) bool(out, k);
        return out;
      });
  },
};

/** One widget, or null when it can't be kept (bad id / kind, or local to its device). */
function parseItem(x) {
  if (!isObj(x) || x.local === true) return null;
  if (typeof x.id !== 'string' || !WIDGET_ID.test(x.id)) return null;
  if (typeof x.kind !== 'string' || !KIND.test(x.kind)) return null;
  const w = { ...x };
  w.name = clip(x.name, 60);
  w.group = typeof x.group === 'string' && WIDGET_ID.test(x.group) ? x.group : '';
  w.order = num(x.order);
  w.updated = ms(x.updated);
  PER_KIND[w.kind]?.(w);
  return w;
}

function parseGroup(x) {
  if (!isObj(x) || typeof x.id !== 'string' || !WIDGET_ID.test(x.id)) return null;
  const g = { ...x, name: clip(x.name, 60), updated: ms(x.updated) };
  if ('order' in x) g.order = num(x.order);
  return g;
}

function parseTomb(x) {
  if (!isObj(x) || typeof x.id !== 'string' || !WIDGET_ID.test(x.id)) return null;
  return { id: x.id, at: ms(x.at) };
}

/**
 * A document from any source, normalized: invalid entries dropped, duplicates folded with the
 * merge rule. Returns { ok: true, doc } or { ok: false, error: 'bad_request' | 'too_large' }.
 */
export function parseDoc(d) {
  if (!isObj(d)) return { ok: false, error: 'bad_request' };
  if (d.v != null && d.v !== 1) return { ok: false, error: 'bad_request' };
  for (const k of ['groups', 'items', 'deleted']) {
    if (d[k] != null && !Array.isArray(d[k])) return { ok: false, error: 'bad_request' };
  }
  const items = unionById([], (d.items ?? []).map(parseItem).filter(Boolean));
  const groups = unionById([], (d.groups ?? []).map(parseGroup).filter(Boolean));
  const deleted = unionTombs((d.deleted ?? []).map(parseTomb).filter(Boolean));
  if (items.length > WIDGETS_MAX_ITEMS || groups.length > WIDGETS_MAX_GROUPS) return { ok: false, error: 'too_large' };
  return { ok: true, doc: { v: 1, groups: groups.sort(byOrder), items: items.sort(byOrder), deleted: [...deleted.values()].sort(byId) } };
}

/** PUT /api/widgets body text `{ "doc": Document }` → { ok: true, doc } or { ok: false, error }. */
export function parseWidgetsPut(text) {
  if (typeof text !== 'string') return { ok: false, error: 'bad_request' };
  if (enc.encode(text).byteLength > WIDGETS_MAX_BYTES) return { ok: false, error: 'too_large' };
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    return { ok: false, error: 'bad_request' };
  }
  if (!isObj(body)) return { ok: false, error: 'bad_request' };
  return parseDoc(body.doc);
}

/** Does a (merged) document still fit the limits? */
export function withinLimits(doc) {
  return doc.items.length <= WIDGETS_MAX_ITEMS && doc.groups.length <= WIDGETS_MAX_GROUPS && bytes(doc) <= WIDGETS_MAX_BYTES;
}

/* ---------------- merge ---------------- */

const byId = (a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
/** `order` ascending, then id (UTF-16 code units; ids are ASCII, so the same as byte order). */
const byOrder = (a, b) => num(a.order) - num(b.order) || byId(a, b);

/** Union by id: a later entry replaces an earlier one only when its `updated` is larger (tie keeps the earlier). */
function unionById(first, second) {
  const map = new Map();
  for (const x of [...first, ...second]) {
    const cur = map.get(x.id);
    if (!cur || num(x.updated) > num(cur.updated)) map.set(x.id, x);
  }
  return [...map.values()];
}

function unionTombs(list) {
  const map = new Map();
  for (const t of list) {
    const cur = map.get(t.id);
    if (!cur || t.at > cur.at) map.set(t.id, t);
  }
  return map;
}

/**
 * Merge two documents (docs/widgets-2.0.3.md, "Merge"). `server` is the copy that wins ties: the
 * server's stored document on the server, the remote copy on a client. Items with `local: true`
 * are dropped unless keepLocal (clients keep their own).
 */
export function mergeWidgets(server, incoming, nowMs = Date.now(), { keepLocal = false } = {}) {
  const a = server ?? emptyDoc();
  const b = incoming ?? emptyDoc();
  const tombs = unionTombs([...(a.deleted ?? []), ...(b.deleted ?? [])]);
  // an entry survives its tombstone only when edited after it
  const alive = (x) => !(tombs.has(x.id) && tombs.get(x.id).at >= num(x.updated));
  const items = unionById(a.items ?? [], b.items ?? []).filter((x) => (keepLocal || x.local !== true) && alive(x));
  const groups = unionById(a.groups ?? [], b.groups ?? []).filter(alive);
  for (const x of [...items, ...groups]) tombs.delete(x.id);
  const cutoff = nowMs - TOMBSTONE_TTL_MS;
  const deleted = [...tombs.values()].filter((t) => t.at >= cutoff).sort(byId);
  return { v: 1, groups: groups.sort(byOrder), items: items.sort(byOrder), deleted };
}
