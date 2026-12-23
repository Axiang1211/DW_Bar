// End-to-end through site/worker.js with in-memory Durable Objects (node:sqlite) and a fake
// Google: sign-in → exchange → PUT → state → refresh → sign-out → delete; errors and limits.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { register } from 'node:module';
import { DatabaseSync } from 'node:sqlite';

// Stand-ins for the Workers-only modules (only class shapes are needed here).
const STUB = 'export class DurableObject { constructor(ctx, env) { this.ctx = ctx; this.env = env; } } export class EmailMessage { constructor(f, t, r) { this.from = f; this.to = t; this.raw = r; } }';
register(
  `data:text/javascript,${encodeURIComponent(`export async function resolve(s, c, next) { if (s.startsWith('cloudflare:')) return { url: 'data:text/javascript,' + ${JSON.stringify(encodeURIComponent(STUB))}, shortCircuit: true }; return next(s, c); }`)}`,
);

const { default: worker, AccountBox, Reports } = await import('../worker.js');

function memorySql() {
  const db = new DatabaseSync(':memory:');
  return {
    exec(query, ...params) {
      if (!params.length && query.trim().split(';').filter((s) => s.trim()).length > 1) {
        db.exec(query);
        return { toArray: () => [], one: () => null, rowsWritten: 0 };
      }
      const st = db.prepare(query);
      if (/^\s*(insert|update|delete)/i.test(query) && !/returning/i.test(query)) {
        const r = st.run(...params);
        return { toArray: () => [], one: () => null, rowsWritten: Number(r.changes) };
      }
      const rows = st.all(...params).map((r) => ({ ...r }));
      return { toArray: () => rows, one: () => rows[0], rowsWritten: rows.length };
    },
  };
}

function namespace(Cls, env) {
  const live = new Map();
  return {
    idFromName: (n) => n,
    get(id) {
      if (!live.has(id)) {
        let alarm = null;
        const storage = { sql: memorySql(), getAlarm: async () => alarm, setAlarm: async (t) => { alarm = t; }, deleteAlarm: async () => { alarm = null; } };
        // like the real thing, deleteAll drops the SQL tables too
        storage.deleteAll = async () => { storage.sql = memorySql(); };
        const ctx = { storage };
        live.set(id, new Cls(ctx, env));
      }
      return live.get(id);
    },
    live,
  };
}

async function google() {
  const { publicKey, privateKey } = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  );
  const jwk = { ...(await crypto.subtle.exportKey('jwk', publicKey)), kid: 'g1' };
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const sign = async (claims) => {
    const data = `${b64({ alg: 'RS256', kid: 'g1' })}.${b64(claims)}`;
    return `${data}.${Buffer.from(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', privateKey, new TextEncoder().encode(data))).toString('base64url')}`;
  };
  return { jwk, sign };
}

// One fake Google key for every test (the server caches Google's key set).
const GOOGLE = google();
const ORIGIN = 'https://dwbar.app.dreamsworld.top';
const RET = 'http://127.0.0.1:53682/callback';

async function setup({ configured = true } = {}) {
  const env = configured
    ? { SESSION_SECRET: 'test-session-secret-0123456789', GOOGLE_CLIENT_ID: 'web-client', GOOGLE_CLIENT_SECRET: 'web-secret' }
    : {};
  env.ACCOUNTS = namespace(AccountBox, env);
  env.REPORTS = namespace(Reports, env);
  env.ASSETS = { fetch: async () => new Response('asset') };
  const g = await GOOGLE;
  let nonce = null;
  globalThis.fetch = async (url, init) => {
    url = String(url);
    if (url === 'https://www.googleapis.com/oauth2/v3/certs') return Response.json({ keys: [g.jwk] });
    if (url === 'https://oauth2.googleapis.com/token') {
      const form = Object.fromEntries(init.body);
      if (form.code !== 'good-code') return new Response('{}', { status: 400 });
      const t = Math.floor(Date.now() / 1000);
      return Response.json({
        id_token: await g.sign({ iss: 'https://accounts.google.com', aud: 'web-client', sub: 'g-sub', email: 'Someone@Gmail.com', email_verified: true, exp: t + 600, iat: t, nonce }),
      });
    }
    throw new Error(`unexpected fetch ${url}`);
  };
  const call = (path, init = {}) => worker.fetch(new Request(`${ORIGIN}${path}`, init), env);
  const signIn = async () => {
    const start = await call(`/auth/google/start?ret=${encodeURIComponent(RET)}&state=app-state-1`);
    assert.equal(start.status, 302);
    const to = new URL(start.headers.get('Location'));
    assert.equal(to.origin, 'https://accounts.google.com');
    assert.equal(to.searchParams.get('redirect_uri'), `${ORIGIN}/auth/google/callback`);
    nonce = to.searchParams.get('nonce');
    const cb = await call(`/auth/google/callback?code=good-code&state=${encodeURIComponent(to.searchParams.get('state'))}`);
    assert.equal(cb.status, 302);
    const back = new URL(cb.headers.get('Location'));
    assert.equal(`${back.origin}${back.pathname}`, RET);
    assert.equal(back.searchParams.get('state'), 'app-state-1');
    assert.equal(back.searchParams.get('error'), null);
    return back.searchParams.get('code');
  };
  const post = (path, body, token) =>
    call(path, { method: 'POST', headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: JSON.stringify(body) });
  return { env, call, post, signIn };
}

const MAC = { id: 'mac-mini-01', name: 'Mac mini', os: 'macos', kind: 'computer' };
const PHONE = { id: 'iphone-0001', name: 'iPhone', os: 'ios', kind: 'phone' };
const putBody = (name = 'Mac mini') => ({
  name,
  os: 'macos',
  kind: 'computer',
  app_version: '2.0.1',
  snapshot: { v: 2, at: 1766300000, battery: { percent: 80, charging: true }, agents: [], bluetooth: [] },
});

test('full account flow', async () => {
  const { call, post, signIn } = await setup();
  const code = await signIn();
  assert.match(code, /^[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{43}$/);

  const ex = await post('/api/auth/exchange', { code, device: MAC });
  assert.equal(ex.status, 200);
  const t1 = await ex.json();
  assert.deepEqual(Object.keys(t1).sort(), ['access', 'access_expires', 'account', 'refresh']);
  assert.equal(t1.account.email, 'someone@gmail.com');
  assert.deepEqual(t1.account.providers, ['google']);
  assert.equal((await post('/api/auth/exchange', { code, device: MAC })).status, 401, 'code is single use');

  const auth = (t) => ({ Authorization: `Bearer ${t}` });
  const put = await call(`/api/devices/${MAC.id}`, { method: 'PUT', headers: auth(t1.access), body: JSON.stringify(putBody()) });
  assert.equal(put.status, 204);
  const again = await call(`/api/devices/${MAC.id}`, { method: 'PUT', headers: auth(t1.access), body: JSON.stringify(putBody()) });
  assert.equal(again.status, 429);
  assert.ok(Number(again.headers.get('Retry-After')) >= 1);
  assert.equal((await again.json()).error, 'rate');
  assert.equal((await call(`/api/devices/${PHONE.id}`, { method: 'PUT', headers: auth(t1.access), body: JSON.stringify(putBody()) })).status, 403);
  assert.equal((await call(`/api/devices/${MAC.id}`, { method: 'PUT', headers: auth(t1.access), body: 'x'.repeat(70 * 1024) })).status, 413);

  // second device on the same Google account sees the Mac
  const t2 = await (await post('/api/auth/exchange', { code: await signIn(), device: PHONE })).json();
  assert.equal(t2.account.id, t1.account.id);
  const state = await (await call('/api/state', { headers: auth(t2.access) })).json();
  const mac = state.devices.find((d) => d.id === MAC.id);
  assert.equal(mac.online, true);
  assert.equal(mac.snapshot.battery.percent, 80);
  const account = await (await call('/api/account', { headers: auth(t2.access) })).json();
  assert.equal(account.devices.length, 2);

  // refresh rotates; an immediate replay of the old token (app/widget race) is refused,
  // but the session and the new tokens keep working
  const r = await post('/api/auth/refresh', { refresh: t1.refresh });
  assert.equal(r.status, 200);
  const t1b = await r.json();
  assert.notEqual(t1b.refresh, t1.refresh);
  const reuse = await post('/api/auth/refresh', { refresh: t1.refresh });
  assert.equal(reuse.status, 401);
  assert.deepEqual(await reuse.json(), { error: 'signed_out' });
  assert.equal((await call('/api/state', { headers: auth(t1b.access) })).status, 200);

  // the phone removes the Mac, then signs out
  assert.equal((await call(`/api/devices/${MAC.id}`, { method: 'DELETE', headers: auth(t2.access) })).status, 204);
  assert.equal((await call(`/api/devices/${MAC.id}`, { method: 'DELETE', headers: auth(t2.access) })).status, 404);
  assert.equal((await post('/api/auth/signout', {}, t2.access)).status, 204);
  assert.deepEqual(await (await call('/api/state', { headers: auth(t2.access) })).json(), { error: 'signed_out' });
});

test('an iPhone signs in its Apple Watch', async () => {
  const { call, post, signIn } = await setup();
  const WATCH = { id: 'watch-0001', name: 'Apple Watch', os: 'watchos', kind: 'phone' };
  const auth = (t) => ({ Authorization: `Bearer ${t}` });
  const mac = await (await post('/api/auth/exchange', { code: await signIn(), device: MAC })).json();
  const phone = await (await post('/api/auth/exchange', { code: await signIn(), device: PHONE })).json();

  assert.equal((await post('/api/auth/companion', { device: WATCH })).status, 401, 'needs a session');
  assert.equal((await post('/api/auth/companion', { device: WATCH }, mac.access)).status, 403, 'only an iPhone');
  assert.equal((await post('/api/auth/companion', { device: { ...MAC, id: 'other-mac-1' } }, phone.access)).status, 403, 'only a watch');
  assert.equal((await post('/api/auth/companion', { device: { ...WATCH, id: MAC.id } }, phone.access)).status, 403, "never another device's id");
  assert.equal((await post('/api/auth/companion', { device: { id: 'x' } }, phone.access)).status, 400);

  const r = await post('/api/auth/companion', { device: WATCH }, phone.access);
  assert.equal(r.status, 200);
  const watch = await r.json();
  assert.equal(watch.account.id, phone.account.id);
  const body = { ...putBody('Apple Watch'), os: 'watchos', kind: undefined };
  assert.equal((await call(`/api/devices/${WATCH.id}`, { method: 'PUT', headers: auth(watch.access), body: JSON.stringify(body) })).status, 204);
  const seen = (await (await call('/api/state', { headers: auth(phone.access) })).json()).devices.find((d) => d.id === WATCH.id);
  assert.equal(seen.os, 'watchos');
  assert.equal(seen.kind, 'phone');
  assert.equal(seen.snapshot.battery.percent, 80);
  assert.equal((await post('/api/auth/companion', { device: WATCH }, watch.access)).status, 403, "a watch can't sign in another");

  // asking again (the answer got lost) replaces the watch's session; the iPhone keeps its own
  const again = await (await post('/api/auth/companion', { device: WATCH }, phone.access)).json();
  assert.equal((await call('/api/state', { headers: auth(watch.access) })).status, 401);
  assert.equal((await call('/api/state', { headers: auth(again.access) })).status, 200);
  assert.equal((await post('/api/auth/refresh', { refresh: again.refresh })).status, 200);

  // removed by the iPhone: signed out at once
  assert.equal((await call(`/api/devices/${WATCH.id}`, { method: 'DELETE', headers: auth(phone.access) })).status, 204);
  assert.equal((await call('/api/state', { headers: auth(again.access) })).status, 401);
  assert.equal((await call('/api/state', { headers: auth(phone.access) })).status, 200);
});

test('account deletion removes everything at once', async () => {
  const { call, post, signIn } = await setup();
  const t = await (await post('/api/auth/exchange', { code: await signIn(), device: MAC })).json();
  const auth = { Authorization: `Bearer ${t.access}` };
  assert.equal((await call('/api/account', { method: 'DELETE', headers: auth })).status, 204);
  assert.equal((await call('/api/account', { headers: auth })).status, 401);
  assert.equal((await post('/api/auth/refresh', { refresh: t.refresh })).status, 401);
  // signing in again right away starts a fresh, empty account
  const again = await (await post('/api/auth/exchange', { code: await signIn(), device: PHONE })).json();
  assert.equal(again.account.id, t.account.id);
  const view = await (await call('/api/account', { headers: { Authorization: `Bearer ${again.access}` } })).json();
  assert.deepEqual(view.devices.map((d) => d.id), [PHONE.id]);
});

test('errors: bad ret, bad tokens, not configured', async () => {
  const { call, post } = await setup();
  const bad = await call(`/auth/google/start?ret=${encodeURIComponent('https://evil.example/')}&state=x`);
  assert.equal(bad.status, 400);
  assert.match(bad.headers.get('Content-Type'), /text\/html/);
  assert.match(await bad.text(), /登入連結無效/);
  assert.equal((await call('/auth/google/callback?code=x&state=forged')).status, 400);
  assert.equal((await call('/api/state')).status, 401);
  assert.deepEqual(await (await call('/api/state', { headers: { Authorization: 'Bearer v1.x.y' } })).json(), { error: 'unauthorized' });
  assert.equal((await post('/api/auth/exchange', { code: 'nope', device: MAC })).status, 401);
  assert.equal((await post('/api/auth/refresh', { refresh: 'nope' })).status, 401);
  assert.equal((await post('/api/auth/exchange', { code: 'x', device: { id: 'bad' } })).status, 401);
  assert.equal((await call('/api/auth/exchange', { method: 'POST', body: '{' })).status, 400);
  assert.equal((await call('/api/nothing')).status, 404);

  const off = await setup({ configured: false });
  const r = await off.post('/api/auth/exchange', { code: 'x', device: MAC });
  assert.equal(r.status, 503);
  assert.deepEqual(await r.json(), { error: 'not_configured' });
  const s = await off.call(`/auth/google/start?ret=${encodeURIComponent('dwbar://auth')}&state=abc`);
  assert.equal(s.status, 302);
  assert.equal(s.headers.get('Location'), 'dwbar://auth?error=not_configured&state=abc');
  assert.deepEqual(await (await off.call('/api/auth/config')).json(), { google: false, apple: false, apple_native: false });
  assert.equal((await off.call('/admin/')).status, 503);
});

test('error reports: accepted, public only after review', async () => {
  const { call, env } = await setup();
  const report = { v: 1, platform: 'macos', kind: 'usage', code: 'usage.claude.http', device: 'mac-mini-01', version: '2.0.1', os: 'macOS 26', message: 'HTTP 500', log: 'x', lang: 'zh-Hant' };
  const res = await call('/api/report', { method: 'POST', body: JSON.stringify(report) });
  assert.equal(res.status, 200);
  assert.equal((await res.json()).ok, true);
  assert.equal((await call('/api/report', { method: 'POST', body: JSON.stringify({ ...report, platform: 'android' }) })).status, 400);
  assert.deepEqual(await (await call('/api/issues')).json(), [], 'new issues are hidden');
  const db = env.REPORTS.get('global');
  db.setStatus('macos|usage|usage.claude.http', 'seen');
  const list = await (await call('/api/issues')).json();
  assert.equal(list.length, 1);
  assert.equal(list[0].title['zh-Hant'], 'Mac・Claude：讀取用量失敗');
  assert.equal(list[0].title.en, 'Mac・Claude: reading usage failed');
  assert.ok(list[0].title['zh-Hans']);
  assert.equal(list[0].email, undefined, 'no private fields in the public list');
});

test('Apple: web form_post callback and native sign-in land in the same account as Google', async () => {
  const { env, call, post, signIn } = await setup();
  const ec = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
  Object.assign(env, {
    APPLE_SERVICES_ID: 'app.dwbar.signin',
    APPLE_TEAM_ID: 'TEAM123456',
    APPLE_KEY_ID: 'KEY1234567',
    APPLE_PRIVATE_KEY: Buffer.from(await crypto.subtle.exportKey('pkcs8', ec.privateKey)).toString('base64'),
  });
  const g = await GOOGLE;
  const googleFetch = globalThis.fetch;
  const tokenCalls = [];
  globalThis.fetch = async (url, init) => {
    if (String(url) === 'https://appleid.apple.com/auth/keys') return Response.json({ keys: [g.jwk] });
    if (String(url) === 'https://appleid.apple.com/auth/token') {
      tokenCalls.push(Object.fromEntries(init.body));
      return Response.json({ refresh_token: 'apple-rt' });
    }
    if (String(url) === 'https://appleid.apple.com/auth/revoke') {
      tokenCalls.push({ revoke: Object.fromEntries(init.body).token });
      return new Response(null, { status: 200 });
    }
    return googleFetch(url, init);
  };
  const t = Math.floor(Date.now() / 1000);
  const start = await call(`/auth/apple/start?ret=${encodeURIComponent('dwbar://auth')}&state=ios-1`);
  const to = new URL(start.headers.get('Location'));
  assert.equal(to.searchParams.get('response_mode'), 'form_post');
  const idToken = await g.sign({ iss: 'https://appleid.apple.com', aud: 'app.dwbar.signin', sub: 'apple-sub', email: 'someone@gmail.com', email_verified: 'true', exp: t + 600, iat: t, nonce: to.searchParams.get('nonce') });
  const cb = await call('/auth/apple/callback', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ state: to.searchParams.get('state'), id_token: idToken, code: 'apple-code' }).toString(),
  });
  assert.equal(cb.status, 303);
  const back = new URL(cb.headers.get('Location'));
  assert.equal(back.protocol, 'dwbar:');
  assert.equal(back.searchParams.get('state'), 'ios-1');
  assert.equal(tokenCalls[0].client_id, 'app.dwbar.signin');
  const tA = await (await post('/api/auth/exchange', { code: back.searchParams.get('code'), device: PHONE })).json();
  const tG = await (await post('/api/auth/exchange', { code: await signIn(), device: MAC })).json();
  assert.equal(tA.account.id, tG.account.id, 'same verified email → same account');
  assert.deepEqual(tG.account.providers.sort(), ['apple', 'google']);

  // native iOS: audience is the bundle id, the body carries the device
  const native = await g.sign({ iss: 'https://appleid.apple.com', aud: 'app.dwbar.ios', sub: 'apple-sub', email: 'someone@gmail.com', email_verified: true, exp: t + 600, iat: t });
  const n = await post('/api/auth/apple', { identityToken: native, name: '阿翔', device: { id: 'ipad-00001', name: 'iPad', os: 'ios', kind: 'phone' } });
  assert.equal(n.status, 200);
  assert.equal((await n.json()).account.id, tG.account.id);
  assert.equal((await post('/api/auth/apple', { identityToken: native })).status, 400, 'device is required');
  const wrongAud = await g.sign({ iss: 'https://appleid.apple.com', aud: 'app.dwbar.signin', sub: 'x', email: 'a@b.co', email_verified: true, exp: t + 600 });
  assert.equal((await post('/api/auth/apple', { identityToken: wrongAud, device: PHONE })).status, 401);

  // deleting the account revokes Apple's grant
  assert.equal((await call('/api/account', { method: 'DELETE', headers: { Authorization: `Bearer ${tG.access}` } })).status, 204);
  assert.ok(tokenCalls.some((c) => c.revoke === 'apple-rt'));
  globalThis.fetch = googleFetch;
});

test('old relay still answers', async () => {
  const { call } = await setup();
  const r = await call('/api/sync/AAAAAAAAAAAAAAAAAAAAAA');
  assert.equal(r.status, 503, 'no SYNC binding in this test env → sync_unavailable');
});

test('widgets: GET / PUT merge across devices, limits, deleted with the account', async () => {
  const { call, post, signIn } = await setup();
  const tm = await (await post('/api/auth/exchange', { code: await signIn(), device: MAC })).json();
  const tp = await (await post('/api/auth/exchange', { code: await signIn(), device: PHONE })).json();
  const auth = (t) => ({ Authorization: `Bearer ${t.access}` });
  const putW = (t, body) => call('/api/widgets', { method: 'PUT', headers: auth(t), body: typeof body === 'string' ? body : JSON.stringify(body) });
  const item = (id, updated) => ({ id, kind: 'countdown', name: id, group: '', order: 0, updated, date: '2027-01-13' });

  assert.equal((await call('/api/widgets')).status, 401);
  assert.deepEqual(await (await call('/api/widgets', { headers: auth(tm) })).json(), { doc: { v: 1, groups: [], items: [], deleted: [] }, updated: 0 });

  const r1 = await putW(tm, { doc: { v: 1, items: [item('w_mac', 1), { ...item('w_here', 1), local: true }] } });
  assert.equal(r1.status, 200);
  assert.deepEqual((await r1.json()).doc.items.map((x) => x.id), ['w_mac']);
  const again = await putW(tm, { doc: { v: 1, items: [] } });
  assert.equal(again.status, 429);
  assert.ok(Number(again.headers.get('Retry-After')) >= 1);

  const r2 = await (await putW(tp, { doc: { v: 1, items: [item('w_phone', 1)], deleted: [{ id: 'w_mac', at: 2 }] } })).json();
  assert.deepEqual(r2.doc.items.map((x) => x.id), ['w_phone']);
  assert.ok(r2.updated > 0);
  assert.deepEqual(await (await call('/api/widgets', { headers: auth(tm) })).json(), r2);

  assert.equal((await putW(tp, '{')).status, 400);
  assert.equal((await putW(tp, { doc: [] })).status, 400);
  assert.equal((await putW(tp, 'x'.repeat(70 * 1024))).status, 413);
  assert.equal((await call('/api/widgets', { method: 'POST', headers: auth(tp) })).status, 405);

  assert.equal((await call('/api/account', { method: 'DELETE', headers: auth(tp) })).status, 204);
  const tn = await (await post('/api/auth/exchange', { code: await signIn(), device: MAC })).json();
  assert.deepEqual((await (await call('/api/widgets', { headers: auth(tn) })).json()).updated, 0, 'widgets gone with the account');
});
