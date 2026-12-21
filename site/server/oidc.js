// Sign-in providers (pure, unit-tested): verify Google and Apple id_tokens (RS256 against the
// provider's JWKS), build the authorize URLs, exchange codes, and the Apple client secret
// (ES256 JWT signed with the "Sign in with Apple" key). fetch is injectable for tests.
// Adapted from CopyC-dev worker/google-jwt.js and worker/apple.js (same owner).

import { b64url, fromB64url } from './account-core.js';

const enc = new TextEncoder();
const dec = new TextDecoder();
const SKEW_S = 60;

export const GOOGLE_AUTHORIZE = 'https://accounts.google.com/o/oauth2/v2/auth';
export const GOOGLE_TOKEN = 'https://oauth2.googleapis.com/token';
const GOOGLE_CERTS = 'https://www.googleapis.com/oauth2/v3/certs';
const GOOGLE_ISSUERS = ['accounts.google.com', 'https://accounts.google.com'];

export const APPLE_ISSUER = 'https://appleid.apple.com';
export const APPLE_AUTHORIZE = 'https://appleid.apple.com/auth/authorize';
const APPLE_KEYS = 'https://appleid.apple.com/auth/keys';
const APPLE_TOKEN = 'https://appleid.apple.com/auth/token';
const APPLE_REVOKE = 'https://appleid.apple.com/auth/revoke';
/** Native Sign in with Apple on iPhone / iPad: the id_token audience is the bundle id. */
export const IOS_BUNDLE_ID = 'app.dwbar.ios';

/* ---------------- key sets ---------------- */

const caches = new Map();

async function keySet(url, fetchImpl, now) {
  const c = caches.get(url);
  if (c && now < c.until) return c.keys;
  const res = await fetchImpl(url);
  if (!res.ok) throw new Error(`keys ${res.status}`);
  const { keys } = await res.json();
  if (!Array.isArray(keys)) throw new Error('keys');
  const maxAge = Number(/max-age=(\d+)/.exec(res.headers?.get?.('Cache-Control') ?? '')?.[1] ?? 3600);
  caches.set(url, { keys, until: now + Math.min(Math.max(maxAge, 300), 86400) * 1000 });
  return keys;
}

export const googleKeys = (fetchImpl = fetch, now = Date.now()) => keySet(GOOGLE_CERTS, fetchImpl, now);
export const appleKeys = (fetchImpl = fetch, now = Date.now()) => keySet(APPLE_KEYS, fetchImpl, now);
export const resetKeyCaches = () => caches.clear();

/* ---------------- JWT ---------------- */

const part = (s) => JSON.parse(dec.decode(fromB64url(s)));

/** RS256 signature check → claims, or null. */
export async function verifyRs256(token, keys) {
  const p = typeof token === 'string' && token.length < 8192 ? token.split('.') : [];
  if (p.length !== 3) return null;
  let header;
  let claims;
  try {
    header = part(p[0]);
    claims = part(p[1]);
  } catch {
    return null;
  }
  if (header?.alg !== 'RS256' || !claims || typeof claims !== 'object') return null;
  const jwk = (keys ?? []).find((k) => k.kid === header.kid && k.kty === 'RSA');
  if (!jwk) return null;
  try {
    const key = await crypto.subtle.importKey(
      'jwk',
      { kty: 'RSA', n: jwk.n, e: jwk.e, alg: 'RS256', ext: true },
      { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
      false,
      ['verify'],
    );
    const ok = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, fromB64url(p[2]), enc.encode(`${p[0]}.${p[1]}`));
    return ok ? claims : null;
  } catch {
    return null;
  }
}

/** Common claim checks: issuer, audience, exp/iat, nonce (when given), verified email. */
function checkClaims(claims, { issuers, audience, nonce, now }) {
  if (!claims) return null;
  const t = now / 1000;
  const aud = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
  const want = (Array.isArray(audience) ? audience : [audience]).filter(Boolean);
  if (!issuers.includes(claims.iss) || !want.length || !aud.some((a) => want.includes(a))) return null;
  if (typeof claims.exp !== 'number' || claims.exp + SKEW_S < t) return null;
  if (typeof claims.iat === 'number' && claims.iat - SKEW_S > t) return null;
  if (nonce !== undefined && !(Array.isArray(nonce) ? nonce : [nonce]).includes(claims.nonce)) return null;
  if (typeof claims.sub !== 'string' || !claims.sub) return null;
  const verified = claims.email_verified === true || claims.email_verified === 'true';
  const email = typeof claims.email === 'string' ? claims.email : '';
  return { sub: claims.sub, email, emailVerified: verified };
}

/** Google id_token → { sub, email, emailVerified } or null. */
export async function verifyGoogleIdToken(token, { audience, keys, nonce, now = Date.now() }) {
  return checkClaims(await verifyRs256(token, keys), { issuers: GOOGLE_ISSUERS, audience, nonce, now });
}

/** Apple identity token → { sub, email, emailVerified } or null. */
export async function verifyAppleIdToken(token, { audience, keys, nonce, now = Date.now() }) {
  return checkClaims(await verifyRs256(token, keys), { issuers: [APPLE_ISSUER], audience, nonce, now });
}

/* ---------------- configuration ---------------- */

const str = (v) => String(v ?? '').trim();

/** Google web client (GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET), or null when not set. */
export function googleConfig(env) {
  const clientId = str(env.GOOGLE_CLIENT_ID);
  const clientSecret = str(env.GOOGLE_CLIENT_SECRET);
  return clientId && clientSecret ? { clientId, clientSecret } : null;
}

/**
 * Apple web sign-in (APPLE_SERVICES_ID, APPLE_TEAM_ID, APPLE_KEY_ID, APPLE_PRIVATE_KEY), or null.
 * All four are needed: the key signs the client secret used to revoke Apple's grant when the
 * account is deleted (App Store guideline 5.1.1(v)).
 */
export function appleConfig(env) {
  const cfg = {
    servicesId: str(env.APPLE_SERVICES_ID),
    teamId: str(env.APPLE_TEAM_ID),
    keyId: str(env.APPLE_KEY_ID),
    privateKey: str(env.APPLE_PRIVATE_KEY),
    bundleId: str(env.APPLE_BUNDLE_ID) || IOS_BUNDLE_ID,
  };
  return cfg.servicesId && cfg.teamId && cfg.keyId && cfg.privateKey ? cfg : null;
}

/* ---------------- authorize URLs ---------------- */

export function googleAuthorizeUrl(cfg, { redirect, state, nonce }) {
  const u = new URL(GOOGLE_AUTHORIZE);
  u.search = new URLSearchParams({
    client_id: cfg.clientId,
    redirect_uri: redirect,
    response_type: 'code',
    scope: 'openid email',
    state,
    nonce,
    prompt: 'select_account',
    access_type: 'online',
  }).toString();
  return u.toString();
}

export function appleAuthorizeUrl(cfg, { redirect, state, nonce }) {
  const u = new URL(APPLE_AUTHORIZE);
  u.search = new URLSearchParams({
    client_id: cfg.servicesId,
    redirect_uri: redirect,
    response_type: 'code id_token',
    response_mode: 'form_post',
    scope: 'email',
    state,
    nonce,
  }).toString();
  return u.toString();
}

/* ---------------- code exchange ---------------- */

/** Google: authorization code → id_token (string) or throws. */
export async function googleExchange(cfg, { code, redirect }, fetchImpl = fetch) {
  const body = new URLSearchParams({
    code,
    client_id: cfg.clientId,
    client_secret: cfg.clientSecret,
    redirect_uri: redirect,
    grant_type: 'authorization_code',
  });
  const res = await fetchImpl(GOOGLE_TOKEN, { method: 'POST', body });
  if (res.status >= 500) throw new Error(`google token ${res.status}`);
  if (!res.ok) return null;
  const data = await res.json();
  return typeof data.id_token === 'string' ? data.id_token : null;
}

function pemBody(pem) {
  return fromB64url(
    String(pem)
      .replace(/\\n/g, '\n')
      .replace(/-----[^-]+-----/g, '')
      .replace(/\s+/g, '')
      .replace(/\+/g, '-')
      .replace(/\//g, '_')
      .replace(/=+$/, ''),
  );
}

/** Apple client secret: ES256 JWT (iss = Team ID, sub = client id), valid 10 minutes. */
export async function appleClientSecret(cfg, clientId, now = Date.now()) {
  const header = b64url(enc.encode(JSON.stringify({ alg: 'ES256', kid: cfg.keyId })));
  const iat = Math.floor(now / 1000);
  const claims = b64url(enc.encode(JSON.stringify({ iss: cfg.teamId, iat, exp: iat + 600, aud: APPLE_ISSUER, sub: clientId })));
  const key = await crypto.subtle.importKey('pkcs8', pemBody(cfg.privateKey), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, enc.encode(`${header}.${claims}`));
  return `${header}.${claims}.${b64url(new Uint8Array(sig))}`;
}

/** Apple: authorization code → refresh token (kept only to revoke on deletion); '' on failure. */
export async function appleRefreshToken(cfg, clientId, code, redirect, fetchImpl = fetch) {
  if (!code || typeof code !== 'string' || code.length > 1024) return '';
  try {
    const body = new URLSearchParams({ client_id: clientId, client_secret: await appleClientSecret(cfg, clientId), code, grant_type: 'authorization_code' });
    if (redirect) body.set('redirect_uri', redirect);
    const res = await fetchImpl(APPLE_TOKEN, { method: 'POST', body });
    if (!res.ok) return '';
    const data = await res.json();
    return typeof data.refresh_token === 'string' ? data.refresh_token : '';
  } catch {
    return '';
  }
}

/** Revoke Apple's grant (account deletion). */
export async function appleRevoke(cfg, clientId, refreshToken, fetchImpl = fetch) {
  if (!cfg || !refreshToken) return false;
  try {
    const body = new URLSearchParams({
      client_id: clientId,
      client_secret: await appleClientSecret(cfg, clientId),
      token: refreshToken,
      token_type_hint: 'refresh_token',
    });
    return (await fetchImpl(APPLE_REVOKE, { method: 'POST', body })).ok;
  } catch {
    return false;
  }
}
