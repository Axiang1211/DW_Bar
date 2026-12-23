// AccountBox: one Durable Object (SQLite storage) per DW Bar account, idFromName(accountId).
// The logic lives in account-store.js; this file adds the Cloudflare parts — RPC methods for
// worker routes (server/auth.js) and the retention alarm.

import { DurableObject } from 'cloudflare:workers';
import { AccountStore } from './account-store.js';
import { appleConfig, appleRevoke } from './oidc.js';

const MIN_ALARM_GAP = 3_600_000; // run the clean-up at most hourly

export class AccountBox extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.store = new AccountStore(ctx.storage.sql);
  }

  /** Keep one alarm at the next retention deadline (device 30 d, session / account 180 d). */
  async schedule(now = Date.now()) {
    const next = this.store.nextCleanup();
    if (next == null) return;
    const want = Math.max(next, now + MIN_ALARM_GAP);
    const current = await this.ctx.storage.getAlarm();
    if (current == null || current > want) await this.ctx.storage.setAlarm(want);
  }

  async alarm() {
    const now = Date.now();
    const r = this.store.cleanup(now);
    if (r.gone) {
      await this.wipe();
      await this.revokeApple(r.apple);
      return;
    }
    if (r.next != null) await this.ctx.storage.setAlarm(Math.max(r.next, now + MIN_ALARM_GAP));
  }

  /* ---------- sign-in ---------- */

  /** Create / update the account and hand out a one-time code. */
  async signIn(info) {
    this.store.signIn(info);
    const code = await this.store.newCode();
    await this.schedule();
    return code;
  }

  /** One-time code + device → { ok, session, refresh, account } or { ok: false, error }. */
  async exchange(code, device) {
    if (!(await this.store.takeCode(code))) return { ok: false, error: 'bad_code' };
    return this.session(device);
  }

  /** Native Apple sign-in: account and session in one step. */
  async signInDirect(info, device) {
    this.store.signIn(info);
    return this.session(device);
  }

  async session(device) {
    const r = await this.store.newSession(device);
    if (!r.ok) return r;
    await this.schedule();
    return { ...r, device: device.id, account: this.store.summary() };
  }

  /** An iPhone signs in the Apple Watch paired with it → { ok, session, refresh, account } or { ok: false, error }. */
  async companion(claims, device) {
    if (!this.store.check(claims)) return { ok: false, error: 'signed_out' };
    if (!this.store.mayAddWatch(claims, device)) return { ok: false, error: 'forbidden' };
    return this.session(device);
  }

  async refresh(token) {
    const r = await this.store.refresh(token);
    return r.ok ? { ...r, account: this.store.summary() } : r;
  }

  /* ---------- signed-in calls (claims come from a verified access token) ---------- */

  check(claims) {
    return this.store.check(claims);
  }

  signOut(claims) {
    if (!this.store.check(claims)) return false;
    this.store.signOut(claims);
    return true;
  }

  account(claims) {
    return this.store.check(claims) ? this.store.view(claims.d) : null;
  }

  /** DELETE /api/account: everything at once, then Apple's grant is revoked (best effort). */
  async deleteAccount(claims) {
    if (!this.store.check(claims)) return false;
    const { apple } = this.store.deleteAll();
    await this.wipe();
    await this.revokeApple(apple);
    return true;
  }

  /** Drop the whole database (deleteAll removes the SQL tables too), then recreate empty tables. */
  async wipe() {
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.deleteAll();
    this.store = new AccountStore(this.ctx.storage.sql);
  }

  async revokeApple(list) {
    const cfg = appleConfig(this.env);
    if (!cfg) return;
    for (const entry of list ?? []) {
      const [clientId, token] = String(entry).split(' ');
      await appleRevoke(cfg, clientId, token);
    }
  }

  removeDevice(claims, id) {
    if (!this.store.check(claims)) return 'signed_out';
    return this.store.removeDevice(id) ? 'ok' : 'not_found';
  }

  async put(claims, put) {
    if (!this.store.check(claims)) return { ok: false, error: 'signed_out' };
    const r = this.store.put(claims.d, put);
    if (r.ok) await this.schedule();
    return r;
  }

  state(claims) {
    return this.store.check(claims) ? this.store.state() : null;
  }

  /** GET /api/widgets → { doc, updated }, or null when signed out. */
  widgets(claims) {
    return this.store.check(claims) ? this.store.widgetsGet() : null;
  }

  /** PUT /api/widgets (doc validated by parseWidgetsPut) → { ok, doc, updated } or { ok: false, error }. */
  putWidgets(claims, doc) {
    if (!this.store.check(claims)) return { ok: false, error: 'signed_out' };
    return this.store.widgetsPut(claims.d, doc);
  }
}
