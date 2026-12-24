// One DW Bar account's data. Only needs a SQL executor (a Durable Object's ctx.storage.sql, or
// node:sqlite in site/test/account-store.test.js), so the logic is tested without Cloudflare.
// AccountBox (account-box.js) wraps it; there is one AccountBox per account (idFromName(accountId)).
//
// Tables (all inside this account's own Durable Object):
// - account:  one row — id, email (lower-cased), providers (JSON), created, seen (last use, ms),
//             apple (JSON list of "<client id> <refresh token>", only to revoke Apple's grant on deletion).
// - sessions: one per signed-in device — refresh token hash (never the token), previous hashes
//             (reuse detection), created / used (ms), device info.
// - codes:    one-time sign-in codes (hash only, 60 s, single use).
// - devices:  name, os, kind, app version, updated (s, last PUT), active (ms, last API use),
//             last_put (ms, rate limit), snapshot (JSON, already validated by parsePut).
// - widgets:  one row (k = 1) — the merged 小工具 document (JSON, docs/widgets-2.0.3.md) and when it
//             last changed (ms).
// - widget_puts: per device, the last accepted PUT /api/widgets (ms, 2 s rate limit).

import {
  ACCOUNT_IDLE_MS,
  CODE_TTL_MS,
  DEVICE_TTL_MS,
  MAX_DEVICES,
  PUT_GAP_MS,
  SESSION_TTL_MS,
  isOnline,
  newSessionId,
  nextDue,
  parseRefresh,
  randomToken,
  rateCheck,
  sameString,
  sha256hex,
} from './account-core.js';
import { WIDGETS_PUT_GAP_MS, emptyDoc, mergeWidgets, withinLimits } from './widgets-core.js';

const HOUR = 3_600_000;
const PREV_KEEP = 8;
/** How long a replay of the just-rotated refresh token counts as an app/widget race. */
const REUSE_GRACE_MS = 60_000;

export class AccountStore {
  /** @param {{ exec(query: string, ...params: unknown[]): { toArray(): any[] } }} sql */
  constructor(sql) {
    this.sql = sql;
    sql.exec(`
      CREATE TABLE IF NOT EXISTS account (
        id TEXT PRIMARY KEY, email TEXT NOT NULL, providers TEXT NOT NULL, created INTEGER NOT NULL,
        seen INTEGER NOT NULL, apple TEXT NOT NULL DEFAULT '[]'
      );
      CREATE TABLE IF NOT EXISTS sessions (
        id TEXT PRIMARY KEY, device TEXT NOT NULL, hash TEXT NOT NULL, prev TEXT NOT NULL DEFAULT '[]',
        created INTEGER NOT NULL, used INTEGER NOT NULL, name TEXT NOT NULL, os TEXT NOT NULL, kind TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS codes (hash TEXT PRIMARY KEY, created INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS devices (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, os TEXT NOT NULL, kind TEXT NOT NULL,
        app_version TEXT NOT NULL DEFAULT '', updated INTEGER NOT NULL, active INTEGER NOT NULL,
        last_put INTEGER, snapshot TEXT
      );
      CREATE TABLE IF NOT EXISTS widgets (k INTEGER PRIMARY KEY CHECK (k = 1), doc TEXT NOT NULL, updated INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS widget_puts (device TEXT PRIMARY KEY, at INTEGER NOT NULL);
    `);
  }

  rows(q, ...p) {
    return this.sql.exec(q, ...p).toArray();
  }

  row(q, ...p) {
    return this.rows(q, ...p)[0] ?? null;
  }

  run(q, ...p) {
    this.sql.exec(q, ...p);
  }

  get acc() {
    return this.row('SELECT * FROM account');
  }

  /* ---------------- sign-in ---------------- */

  /** Create the account or add the provider. appleToken: "<client id> <refresh token>" to keep. */
  signIn({ id, email, provider, appleToken = '' }, now = Date.now()) {
    const acc = this.acc;
    if (!acc) {
      this.run(
        'INSERT INTO account (id, email, providers, created, seen, apple) VALUES (?, ?, ?, ?, ?, ?)',
        id,
        email,
        JSON.stringify([provider]),
        Math.floor(now / 1000),
        now,
        JSON.stringify(appleToken ? [appleToken] : []),
      );
      return;
    }
    const providers = new Set(JSON.parse(acc.providers));
    providers.add(provider);
    const apple = JSON.parse(acc.apple);
    if (appleToken && !apple.includes(appleToken)) apple.push(appleToken);
    this.run('UPDATE account SET providers = ?, seen = ?, apple = ? WHERE id = ?', JSON.stringify([...providers]), now, JSON.stringify(apple.slice(-5)), acc.id);
  }

  async newCode(now = Date.now()) {
    const acc = this.acc;
    if (!acc) return null;
    const code = `${acc.id}.${randomToken(32)}`;
    this.run('DELETE FROM codes WHERE created < ?', now - CODE_TTL_MS);
    this.run('INSERT INTO codes (hash, created) VALUES (?, ?)', await sha256hex(code), now);
    return code;
  }

  /** One-time code: deleted on first use; true when it was valid. */
  async takeCode(code, now = Date.now()) {
    const hash = await sha256hex(String(code));
    const c = this.row('SELECT created FROM codes WHERE hash = ?', hash);
    if (!c) return false;
    this.run('DELETE FROM codes WHERE hash = ?', hash);
    return now - c.created <= CODE_TTL_MS && Boolean(this.acc);
  }

  /**
   * New session for a device (replaces that device's earlier session). Returns
   * { ok: true, session, refresh } or { ok: false, error: 'too_many_devices' | 'no_account' }.
   */
  async newSession(device, now = Date.now()) {
    // Hash first: every SQL step below then runs without an await in between (no interleaving).
    const acc0 = this.acc;
    if (!acc0) return { ok: false, error: 'no_account' };
    const session = newSessionId();
    const refresh = `${acc0.id}.${session}.${randomToken(32)}`;
    const hash = await sha256hex(refresh);
    const acc = this.acc;
    if (!acc) return { ok: false, error: 'no_account' };
    const known = this.row('SELECT id FROM devices WHERE id = ?', device.id);
    if (!known && this.row('SELECT COUNT(*) AS n FROM devices').n >= MAX_DEVICES) return { ok: false, error: 'too_many_devices' };
    this.run('DELETE FROM sessions WHERE device = ?', device.id);
    this.run(
      'INSERT INTO sessions (id, device, hash, prev, created, used, name, os, kind) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      session,
      device.id,
      hash,
      '[]',
      now,
      now,
      device.name,
      device.os,
      device.kind,
    );
    this.upsertDevice(device, now);
    this.run('UPDATE account SET seen = ? WHERE id = ?', now, acc.id);
    return { ok: true, session, refresh };
  }

  /** Only an iPhone may sign in a watch, and never under the id of a device that isn't a watch. */
  mayAddWatch(claims, device) {
    if (device.os !== 'watchos') return false;
    if (this.row('SELECT os FROM sessions WHERE id = ?', claims.s)?.os !== 'ios') return false;
    const known = this.row('SELECT os FROM devices WHERE id = ?', device.id) ?? this.row('SELECT os FROM sessions WHERE device = ?', device.id);
    return !known || known.os === 'watchos';
  }

  upsertDevice({ id, name, os, kind }, now) {
    this.run(
      `INSERT INTO devices (id, name, os, kind, updated, active) VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT (id) DO UPDATE SET name = excluded.name, os = excluded.os, kind = excluded.kind, active = excluded.active`,
      id,
      name,
      os,
      kind,
      Math.floor(now / 1000),
      now,
    );
  }

  /**
   * Rotate a refresh token. Returns { ok: true, session, device, refresh } or
   * { ok: false, error: 'signed_out' }. A token that was already rotated away (reuse — it may
   * have been copied) ends the whole session.
   */
  async refresh(token, now = Date.now()) {
    const parts = parseRefresh(token);
    if (!parts) return { ok: false, error: 'signed_out' };
    // Hash first, so the read-compare-rotate below has no await in it: two refreshes with the
    // same token can't both rotate.
    const hash = await sha256hex(token);
    const next = `${parts.account}.${parts.session}.${randomToken(32)}`;
    const nextHash = await sha256hex(next);
    const acc = this.acc;
    if (!acc || parts.account !== acc.id) return { ok: false, error: 'signed_out' };
    const s = this.row('SELECT * FROM sessions WHERE id = ?', parts.session);
    if (!s) return { ok: false, error: 'signed_out' };
    const prev = JSON.parse(s.prev);
    if (prev.some((h) => sameString(h, hash))) {
      // The app and its widget (two processes) can race to refresh with the same token. A replay
      // of the token rotated away moments ago is that race, not theft: refuse it but keep the
      // session, so the loser can re-read the new token the winner stored.
      if (prev.length && sameString(prev[prev.length - 1], hash) && now - s.used < REUSE_GRACE_MS) {
        return { ok: false, error: 'signed_out', race: true };
      }
      this.run('DELETE FROM sessions WHERE id = ?', s.id);
      return { ok: false, error: 'signed_out', reuse: true };
    }
    if (!sameString(s.hash, hash)) return { ok: false, error: 'signed_out' };
    if (now - s.used > SESSION_TTL_MS) {
      this.run('DELETE FROM sessions WHERE id = ?', s.id);
      return { ok: false, error: 'signed_out' };
    }
    this.run('UPDATE sessions SET hash = ?, prev = ?, used = ? WHERE id = ?', nextHash, JSON.stringify([...prev, s.hash].slice(-PREV_KEEP)), now, s.id);
    this.run('UPDATE account SET seen = ? WHERE id = ?', now, acc.id);
    this.touchDevice(s, now);
    return { ok: true, session: s.id, device: s.device, refresh: next };
  }

  /** The device row may have expired while its session lived on: bring it back from the session. */
  touchDevice(s, now) {
    const d = this.row('SELECT active FROM devices WHERE id = ?', s.device);
    if (!d) this.upsertDevice({ id: s.device, name: s.name, os: s.os, kind: s.kind }, now);
    else if (now - d.active > HOUR) this.run('UPDATE devices SET active = ? WHERE id = ?', now, s.device);
  }

  /**
   * Is the access token's session still alive? (Sign-out, device removal, reuse and account
   * deletion take effect at once, not when the 1-hour access token runs out.)
   */
  check(claims, now = Date.now()) {
    const acc = this.acc;
    if (!acc || claims.a !== acc.id) return false;
    const s = this.row('SELECT * FROM sessions WHERE id = ?', claims.s);
    if (!s || s.device !== claims.d) return false;
    if (now - s.used > HOUR) {
      this.run('UPDATE sessions SET used = ? WHERE id = ?', now, s.id);
      this.run('UPDATE account SET seen = ? WHERE id = ?', now, acc.id);
    }
    this.touchDevice(s, now);
    return true;
  }

  /** Sign out: this session and this device's data. */
  signOut(claims) {
    this.run('DELETE FROM sessions WHERE id = ?', claims.s);
    this.run('DELETE FROM sessions WHERE device = ?', claims.d);
    this.run('DELETE FROM devices WHERE id = ?', claims.d);
    this.run('DELETE FROM widget_puts WHERE device = ?', claims.d);
  }

  /** Remove a device (and end its session). false when there is no such device. */
  removeDevice(id) {
    const had = Boolean(this.row('SELECT id FROM devices WHERE id = ?', id) || this.row('SELECT id FROM sessions WHERE device = ?', id));
    this.run('DELETE FROM sessions WHERE device = ?', id);
    this.run('DELETE FROM devices WHERE id = ?', id);
    this.run('DELETE FROM widget_puts WHERE device = ?', id);
    return had;
  }

  /* ---------------- device data ---------------- */

  /** Store a validated PUT. Returns { ok: true } or { ok: false, error: 'rate', retryAfter }. */
  put(deviceId, put, now = Date.now()) {
    const d = this.row('SELECT last_put FROM devices WHERE id = ?', deviceId);
    const rate = rateCheck(d?.last_put ?? null, now, PUT_GAP_MS);
    if (!rate.ok) return { ok: false, error: 'rate', retryAfter: rate.retryAfter };
    this.run(
      `INSERT INTO devices (id, name, os, kind, app_version, updated, active, last_put, snapshot) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT (id) DO UPDATE SET name = excluded.name, os = excluded.os, kind = excluded.kind,
         app_version = excluded.app_version, updated = excluded.updated, active = excluded.active,
         last_put = excluded.last_put, snapshot = excluded.snapshot`,
      deviceId,
      put.name,
      put.os,
      put.kind,
      put.app_version,
      Math.floor(now / 1000),
      now,
      now,
      put.snapshot ? JSON.stringify(put.snapshot) : null,
    );
    return { ok: true };
  }

  /* ---------------- widgets ---------------- */

  /** GET /api/widgets: { doc, updated } (no document yet: the empty one and 0). */
  widgetsGet(now = Date.now()) {
    const w = this.row('SELECT doc, updated FROM widgets WHERE k = 1');
    if (!w) return { doc: emptyDoc(), updated: 0 };
    // merging with nothing only drops tombstones that ran out since the last PUT
    return { doc: mergeWidgets(JSON.parse(w.doc), null, now), updated: w.updated };
  }

  /**
   * PUT /api/widgets with a document already validated by parseWidgetsPut: merge it into the
   * stored one. Returns { ok: true, doc, updated } or { ok: false, error: 'rate', retryAfter } /
   * { ok: false, error: 'too_large' } (the merge would pass the limits; nothing is stored).
   */
  widgetsPut(deviceId, doc, now = Date.now()) {
    const last = this.row('SELECT at FROM widget_puts WHERE device = ?', deviceId);
    const rate = rateCheck(last?.at ?? null, now, WIDGETS_PUT_GAP_MS);
    if (!rate.ok) return { ok: false, error: 'rate', retryAfter: rate.retryAfter };
    const w = this.row('SELECT doc, updated FROM widgets WHERE k = 1');
    const merged = mergeWidgets(w ? JSON.parse(w.doc) : null, doc, now);
    if (!withinLimits(merged)) return { ok: false, error: 'too_large' };
    const text = JSON.stringify(merged);
    let updated = w?.updated ?? 0;
    if (text !== (w?.doc ?? JSON.stringify(emptyDoc()))) {
      updated = Math.max(now, updated + 1);
      this.run(
        'INSERT INTO widgets (k, doc, updated) VALUES (1, ?, ?) ON CONFLICT (k) DO UPDATE SET doc = excluded.doc, updated = excluded.updated',
        text,
        updated,
      );
    }
    this.run('INSERT INTO widget_puts (device, at) VALUES (?, ?) ON CONFLICT (device) DO UPDATE SET at = excluded.at', deviceId, now);
    return { ok: true, doc: merged, updated };
  }

  deviceRows() {
    return this.rows('SELECT * FROM devices ORDER BY updated DESC');
  }

  /** GET /api/state */
  state(now = Date.now()) {
    const nowS = Math.floor(now / 1000);
    return {
      now: nowS,
      devices: this.deviceRows().map((d) => ({
        ...deviceInfo(d, nowS),
        snapshot: d.snapshot ? JSON.parse(d.snapshot) : null,
      })),
    };
  }

  /** GET /api/account (current = the asking device). */
  view(currentDevice = null, now = Date.now()) {
    const acc = this.acc;
    if (!acc) return null;
    const nowS = Math.floor(now / 1000);
    return {
      id: acc.id,
      email: acc.email,
      providers: JSON.parse(acc.providers),
      created: acc.created,
      devices: this.deviceRows().map((d) => ({ ...deviceInfo(d, nowS), current: d.id === currentDevice })),
    };
  }

  /** Short form for the token responses. */
  summary() {
    const acc = this.acc;
    return acc ? { id: acc.id, email: acc.email, providers: JSON.parse(acc.providers) } : null;
  }

  /** Everything goes. Returns the Apple tokens to revoke. */
  deleteAll() {
    const acc = this.acc;
    const apple = acc ? JSON.parse(acc.apple) : [];
    for (const t of ['account', 'sessions', 'codes', 'devices', 'widgets', 'widget_puts']) this.run(`DELETE FROM ${t}`);
    return { apple };
  }

  /** When cleanup() should next run (ms), without changing anything. null = nothing to watch. */
  nextCleanup() {
    const acc = this.acc;
    if (!acc) return null;
    const sessions = this.rows('SELECT used FROM sessions');
    const devices = this.rows('SELECT active, updated FROM devices').map((d) => ({ active: Math.max(d.active, d.updated * 1000) }));
    return nextDue({ devices, sessions, seen: acc.seen });
  }

  /**
   * Retention: sessions unused for 180 days, devices inactive for 30 days, and the account itself
   * when it has had no session for 180 days. Returns { gone, next } (next: when to run again, ms).
   */
  cleanup(now = Date.now()) {
    this.run('DELETE FROM sessions WHERE used < ?', now - SESSION_TTL_MS);
    this.run('DELETE FROM devices WHERE active < ? AND (updated * 1000) < ?', now - DEVICE_TTL_MS, now - DEVICE_TTL_MS);
    this.run('DELETE FROM codes WHERE created < ?', now - CODE_TTL_MS);
    this.run('DELETE FROM widget_puts WHERE at < ?', now - DEVICE_TTL_MS);
    const acc = this.acc;
    const sessions = this.rows('SELECT used FROM sessions');
    if (!acc || (sessions.length === 0 && now - acc.seen >= ACCOUNT_IDLE_MS)) {
      const { apple } = this.deleteAll();
      return { gone: true, apple, next: null };
    }
    return { gone: false, apple: [], next: this.nextCleanup() };
  }
}

function deviceInfo(d, nowS) {
  return { id: d.id, name: d.name, os: d.os, kind: d.kind, app_version: d.app_version, updated: d.updated, online: isOnline(d.updated, nowS) };
}
