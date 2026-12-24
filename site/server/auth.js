// DW Bar 2.0.1 accounts — HTTP routes (contract: dw-bar-2.0.1-plan/api.md).
//
//   GET  /auth/google/start?ret&state     → Google        GET  /auth/google/callback
//   GET  /auth/apple/start?ret&state      → Apple         POST /auth/apple/callback (form_post)
//        both end with a redirect to ret?code=<one-time code>&state=<app state> (or ?error=…)
//   POST /api/auth/apple      native Sign in with Apple (iOS, audience app.dwbar.ios)
//   POST /api/auth/exchange   one-time code → tokens
//   POST /api/auth/refresh    refresh token → new tokens (rotation; reuse revokes the session, except a replay of the just-rotated token within 60 s, which is refused but kept)
//   POST /api/auth/companion  (Bearer, an iPhone's) { device } → tokens for the Apple Watch paired with it (2.0.9)
//   POST /api/auth/signout    (Bearer) → 204
//   GET  /api/auth/config     which sign-in methods are set up (extra, optional for clients)
//   GET / DELETE /api/account, DELETE / PUT /api/devices/<id>, GET /api/state   (Bearer)
//   GET / PUT /api/widgets    (Bearer) 小工具 document, merged on PUT (contract: docs/widgets-2.0.3.md)
//
// Secrets (Cloudflare dashboard): SESSION_SECRET, GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET,
// APPLE_SERVICES_ID, APPLE_TEAM_ID, APPLE_KEY_ID, APPLE_PRIVATE_KEY. Missing → 503 not_configured.

import {
  DEVICE_ID,
  MAX_JSON_BYTES,
  MAX_PUT_BYTES,
  accountIdFor,
  codeAccount,
  normalEmail,
  parseDevice,
  parsePut,
  parseRefresh,
  randomToken,
  sha256hex,
  signAccess,
  signState,
  validAppState,
  validRet,
  verifyAccess,
  verifyState,
  withParams,
} from './account-core.js';
import {
  IOS_BUNDLE_ID,
  appleAuthorizeUrl,
  appleConfig,
  appleKeys,
  appleRefreshToken,
  googleAuthorizeUrl,
  googleConfig,
  googleExchange,
  googleKeys,
  verifyAppleIdToken,
  verifyGoogleIdToken,
} from './oidc.js';
import { authPage } from './pages.js';
import { WIDGETS_MAX_BYTES, parseWidgetsPut } from './widgets-core.js';

const NO_STORE = { 'Cache-Control': 'no-store' };

export const json = (data, status = 200, headers = {}) =>
  new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json; charset=utf-8', ...NO_STORE, ...headers } });

const empty = () => new Response(null, { status: 204, headers: NO_STORE });

const box = (env, accountId) => env.ACCOUNTS.get(env.ACCOUNTS.idFromName(accountId));
const ready = (env) => Boolean(env.ACCOUNTS && String(env.SESSION_SECRET ?? '').length >= 16);

/** Read at most `max` bytes of the body; null when it is larger. */
export async function readLimited(request, max) {
  if (Number(request.headers.get('Content-Length') ?? 0) > max) return null;
  if (!request.body) return '';
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > max) {
      await reader.cancel().catch(() => {});
      return null;
    }
    chunks.push(value);
  }
  const all = new Uint8Array(size);
  let at = 0;
  for (const c of chunks) {
    all.set(c, at);
    at += c.byteLength;
  }
  return new TextDecoder().decode(all);
}

async function readJson(request, max = MAX_JSON_BYTES) {
  const text = await readLimited(request, max);
  if (text == null) return { error: json({ error: 'too_large' }, 413) };
  try {
    const body = JSON.parse(text);
    if (!body || typeof body !== 'object' || Array.isArray(body)) throw new Error();
    return { body };
  } catch {
    return { error: json({ error: 'bad_json' }, 400) };
  }
}

/** Token response shared by exchange, refresh and native Apple. */
async function tokens(env, r) {
  const { token, exp } = await signAccess(env.SESSION_SECRET, { a: r.account.id, s: r.session, d: r.device });
  return json({ access: token, access_expires: exp, refresh: r.refresh, account: r.account });
}

/** Bearer access token → { claims } or { error: Response }. */
async function bearer(request, env, opts) {
  const m = /^Bearer\s+(\S+)$/i.exec(request.headers.get('Authorization') ?? '');
  if (!m) return { error: json({ error: 'unauthorized' }, 401) };
  const v = await verifyAccess(env.SESSION_SECRET, m[1], Date.now(), opts);
  return v.ok ? { claims: v.claims } : { error: json({ error: v.error }, 401) };
}

const signedOut = () => json({ error: 'signed_out' }, 401);

/* ---------------- web flow ---------------- */

const callbackUrl = (env, origin, provider) =>
  String((provider === 'google' ? env.GOOGLE_REDIRECT_URI : env.APPLE_REDIRECT_URI) || `${origin}/auth/${provider}/callback`);

/** Send the browser back to the app. */
const back = (ret, params, status = 302) => new Response(null, { status, headers: { Location: withParams(ret, params), ...NO_STORE, 'Referrer-Policy': 'no-referrer' } });

async function start(request, env, provider) {
  const url = new URL(request.url);
  const ret = url.searchParams.get('ret') ?? '';
  const appState = url.searchParams.get('state') ?? '';
  if (!validRet(ret) || !validAppState(appState)) return authPage('bad_ret', 400);
  const cfg = provider === 'google' ? googleConfig(env) : appleConfig(env);
  if (!cfg || !ready(env)) return back(ret, { error: 'not_configured', state: appState });
  const nonce = randomToken(16);
  const state = await signState(env.SESSION_SECRET, { p: provider, r: ret, s: appState, n: nonce });
  const redirect = callbackUrl(env, url.origin, provider);
  const target = provider === 'google' ? googleAuthorizeUrl(cfg, { redirect, state, nonce }) : appleAuthorizeUrl(cfg, { redirect, state, nonce });
  return new Response(null, { status: 302, headers: { Location: target, ...NO_STORE, 'Referrer-Policy': 'no-referrer' } });
}

/** Account found / created → one-time code → back to the app. */
async function finish(env, st, { email, provider, appleToken }, status) {
  const id = await accountIdFor(email);
  const code = await box(env, id).signIn({ id, email, provider, appleToken });
  if (!code) return back(st.r, { error: 'server', state: st.s }, status);
  return back(st.r, { code, state: st.s }, status);
}

async function googleCallback(request, env) {
  const url = new URL(request.url);
  const cfg = googleConfig(env);
  if (!cfg || !ready(env)) return authPage('not_configured', 503);
  const v = await verifyState(env.SESSION_SECRET, url.searchParams.get('state') ?? '', 'google');
  if (!v.ok) return v.state ? back(v.state.r, { error: 'expired', state: v.state.s }) : authPage('bad_state', 400);
  const st = v.state;
  if (url.searchParams.get('error')) return back(st.r, { error: 'cancelled', state: st.s });
  const code = url.searchParams.get('code') ?? '';
  if (!code || code.length > 2048) return back(st.r, { error: 'bad_token', state: st.s });
  let who;
  try {
    const redirect = callbackUrl(env, url.origin, 'google');
    const idToken = await googleExchange(cfg, { code, redirect });
    if (!idToken) return back(st.r, { error: 'bad_token', state: st.s });
    who = await verifyGoogleIdToken(idToken, { audience: cfg.clientId, keys: await googleKeys(), nonce: st.n });
  } catch {
    return back(st.r, { error: 'upstream', state: st.s });
  }
  if (!who) return back(st.r, { error: 'bad_token', state: st.s });
  const email = normalEmail(who.email);
  if (!email || !who.emailVerified) return back(st.r, { error: 'email_unverified', state: st.s });
  return finish(env, st, { email, provider: 'google' });
}

async function appleCallback(request, env) {
  const cfg = appleConfig(env);
  if (!cfg || !ready(env)) return authPage('not_configured', 503);
  const text = await readLimited(request, MAX_JSON_BYTES);
  if (text == null) return authPage('failed', 413);
  const form = new URLSearchParams(text);
  const v = await verifyState(env.SESSION_SECRET, form.get('state') ?? '', 'apple');
  // 303: the browser follows a POST's redirect with a GET
  if (!v.ok) return v.state ? back(v.state.r, { error: 'expired', state: v.state.s }, 303) : authPage('bad_state', 400);
  const st = v.state;
  if (form.get('error')) return back(st.r, { error: 'cancelled', state: st.s }, 303);
  let who;
  try {
    who = await verifyAppleIdToken(form.get('id_token') ?? '', { audience: cfg.servicesId, keys: await appleKeys(), nonce: st.n });
  } catch {
    return back(st.r, { error: 'upstream', state: st.s }, 303);
  }
  if (!who) return back(st.r, { error: 'bad_token', state: st.s }, 303);
  const email = normalEmail(who.email);
  if (!email || !who.emailVerified) return back(st.r, { error: 'email_unverified', state: st.s }, 303);
  // Kept only to revoke Apple's grant when the account is deleted.
  const refresh = await appleRefreshToken(cfg, cfg.servicesId, form.get('code') ?? '', callbackUrl(env, new URL(request.url).origin, 'apple'));
  return finish(env, st, { email, provider: 'apple', appleToken: refresh ? `${cfg.servicesId} ${refresh}` : '' }, 303);
}

export async function authWeb(request, env, path) {
  if (path === '/auth/google/start' && request.method === 'GET') return start(request, env, 'google');
  if (path === '/auth/apple/start' && request.method === 'GET') return start(request, env, 'apple');
  if (path === '/auth/google/callback' && request.method === 'GET') return googleCallback(request, env);
  if (path === '/auth/apple/callback' && request.method === 'POST') return appleCallback(request, env);
  return authPage('not_found', 404);
}

/* ---------------- token API ---------------- */

async function nativeApple(request, env) {
  const { body, error } = await readJson(request);
  if (error) return error;
  const dev = parseDevice(body.device);
  if (!dev.ok) return json({ error: dev.error }, 400);
  const bundleId = String(env.APPLE_BUNDLE_ID || IOS_BUNDLE_ID);
  // Optional raw nonce: when the app sent SHA-256(nonce) to Apple, check it.
  const nonce = typeof body.nonce === 'string' && body.nonce ? [await sha256hex(body.nonce), body.nonce] : undefined;
  let who;
  try {
    who = await verifyAppleIdToken(body.identityToken, { audience: bundleId, keys: await appleKeys(), nonce });
  } catch {
    return json({ error: 'upstream' }, 502);
  }
  if (!who) return json({ error: 'bad_token' }, 401);
  const email = normalEmail(who.email);
  if (!email || !who.emailVerified) return json({ error: 'email_unverified' }, 401);
  const cfg = appleConfig(env);
  const refresh = cfg ? await appleRefreshToken(cfg, bundleId, body.authorizationCode, '') : '';
  const id = await accountIdFor(email);
  const r = await box(env, id).signInDirect({ id, email, provider: 'apple', appleToken: refresh ? `${bundleId} ${refresh}` : '' }, dev.device);
  if (!r.ok) return json({ error: r.error }, 409);
  return tokens(env, r);
}

async function authApi(request, env, action) {
  if (action === 'config' && request.method === 'GET') {
    return json({ google: Boolean(googleConfig(env)) && ready(env), apple: Boolean(appleConfig(env)) && ready(env), apple_native: ready(env) });
  }
  if (request.method !== 'POST') return json({ error: 'method' }, 405);
  if (!ready(env)) return json({ error: 'not_configured' }, 503);

  if (action === 'apple') return nativeApple(request, env);

  if (action === 'signout') {
    // An expired (but genuine) access token may still sign out its own session.
    const { claims, error } = await bearer(request, env, { allowExpired: true });
    if (error) return error;
    await box(env, claims.a).signOut(claims);
    return empty();
  }

  if (action === 'companion') {
    const { claims, error } = await bearer(request, env);
    if (error) return error;
    const { body, error: bad } = await readJson(request);
    if (bad) return bad;
    const dev = parseDevice(body.device);
    if (!dev.ok) return json({ error: dev.error }, 400);
    const r = await box(env, claims.a).companion(claims, dev.device);
    if (r.ok) return tokens(env, r);
    if (r.error === 'signed_out' || r.error === 'no_account') return signedOut();
    return json({ error: r.error }, r.error === 'forbidden' ? 403 : 409);
  }

  const { body, error } = await readJson(request);
  if (error) return error;

  if (action === 'exchange') {
    const accountId = codeAccount(body.code);
    if (!accountId) return json({ error: 'bad_code' }, 401);
    const dev = parseDevice(body.device);
    if (!dev.ok) return json({ error: dev.error }, 400);
    const r = await box(env, accountId).exchange(body.code, dev.device);
    if (!r.ok) return json({ error: r.error }, r.error === 'bad_code' || r.error === 'no_account' ? 401 : 409);
    return tokens(env, r);
  }

  if (action === 'refresh') {
    const parts = parseRefresh(body.refresh);
    if (!parts) return signedOut();
    const r = await box(env, parts.account).refresh(body.refresh);
    if (!r.ok) return signedOut();
    return tokens(env, r);
  }
  return json({ error: 'not_found' }, 404);
}

/* ---------------- signed-in API ---------------- */

async function signedInApi(request, env, path) {
  if (!ready(env)) return json({ error: 'not_configured' }, 503);
  const { claims, error } = await bearer(request, env);
  if (error) return error;
  const db = box(env, claims.a);

  if (path === '/api/account') {
    if (request.method === 'GET') {
      const view = await db.account(claims);
      return view ? json(view) : signedOut();
    }
    if (request.method === 'DELETE') return (await db.deleteAccount(claims)) ? empty() : signedOut();
    return json({ error: 'method' }, 405);
  }

  if (path === '/api/state') {
    if (request.method !== 'GET') return json({ error: 'method' }, 405);
    const state = await db.state(claims);
    return state ? json(state) : signedOut();
  }

  if (path === '/api/widgets') {
    if (request.method === 'GET') {
      const w = await db.widgets(claims);
      return w ? json(w) : signedOut();
    }
    if (request.method !== 'PUT') return json({ error: 'method' }, 405);
    const text = await readLimited(request, WIDGETS_MAX_BYTES);
    const parsed = text == null ? { ok: false, error: 'too_large' } : parseWidgetsPut(text);
    if (!parsed.ok) return json({ error: parsed.error }, parsed.error === 'too_large' ? 413 : 400);
    const r = await db.putWidgets(claims, parsed.doc);
    if (r.ok) return json({ doc: r.doc, updated: r.updated });
    if (r.error === 'rate') return json({ error: 'rate', retry_after: r.retryAfter }, 429, { 'Retry-After': String(r.retryAfter) });
    if (r.error === 'too_large') return json({ error: 'too_large' }, 413);
    return signedOut();
  }

  const m = /^\/api\/devices\/([^/]+)$/.exec(path);
  if (!m) return json({ error: 'not_found' }, 404);
  const id = m[1]; // device ids never need percent-decoding (DEVICE_ID)
  if (!DEVICE_ID.test(id)) return json({ error: 'not_found' }, 404);

  if (request.method === 'DELETE') {
    const r = await db.removeDevice(claims, id);
    return r === 'ok' ? empty() : r === 'not_found' ? json({ error: 'not_found' }, 404) : signedOut();
  }
  if (request.method === 'PUT') {
    if (id !== claims.d) return json({ error: 'forbidden' }, 403);
    const { body, error: bad } = await readJson(request, MAX_PUT_BYTES);
    if (bad) return bad;
    const parsed = parsePut(body);
    if (!parsed.ok) return json({ error: parsed.error }, 400);
    const r = await db.put(claims, parsed.put);
    if (r.ok) return empty();
    if (r.error === 'rate') return json({ error: 'rate', retry_after: r.retryAfter }, 429, { 'Retry-After': String(r.retryAfter) });
    return signedOut();
  }
  return json({ error: 'method' }, 405);
}

/** /api/auth/*, /api/account, /api/devices/*, /api/state, /api/widgets — or null when the path is not ours. */
export function accountApi(request, env, path) {
  if (path.startsWith('/api/auth/')) return authApi(request, env, path.slice('/api/auth/'.length));
  if (path === '/api/account' || path === '/api/state' || path === '/api/widgets' || path.startsWith('/api/devices/')) return signedInApi(request, env, path);
  return null;
}

