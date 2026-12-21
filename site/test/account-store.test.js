import assert from 'node:assert/strict';
import { test } from 'node:test';
import { DatabaseSync } from 'node:sqlite';
import { ACCOUNT_IDLE_MS, CODE_TTL_MS, DEVICE_TTL_MS, PUT_GAP_MS, accountIdFor, codeAccount, parsePut } from '../server/account-core.js';
import { AccountStore } from '../server/account-store.js';

/** node:sqlite behind the Durable Object sql.exec interface */
function memorySql() {
  const db = new DatabaseSync(':memory:');
  return {
    exec(query, ...params) {
      if (!params.length && query.trim().split(';').filter((s) => s.trim()).length > 1) {
        db.exec(query);
        return { toArray: () => [] };
      }
      const rows = db.prepare(query).all(...params);
      return { toArray: () => rows.map((r) => ({ ...r })) };
    },
  };
}

const NOW = 1_766_300_000_000;
const MAC = { id: 'mac-mini-01', name: 'Mac mini', os: 'macos', kind: 'computer' };
const PHONE = { id: 'iphone-0001', name: 'iPhone', os: 'ios', kind: 'phone' };

async function fresh(email = 'someone@example.com') {
  const id = await accountIdFor(email);
  const db = new AccountStore(memorySql());
  db.signIn({ id, email, provider: 'google' }, NOW);
  return { id, db };
}

test('one-time code: right format, single use, 60 seconds', async () => {
  const { id, db } = await fresh();
  const code = await db.newCode(NOW);
  assert.equal(codeAccount(code), id);
  assert.equal(await db.takeCode(code, NOW + 1000), true);
  assert.equal(await db.takeCode(code, NOW + 2000), false, 'second use');
  const late = await db.newCode(NOW);
  assert.equal(await db.takeCode(late, NOW + CODE_TTL_MS + 1), false, 'too late');
  assert.equal(await db.takeCode(`${id}.${'x'.repeat(43)}`, NOW), false, 'made up');
});

test('providers add up on the same account', async () => {
  const { id, db } = await fresh();
  db.signIn({ id, email: 'someone@example.com', provider: 'apple', appleToken: 'svc tok' }, NOW);
  assert.deepEqual(db.summary(), { id, email: 'someone@example.com', providers: ['google', 'apple'] });
});

test('refresh rotates; the old token no longer works and its reuse ends the session', async () => {
  const { id, db } = await fresh();
  const s = await db.newSession(MAC, NOW);
  assert.equal(s.ok, true);
  assert.ok(s.refresh.startsWith(`${id}.${s.session}.`));
  const claims = { a: id, s: s.session, d: MAC.id };
  assert.equal(db.check(claims, NOW), true);

  const r1 = await db.refresh(s.refresh, NOW + 1000);
  assert.equal(r1.ok, true);
  assert.notEqual(r1.refresh, s.refresh);
  assert.equal(r1.device, MAC.id);
  const r2 = await db.refresh(r1.refresh, NOW + 2000);
  assert.equal(r2.ok, true);

  // someone replays the first (rotated) token → the whole session is revoked
  const replay = await db.refresh(s.refresh, NOW + 3000);
  assert.deepEqual(replay, { ok: false, error: 'signed_out', reuse: true });
  assert.equal((await db.refresh(r2.refresh, NOW + 4000)).ok, false, 'current token is gone too');
  assert.equal(db.check(claims, NOW + 4000), false, 'access token stops working at once');
});

test('app and widget racing with the same token: the loser is refused but the session lives', async () => {
  const { db } = await fresh();
  const s = await db.newSession(MAC, NOW);
  const win = await db.refresh(s.refresh, NOW + 1000);
  assert.equal(win.ok, true);
  const lose = await db.refresh(s.refresh, NOW + 2000);
  assert.deepEqual(lose, { ok: false, error: 'signed_out', race: true });
  assert.equal((await db.refresh(win.refresh, NOW + 3000)).ok, true, 'winner token still works');
});

test('a replay of the just-rotated token after the grace window revokes the session', async () => {
  const { db } = await fresh();
  const s = await db.newSession(MAC, NOW);
  const win = await db.refresh(s.refresh, NOW + 1000);
  const late = await db.refresh(s.refresh, NOW + 1000 + 61_000);
  assert.deepEqual(late, { ok: false, error: 'signed_out', reuse: true });
  assert.equal((await db.refresh(win.refresh, NOW + 70_000)).ok, false);
});

test('a guessed token for a real session does not revoke it', async () => {
  const { id, db } = await fresh();
  const s = await db.newSession(MAC, NOW);
  assert.equal((await db.refresh(`${id}.${s.session}.${'g'.repeat(43)}`, NOW)).ok, false);
  assert.equal((await db.refresh(s.refresh, NOW)).ok, true);
});

test('refresh token expires 180 days after last use (sliding)', async () => {
  const { db } = await fresh();
  const s = await db.newSession(MAC, NOW);
  const r = await db.refresh(s.refresh, NOW + 179 * 86_400_000);
  assert.equal(r.ok, true, 'still inside the window');
  assert.equal((await db.refresh(r.refresh, NOW + 179 * 86_400_000 + 181 * 86_400_000)).ok, false);
});

test('signing in again on the same device replaces its session', async () => {
  const { db } = await fresh();
  const a = await db.newSession(MAC, NOW);
  const b = await db.newSession(MAC, NOW + 1000);
  assert.equal((await db.refresh(a.refresh, NOW + 2000)).ok, false);
  assert.equal((await db.refresh(b.refresh, NOW + 2000)).ok, true);
});

test('PUT, state, rate limit and online flag', async () => {
  const { id, db } = await fresh();
  await db.newSession(MAC, NOW);
  await db.newSession(PHONE, NOW);
  const put = parsePut({ name: 'Mac mini', os: 'macos', kind: 'computer', app_version: '2.0.1', snapshot: { v: 2, at: 1766300000, battery: null, agents: [], bluetooth: [] } }).put;
  assert.deepEqual(db.put(MAC.id, put, NOW), { ok: true });
  assert.deepEqual(db.put(MAC.id, put, NOW + 5000), { ok: false, error: 'rate', retryAfter: 15 });
  assert.deepEqual(db.put(MAC.id, put, NOW + PUT_GAP_MS), { ok: true });
  const st = db.state(NOW + PUT_GAP_MS + 1000);
  const mac = st.devices.find((d) => d.id === MAC.id);
  assert.equal(mac.app_version, '2.0.1');
  assert.equal(mac.online, true);
  assert.deepEqual(mac.snapshot, put.snapshot);
  assert.equal(st.devices.find((d) => d.id === PHONE.id).snapshot, null);
  assert.equal(db.state(NOW + PUT_GAP_MS + 51 * 60_000).devices.find((d) => d.id === MAC.id).online, false);
  const view = db.view(PHONE.id, NOW);
  assert.equal(view.id, id);
  assert.equal(view.devices.length, 2);
  assert.equal(view.devices.find((d) => d.id === PHONE.id).current, true);
});

test('removing a device ends its session; sign-out removes this device', async () => {
  const { id, db } = await fresh();
  const mac = await db.newSession(MAC, NOW);
  const phone = await db.newSession(PHONE, NOW);
  assert.equal(db.removeDevice(MAC.id), true);
  assert.equal(db.removeDevice(MAC.id), false);
  assert.equal(db.check({ a: id, s: mac.session, d: MAC.id }, NOW), false);
  const pc = { a: id, s: phone.session, d: PHONE.id };
  db.signOut(pc);
  assert.equal(db.check(pc, NOW), false);
  assert.equal(db.view(null, NOW).devices.length, 0);
});

test('access check needs the right session and device', async () => {
  const { id, db } = await fresh();
  const s = await db.newSession(MAC, NOW);
  assert.equal(db.check({ a: id, s: s.session, d: PHONE.id }, NOW), false);
  assert.equal(db.check({ a: 'CCCCCCCCCCCCCCCCCCCCCC', s: s.session, d: MAC.id }, NOW), false);
});

test('retention: devices after 30 idle days, the account after 180 days with no session', async () => {
  const { db } = await fresh();
  const s = await db.newSession(MAC, NOW);
  const put = parsePut({ os: 'macos', app_version: '2.0.1', snapshot: null }).put;
  db.put(MAC.id, put, NOW);
  assert.equal(db.cleanup(NOW + DEVICE_TTL_MS - 1000).gone, false);
  assert.equal(db.deviceRows().length, 1);
  assert.equal(db.cleanup(NOW + DEVICE_TTL_MS + 1000).gone, false);
  assert.equal(db.deviceRows().length, 0, 'idle device deleted');
  // the session still works and brings the device back on its next use
  const r = await db.refresh(s.refresh, NOW + DEVICE_TTL_MS + 2000);
  assert.equal(r.ok, true);
  assert.equal(db.deviceRows().length, 1);
  // nobody signs in for 180 days: sessions lapse and the account goes
  const later = NOW + DEVICE_TTL_MS + 2000 + ACCOUNT_IDLE_MS + 1000;
  const c = db.cleanup(later);
  assert.equal(c.gone, true);
  assert.equal(db.summary(), null);
});

test('deleteAll removes everything and returns Apple tokens to revoke', async () => {
  const { id, db } = await fresh();
  db.signIn({ id, email: 'someone@example.com', provider: 'apple', appleToken: 'app.dwbar.signin rt1' }, NOW);
  const s = await db.newSession(MAC, NOW);
  assert.deepEqual(db.deleteAll(), { apple: ['app.dwbar.signin rt1'] });
  assert.equal(db.summary(), null);
  assert.equal((await db.refresh(s.refresh, NOW)).ok, false);
  assert.equal(await db.newCode(NOW), null);
});
