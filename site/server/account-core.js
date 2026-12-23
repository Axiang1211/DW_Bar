// DW Bar 2.0.1 accounts — pure helpers (no Cloudflare runtime imports, unit-tested by
// site/test/account-core.test.js): base64url, hashing, the access token and the signed OAuth
// state, account IDs, `ret` validation and the PUT /api/devices/<id> body validation.
//
// Contract: /mnt/project-files/dw-bar-2.0.1-plan/api.md (shared with the desktop and iOS apps).

const enc = new TextEncoder();
const dec = new TextDecoder();

/* ---------------- constants ---------------- */

export const ACCESS_TTL_S = 3600; // access token: 1 hour
export const STATE_TTL_S = 600; // OAuth state: 10 minutes
export const CODE_TTL_MS = 60_000; // one-time code: 60 s, single use
export const DAY_MS = 86_400_000;
export const SESSION_TTL_MS = 180 * DAY_MS; // refresh token: 180 days, sliding
export const DEVICE_TTL_MS = 30 * DAY_MS; // device not updated for 30 days → deleted
export const ACCOUNT_IDLE_MS = 180 * DAY_MS; // account with no sessions for 180 days → deleted
export const ONLINE_S = 50 * 60; // `online` = updated within 50 minutes
export const PUT_GAP_MS = 20_000; // one PUT per device per 20 s
export const MAX_PUT_BYTES = 64 * 1024;
export const MAX_JSON_BYTES = 16 * 1024; // auth bodies (identity tokens are a few KB)
export const MAX_DEVICES = 50;

export const PROVIDERS = ['google', 'apple'];
export const OS = ['windows', 'macos', 'ios', 'watchos'];
export const KINDS = ['computer', 'phone'];
export const PERIODS = ['five_hour', 'day', 'week', 'month', 'other'];
export const BT_KINDS = ['headphones', 'mouse', 'keyboard', 'trackpad', 'gamepad', 'phone', 'other'];

export const ACCOUNT_ID = /^[A-Za-z0-9_-]{22}$/;
export const SESSION_ID = /^[A-Za-z0-9_-]{16}$/;
export const DEVICE_ID = /^[A-Za-z0-9_-]{8,64}$/;
const RANDOM_32 = /^[A-Za-z0-9_-]{43}$/;
const APP_STATE = /^[A-Za-z0-9._~-]{1,128}$/;

/* ---------------- encoding ---------------- */

export function b64url(bytes) {
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function fromB64url(s) {
  const bin = atob(String(s).replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((s.length + 3) % 4));
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

export const randomToken = (bytes = 32) => b64url(crypto.getRandomValues(new Uint8Array(bytes)));

export async function sha256(text) {
  return new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(text)));
}

export async function sha256hex(text) {
  return [...(await sha256(text))].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** Compare two strings without an early exit (hash comparisons). */
export function sameString(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/* ---------------- accounts ---------------- */

/** Lower-cased, trimmed email, or '' when it does not look like one. */
export function normalEmail(v) {
  const s = typeof v === 'string' ? v.trim().toLowerCase() : '';
  return s.length <= 254 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s) ? s : '';
}

/** accountId = base64url(sha256("dwbar-account:" + email))[0..22], email lower-cased. */
export async function accountIdFor(email) {
  const e = normalEmail(email);
  if (!e) throw new Error('bad email');
  return b64url(await sha256(`dwbar-account:${e}`)).slice(0, 22);
}

export const newSessionId = () => randomToken(12); // 16 chars

/** Refresh token `<accountId>.<sessionId>.<random 32B>` → parts, or null. */
export function parseRefresh(token) {
  if (typeof token !== 'string' || token.length > 100) return null;
  const p = token.split('.');
  if (p.length !== 3 || !ACCOUNT_ID.test(p[0]) || !SESSION_ID.test(p[1]) || !RANDOM_32.test(p[2])) return null;
  return { account: p[0], session: p[1] };
}

/** One-time code `<accountId>.<random 32B>` → accountId, or null. */
export function codeAccount(code) {
  if (typeof code !== 'string' || code.length > 80) return null;
  const p = code.split('.');
  return p.length === 2 && ACCOUNT_ID.test(p[0]) && RANDOM_32.test(p[1]) ? p[0] : null;
}

/* ---------------- signed tokens ---------------- */
// Access token: v1.<payload b64url>.<HMAC-SHA256 b64url> with payload { a, s, d, exp }.
// OAuth state:  st1.<payload>.<HMAC> with payload { p, r, s, n, exp } (provider, ret, app state, nonce).
// The prefix is part of the signed bytes, so one kind can never be passed off as the other.

async function hmac(secret, text) {
  const key = await crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return b64url(new Uint8Array(await crypto.subtle.sign('HMAC', key, enc.encode(text))));
}

async function sign(prefix, secret, payload) {
  const body = b64url(enc.encode(JSON.stringify(payload)));
  return `${prefix}.${body}.${await hmac(secret, `${prefix}.${body}`)}`;
}

/**
 * Verify a signed token. Returns { payload, expired } or null when the signature, prefix or
 * payload is wrong. `expired` is true when exp has passed (the caller decides what that means).
 */
async function open(prefix, secret, token, now) {
  if (!secret || typeof token !== 'string' || token.length > 2048) return null;
  const p = token.split('.');
  if (p.length !== 3 || p[0] !== prefix || !p[1] || !p[2]) return null;
  let expect;
  try {
    expect = await hmac(secret, `${prefix}.${p[1]}`);
  } catch {
    return null;
  }
  if (!sameString(expect, p[2])) return null;
  let payload;
  try {
    payload = JSON.parse(dec.decode(fromB64url(p[1])));
  } catch {
    return null;
  }
  if (!payload || typeof payload !== 'object' || typeof payload.exp !== 'number') return null;
  return { payload, expired: payload.exp * 1000 <= now };
}

export async function signAccess(secret, { a, s, d }, now = Date.now()) {
  const exp = Math.floor(now / 1000) + ACCESS_TTL_S;
  return { token: await sign('v1', secret, { a, s, d, exp }), exp };
}

/**
 * Check an access token. Returns { ok: true, claims } or { ok: false, error } where error is
 * 'expired' (valid signature, past exp — the client refreshes) or 'unauthorized'.
 * With allowExpired the claims come back even after exp (sign-out with an old token).
 */
export async function verifyAccess(secret, token, now = Date.now(), { allowExpired = false } = {}) {
  const r = await open('v1', secret, token, now);
  if (!r) return { ok: false, error: 'unauthorized' };
  const { a, s, d } = r.payload;
  if (!ACCOUNT_ID.test(a ?? '') || !SESSION_ID.test(s ?? '') || !DEVICE_ID.test(d ?? '')) return { ok: false, error: 'unauthorized' };
  if (r.expired && !allowExpired) return { ok: false, error: 'expired' };
  return { ok: true, claims: { a, s, d, exp: r.payload.exp } };
}

export async function signState(secret, { p, r, s, n }, now = Date.now()) {
  return sign('st1', secret, { p, r, s, n, exp: Math.floor(now / 1000) + STATE_TTL_S });
}

/**
 * Check the OAuth state the provider sent back. Returns { ok: true, state } or
 * { ok: false, error: 'bad_state' | 'expired', state? } — on 'expired' the (still authentic)
 * state is returned so the user can be sent back to the app with the error.
 */
export async function verifyState(secret, token, provider, now = Date.now()) {
  const r = await open('st1', secret, token, now);
  if (!r) return { ok: false, error: 'bad_state' };
  const st = r.payload;
  if (st.p !== provider || !validRet(st.r) || !validAppState(st.s) || typeof st.n !== 'string') return { ok: false, error: 'bad_state' };
  if (r.expired) return { ok: false, error: 'expired', state: st };
  return { ok: true, state: st };
}

/* ---------------- ret / app state ---------------- */

/**
 * Where the browser may be sent with the one-time code: the desktop app's loopback listener
 * `http://127.0.0.1:<port>/<path>` or the iOS scheme `dwbar://auth`. Nothing else — a code sent
 * anywhere else could be used by someone else.
 */
export function validRet(ret) {
  if (typeof ret !== 'string' || ret.length > 120) return false;
  if (ret === 'dwbar://auth') return true;
  const m = /^http:\/\/127\.0\.0\.1:([1-9][0-9]{3,4})\/([A-Za-z0-9_-]{1,32}(\/[A-Za-z0-9_-]{1,32}){0,3})?$/.exec(ret);
  return Boolean(m) && Number(m[1]) >= 1024 && Number(m[1]) <= 65535;
}

export const validAppState = (s) => typeof s === 'string' && APP_STATE.test(s);

/** `ret?k=v&…` — ret never has a query of its own (validRet). */
export const withParams = (ret, params) => `${ret}?${new URLSearchParams(params)}`;

/* ---------------- request bodies ---------------- */

const CONTROL = /[\u0000-\u001f\u007f-\u009f\u2028\u2029]/g;
/** Plain text: control characters removed, trimmed, at most n characters. */
export const clip = (v, n) => (typeof v === 'string' ? v.replace(CONTROL, '').trim().slice(0, n) : '');
const optText = (v, n) => (v == null ? null : clip(v, n) || null);
const finite = (v) => typeof v === 'number' && Number.isFinite(v);
/** Unix seconds (1970 … 2100) or null. */
const optTime = (v) => (finite(v) && v >= 0 && v < 4_102_444_800 ? Math.floor(v) : null);
const percent = (v) => (finite(v) ? Math.round(Math.min(100, Math.max(0, v)) * 10) / 10 : null);

/** An Apple Watch (2.0.9) counts as a phone, so apps that don't know it yet still show its battery. */
const defaultKind = (os) => (os === 'ios' || os === 'watchos' ? 'phone' : 'computer');

/** Device info sent with sign-in (exchange / native Apple). */
export function parseDevice(d) {
  if (!d || typeof d !== 'object' || Array.isArray(d)) return { ok: false, error: 'bad_device' };
  const id = String(d.id ?? '');
  if (!DEVICE_ID.test(id)) return { ok: false, error: 'bad_device' };
  const os = String(d.os ?? '');
  if (!OS.includes(os)) return { ok: false, error: 'bad_device' };
  const kind = KINDS.includes(d.kind) ? d.kind : defaultKind(os);
  return { ok: true, device: { id, name: clip(d.name, 64) || 'DW Bar', os, kind } };
}

function parseWindow(w) {
  if (!w || typeof w !== 'object') return null;
  const used = percent(w.used);
  if (used == null) return null;
  return {
    period: PERIODS.includes(w.period) ? w.period : 'other',
    label: clip(w.label, 80),
    group: optText(w.group, 64),
    used,
    resets_at: optTime(w.resets_at),
  };
}

function parseAgent(a) {
  if (!a || typeof a !== 'object') return null;
  const agent = String(a.agent ?? '');
  if (!/^[a-z0-9][a-z0-9_.-]{0,31}$/.test(agent)) return null;
  const account = a.account == null ? null : String(a.account);
  return {
    agent,
    name: clip(a.name, 64) || agent,
    ok: a.ok === true,
    plan: optText(a.plan, 64),
    notice: optText(a.notice, 200),
    updated: optTime(a.updated),
    account: account && /^[0-9a-f]{16}$/.test(account) ? account : null,
    windows: Array.isArray(a.windows) ? a.windows.slice(0, 16).map(parseWindow).filter(Boolean) : [],
  };
}

function parseBluetooth(b) {
  if (!b || typeof b !== 'object') return null;
  const id = String(b.id ?? '');
  if (!/^bt:[A-Za-z0-9:_-]{1,64}$/.test(id)) return null;
  return {
    id,
    name: clip(b.name, 64) || 'Bluetooth',
    kind: BT_KINDS.includes(b.kind) ? b.kind : 'other',
    percent: b.percent == null ? null : percent(b.percent),
    charging: b.charging === true,
  };
}

/**
 * The snapshot, rebuilt field by field: anything not in the contract is dropped, so nothing
 * else (credentials, cookies, prompts…) can be stored even if a client sends it by mistake.
 */
export function parseSnapshot(s) {
  if (s == null) return { ok: true, snapshot: null };
  if (typeof s !== 'object' || Array.isArray(s) || s.v !== 2) return { ok: false, error: 'bad_snapshot' };
  const at = optTime(s.at);
  if (at == null) return { ok: false, error: 'bad_snapshot' };
  let battery = null;
  if (s.battery != null) {
    const p = percent(s.battery?.percent);
    if (p == null) return { ok: false, error: 'bad_snapshot' };
    battery = { percent: p, charging: s.battery.charging === true };
    // Low Power Mode / energy saver, from 2.0.8 on; older apps don't send it.
    if (typeof s.battery.low_power === 'boolean') battery.low_power = s.battery.low_power;
  }
  if (s.agents != null && !Array.isArray(s.agents)) return { ok: false, error: 'bad_snapshot' };
  if (s.bluetooth != null && !Array.isArray(s.bluetooth)) return { ok: false, error: 'bad_snapshot' };
  return {
    ok: true,
    snapshot: {
      v: 2,
      at,
      battery,
      agents: (s.agents ?? []).slice(0, 32).map(parseAgent).filter(Boolean),
      bluetooth: (s.bluetooth ?? []).slice(0, 32).map(parseBluetooth).filter(Boolean),
    },
  };
}

/** PUT /api/devices/<id> body → { ok, put: { name, os, kind, app_version, snapshot } } or { ok: false, error }. */
export function parsePut(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'bad_body' };
  const os = String(body.os ?? '');
  if (!OS.includes(os)) return { ok: false, error: 'bad_os' };
  const app_version = clip(body.app_version, 32);
  if (!/^\d{1,4}\.\d{1,4}\.\d{1,4}([0-9A-Za-z.+-]{0,16})$/.test(app_version)) return { ok: false, error: 'bad_app_version' };
  const snap = parseSnapshot(body.snapshot);
  if (!snap.ok) return snap;
  return {
    ok: true,
    put: {
      name: clip(body.name, 64) || 'DW Bar',
      os,
      kind: KINDS.includes(body.kind) ? body.kind : defaultKind(os),
      app_version,
      snapshot: snap.snapshot,
    },
  };
}

/* ---------------- rate limit ---------------- */

/**
 * One call per `gapMs`. lastMs = time of the last accepted call (or null).
 * Returns { ok: true } or { ok: false, retryAfter } (whole seconds, at least 1).
 */
export function rateCheck(lastMs, now, gapMs = PUT_GAP_MS) {
  if (typeof lastMs !== 'number' || now - lastMs >= gapMs || now < lastMs) return { ok: true };
  return { ok: false, retryAfter: Math.max(1, Math.ceil((gapMs - (now - lastMs)) / 1000)) };
}

/* ---------------- views ---------------- */

export const isOnline = (updatedS, nowS) => typeof updatedS === 'number' && nowS - updatedS <= ONLINE_S;

/** When an account's next clean-up is due (ms), from its rows. null = nothing left to watch. */
export function nextDue({ devices = [], sessions = [], seen = null }) {
  const due = [
    ...devices.map((d) => d.active + DEVICE_TTL_MS),
    ...sessions.map((s) => s.used + SESSION_TTL_MS),
    ...(sessions.length === 0 && seen != null ? [seen + ACCOUNT_IDLE_MS] : []),
  ];
  return due.length ? Math.min(...due) : null;
}
