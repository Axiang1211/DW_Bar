import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  ACCESS_TTL_S,
  DEVICE_TTL_MS,
  ACCOUNT_IDLE_MS,
  SESSION_TTL_MS,
  accountIdFor,
  b64url,
  codeAccount,
  fromB64url,
  nextDue,
  normalEmail,
  parseDevice,
  parsePut,
  parseRefresh,
  parseSnapshot,
  rateCheck,
  signAccess,
  signState,
  validAppState,
  validRet,
  verifyAccess,
  verifyState,
  withParams,
} from '../server/account-core.js';

const SECRET = 'test-secret-0123456789abcdef';
const NOW = 1_766_300_000_000;
const A = 'AAAAAAAAAAAAAAAAAAAAAA';
const S = 'BBBBBBBBBBBBBBBB';
const D = 'device-0001';

test('accountId = base64url(sha256("dwbar-account:" + lower(email)))[0..22]', async () => {
  const id = await accountIdFor('  Someone@Example.COM ');
  assert.equal(id.length, 22);
  assert.match(id, /^[A-Za-z0-9_-]{22}$/);
  const { createHash } = await import('node:crypto');
  const want = createHash('sha256').update('dwbar-account:someone@example.com').digest('base64url').slice(0, 22);
  assert.equal(id, want);
  assert.equal(await accountIdFor('someone@example.com'), id, 'same email, same account');
  assert.notEqual(await accountIdFor('abc123@privaterelay.appleid.com'), id, 'Apple relay address is its own account');
  await assert.rejects(accountIdFor('not an email'));
  assert.equal(normalEmail('x@y'), '');
});

test('access token: signs, verifies, expires and resists tampering', async () => {
  const { token, exp } = await signAccess(SECRET, { a: A, s: S, d: D }, NOW);
  assert.equal(exp, Math.floor(NOW / 1000) + ACCESS_TTL_S);
  assert.match(token, /^v1\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/);
  const payload = JSON.parse(new TextDecoder().decode(fromB64url(token.split('.')[1])));
  assert.deepEqual(payload, { a: A, s: S, d: D, exp });

  const ok = await verifyAccess(SECRET, token, NOW + 1000);
  assert.equal(ok.ok, true);
  assert.deepEqual(ok.claims, { a: A, s: S, d: D, exp });

  assert.deepEqual(await verifyAccess(SECRET, token, NOW + ACCESS_TTL_S * 1000 + 1), { ok: false, error: 'expired' });
  assert.equal((await verifyAccess(SECRET, token, NOW + ACCESS_TTL_S * 1000 + 1, { allowExpired: true })).ok, true);
  assert.deepEqual(await verifyAccess('another-secret-0123456789', token, NOW), { ok: false, error: 'unauthorized' });

  const [v, , mac] = token.split('.');
  const forged = b64url(new TextEncoder().encode(JSON.stringify({ a: 'CCCCCCCCCCCCCCCCCCCCCC', s: S, d: D, exp: exp + 9999 })));
  assert.equal((await verifyAccess(SECRET, `${v}.${forged}.${mac}`, NOW)).error, 'unauthorized');
  assert.equal((await verifyAccess(SECRET, token.slice(0, -2) + 'xx', NOW)).error, 'unauthorized');
  assert.equal((await verifyAccess(SECRET, token.replace(/^v1/, 'v2'), NOW)).error, 'unauthorized');
  assert.equal((await verifyAccess(SECRET, '', NOW)).error, 'unauthorized');
  assert.equal((await verifyAccess('', token, NOW)).error, 'unauthorized');
});

test('OAuth state: signed, provider-bound, 10 minutes, and never accepted as an access token', async () => {
  const st = await signState(SECRET, { p: 'google', r: 'http://127.0.0.1:53682/callback', s: 'app-state_1', n: 'nonce' }, NOW);
  const v = await verifyState(SECRET, st, 'google', NOW + 1000);
  assert.equal(v.ok, true);
  assert.equal(v.state.r, 'http://127.0.0.1:53682/callback');
  assert.equal(v.state.s, 'app-state_1');
  assert.equal((await verifyState(SECRET, st, 'apple', NOW)).error, 'bad_state', 'other provider');
  const late = await verifyState(SECRET, st, 'google', NOW + 601_000);
  assert.equal(late.error, 'expired');
  assert.equal(late.state.s, 'app-state_1', 'expired state still says where to go back');
  assert.equal((await verifyState('another-secret-0123456789', st, 'google', NOW)).error, 'bad_state');
  const parts = st.split('.');
  const evil = b64url(new TextEncoder().encode(JSON.stringify({ p: 'google', r: 'dwbar://auth', s: 'x', n: 'n', exp: 9e9 })));
  assert.equal((await verifyState(SECRET, `${parts[0]}.${evil}.${parts[2]}`, 'google', NOW)).error, 'bad_state');
  assert.equal((await verifyAccess(SECRET, st, NOW)).error, 'unauthorized');
  // A state whose ret is not allowed is rejected even when signed
  const badRet = await signState(SECRET, { p: 'google', r: 'https://evil.example/', s: 'x', n: 'n' }, NOW);
  assert.equal((await verifyState(SECRET, badRet, 'google', NOW)).error, 'bad_state');
});

test('ret: only the desktop loopback or dwbar://auth', () => {
  for (const ok of ['dwbar://auth', 'http://127.0.0.1:53682/callback', 'http://127.0.0.1:1024/', 'http://127.0.0.1:65535/a/b_c-d', 'http://127.0.0.1:8080/']) {
    assert.equal(validRet(ok), true, ok);
  }
  for (const bad of [
    'dwbar://auth/x',
    'dwbar://evil',
    'https://127.0.0.1:53682/callback',
    'http://localhost:53682/callback',
    'http://127.0.0.1.evil.com:80/',
    'http://127.0.0.1:53682/callback?x=1',
    'http://127.0.0.1:53682/callback#x',
    'http://127.0.0.1:80/',
    'http://127.0.0.1:65536/',
    'http://127.0.0.1:053682/',
    'http://127.0.0.1:53682',
    'http://127.0.0.1:53682/../x',
    'http://user@127.0.0.1:53682/',
    'javascript:alert(1)',
    '',
    null,
    'http://127.0.0.1:53682/' + 'a'.repeat(200),
  ]) {
    assert.equal(validRet(bad), false, String(bad));
  }
  assert.equal(validAppState('a'.repeat(128)), true);
  assert.equal(validAppState('a'.repeat(129)), false);
  assert.equal(validAppState(''), false);
  assert.equal(validAppState('a b'), false);
  assert.equal(validAppState('Az09._~-'), true);
  assert.equal(withParams('dwbar://auth', { code: 'x.y', state: 's' }), 'dwbar://auth?code=x.y&state=s');
});

test('refresh tokens and one-time codes carry the account id', () => {
  const r = `${A}.${S}.${'c'.repeat(43)}`;
  assert.deepEqual(parseRefresh(r), { account: A, session: S });
  assert.equal(parseRefresh(`${A}.${S}`), null);
  assert.equal(parseRefresh(`${A}.${S}.short`), null);
  assert.equal(parseRefresh(`bad/id.${S}.${'c'.repeat(43)}`), null);
  assert.equal(codeAccount(`${A}.${'c'.repeat(43)}`), A);
  assert.equal(codeAccount(`${A}.${'c'.repeat(42)}`), null);
  assert.equal(codeAccount(123), null);
});

test('device info from sign-in', () => {
  assert.deepEqual(parseDevice({ id: 'mac-mini-01', name: ' 阿翔的 Mac mini\n', os: 'macos', kind: 'computer' }), {
    ok: true,
    device: { id: 'mac-mini-01', name: '阿翔的 Mac mini', os: 'macos', kind: 'computer' },
  });
  assert.equal(parseDevice({ id: 'iphone-0001', os: 'ios' }).device.kind, 'phone');
  assert.equal(parseDevice({ id: 'x', os: 'macos' }).ok, false);
  assert.equal(parseDevice({ id: 'mac-mini-01', os: 'linux' }).ok, false);
  assert.equal(parseDevice(null).ok, false);
});

const goodPut = () => ({
  name: '阿翔的 Mac mini',
  os: 'macos',
  kind: 'computer',
  app_version: '2.0.1',
  snapshot: {
    v: 2,
    at: 1766300000,
    battery: { percent: 80, charging: true },
    agents: [
      {
        agent: 'antigravity',
        name: 'Antigravity',
        ok: true,
        plan: 'Pro',
        notice: null,
        updated: 1766299990,
        account: '0123456789abcdef',
        windows: [{ period: 'five_hour', label: 'Claude and GPT models · 5 小時', group: 'Claude and GPT models', used: 81.2, resets_at: 1766312000 }],
      },
    ],
    bluetooth: [{ id: 'bt:a1b2c3d4e5f6', name: 'AirPods Pro', kind: 'headphones', percent: 80, charging: false }],
  },
});

test('PUT body: the contract example passes unchanged', () => {
  const r = parsePut(goodPut());
  assert.equal(r.ok, true);
  assert.deepEqual(r.put, goodPut());
});

test('PUT body: anything outside the contract is dropped, bad values fixed or rejected', () => {
  const body = goodPut();
  body.cookie = 'secret';
  body.snapshot.token = 'secret';
  body.snapshot.agents[0].access_token = 'secret';
  body.snapshot.agents[0].email = 'me@example.com';
  body.snapshot.agents[0].account = 'me@example.com'; // not a hash → null
  body.snapshot.agents[0].windows[0].used = 140; // clamped
  body.snapshot.agents[0].windows[0].period = 'year'; // unknown → other
  body.snapshot.agents.push({ agent: 'Bad Name', windows: [] });
  body.snapshot.bluetooth.push({ id: 'aa:bb', name: 'x' }); // id without bt: → dropped
  body.snapshot.bluetooth[0].kind = 'toaster';
  const r = parsePut(body);
  assert.equal(r.ok, true);
  const text = JSON.stringify(r.put);
  assert.doesNotMatch(text, /secret|me@example\.com|cookie|token/);
  assert.equal(r.put.snapshot.agents.length, 1);
  assert.equal(r.put.snapshot.agents[0].account, null);
  assert.equal(r.put.snapshot.agents[0].windows[0].used, 100);
  assert.equal(r.put.snapshot.agents[0].windows[0].period, 'other');
  assert.equal(r.put.snapshot.bluetooth.length, 1);
  assert.equal(r.put.snapshot.bluetooth[0].kind, 'other');

  assert.equal(parsePut({ ...goodPut(), os: 'android' }).error, 'bad_os');
  assert.equal(parsePut({ ...goodPut(), app_version: 'latest' }).error, 'bad_app_version');
  assert.equal(parsePut({ ...goodPut(), snapshot: { ...goodPut().snapshot, v: 1 } }).error, 'bad_snapshot');
  assert.equal(parsePut({ ...goodPut(), snapshot: { ...goodPut().snapshot, agents: 'x' } }).error, 'bad_snapshot');
  assert.equal(parsePut({ ...goodPut(), snapshot: { ...goodPut().snapshot, battery: { percent: 'full' } } }).error, 'bad_snapshot');
  assert.equal(parsePut([]).error, 'bad_body');
  assert.equal(parsePut({ ...goodPut(), snapshot: null }).put.snapshot, null);
  assert.equal(parseSnapshot({ v: 2, at: 1766300000, battery: null }).snapshot.agents.length, 0);
});

test('PUT body: list lengths are capped', () => {
  const body = goodPut();
  body.snapshot.agents = Array.from({ length: 100 }, (_, i) => ({ ...goodPut().snapshot.agents[0], agent: `a${i}` }));
  body.snapshot.agents[0].windows = Array.from({ length: 50 }, () => goodPut().snapshot.agents[0].windows[0]);
  assert.equal(parsePut(body).put.snapshot.agents.length, 32);
  assert.equal(parsePut(body).put.snapshot.agents[0].windows.length, 16);
});

test('rate limit: one PUT per 20 s', () => {
  assert.deepEqual(rateCheck(null, NOW), { ok: true });
  assert.deepEqual(rateCheck(NOW, NOW + 20_000), { ok: true });
  assert.deepEqual(rateCheck(NOW, NOW + 5_000), { ok: false, retryAfter: 15 });
  assert.deepEqual(rateCheck(NOW, NOW + 19_999), { ok: false, retryAfter: 1 });
  assert.deepEqual(rateCheck(NOW + 60_000, NOW), { ok: true }, 'clock went back');
});

test('retention deadlines', () => {
  assert.equal(nextDue({}), null);
  assert.equal(nextDue({ devices: [{ active: NOW }], sessions: [{ used: NOW }], seen: NOW }), NOW + DEVICE_TTL_MS);
  assert.equal(nextDue({ devices: [], sessions: [{ used: NOW }], seen: NOW }), NOW + SESSION_TTL_MS);
  assert.equal(nextDue({ devices: [], sessions: [], seen: NOW }), NOW + ACCOUNT_IDLE_MS);
});

test('PUT body from an iPhone: Bluetooth devices, one without a battery level', () => {
  const r = parsePut({
    name: 'iPad', os: 'ios', kind: 'phone', app_version: '2.0.7',
    snapshot: {
      v: 2, at: 1_797_000_000, battery: { percent: 64, charging: true }, agents: [],
      bluetooth: [
        { id: 'bt:6f1c2a34-9b0e-4c55-8a1d-0f3e5d7c9b21', name: 'MX Master 3S', kind: 'mouse', percent: 70, charging: false },
        { id: 'bt:ac800a010203', name: 'AirPods Pro', kind: 'headphones', percent: null, charging: false },
      ],
    },
  });
  assert.equal(r.ok, true);
  assert.deepEqual(r.put.snapshot.battery, { percent: 64, charging: true });
  assert.deepEqual(r.put.snapshot.bluetooth.map((b) => [b.name, b.percent]), [['MX Master 3S', 70], ['AirPods Pro', null]]);
});

test('PUT body: Low Power Mode (2.0.8) is kept, and only as true / false', () => {
  const battery = (b) => parseSnapshot({ v: 2, at: 1766300000, battery: b }).snapshot.battery;
  assert.deepEqual(battery({ percent: 64, charging: false, low_power: true }), { percent: 64, charging: false, low_power: true });
  assert.deepEqual(battery({ percent: 64, charging: false, low_power: false }), { percent: 64, charging: false, low_power: false });
  assert.deepEqual(battery({ percent: 64, charging: false, low_power: 'yes' }), { percent: 64, charging: false });
  assert.deepEqual(battery({ percent: 64, charging: false }), { percent: 64, charging: false }, 'older apps');
});
