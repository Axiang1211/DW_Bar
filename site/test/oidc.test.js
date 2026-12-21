import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  appleAuthorizeUrl,
  appleClientSecret,
  appleConfig,
  googleAuthorizeUrl,
  googleConfig,
  googleExchange,
  verifyAppleIdToken,
  verifyGoogleIdToken,
} from '../server/oidc.js';

async function signer() {
  const { publicKey, privateKey } = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  );
  const jwk = { ...(await crypto.subtle.exportKey('jwk', publicKey)), kid: 'k1' };
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const sign = async (claims, kid = 'k1', alg = 'RS256') => {
    const data = `${b64({ alg, kid })}.${b64(claims)}`;
    const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', privateKey, new TextEncoder().encode(data));
    return `${data}.${Buffer.from(sig).toString('base64url')}`;
  };
  return { keys: [jwk], sign };
}

const NOW = 1_766_300_000_000;
const t = Math.floor(NOW / 1000);

test('Google id_token: signature, issuer, audience, expiry, nonce, verified email', async () => {
  const { keys, sign } = await signer();
  const claims = { iss: 'https://accounts.google.com', aud: 'web-client', sub: '123', email: 'Me@Gmail.com', email_verified: true, exp: t + 600, iat: t, nonce: 'n1' };
  const opts = { audience: 'web-client', keys, nonce: 'n1', now: NOW };
  assert.deepEqual(await verifyGoogleIdToken(await sign(claims), opts), { sub: '123', email: 'Me@Gmail.com', emailVerified: true });
  assert.equal((await verifyGoogleIdToken(await sign({ ...claims, email_verified: false }), opts)).emailVerified, false);
  assert.equal(await verifyGoogleIdToken(await sign({ ...claims, aud: 'other' }), opts), null);
  assert.equal(await verifyGoogleIdToken(await sign({ ...claims, iss: 'https://evil.example' }), opts), null);
  assert.equal(await verifyGoogleIdToken(await sign({ ...claims, exp: t - 3600 }), opts), null);
  assert.equal(await verifyGoogleIdToken(await sign({ ...claims, nonce: 'other' }), opts), null);
  assert.equal(await verifyGoogleIdToken(await sign(claims, 'unknown'), opts), null);
  assert.equal(await verifyGoogleIdToken(await sign(claims, 'k1', 'HS256'), opts), null);
  const token = await sign(claims);
  const forged = token.replace(/\.[^.]+\./, `.${Buffer.from(JSON.stringify({ ...claims, email: 'x@y.z' })).toString('base64url')}.`);
  assert.equal(await verifyGoogleIdToken(forged, opts), null);
  assert.equal(await verifyGoogleIdToken('garbage', opts), null);
});

test('Apple identity token: string email_verified and bundle-id audience', async () => {
  const { keys, sign } = await signer();
  const claims = { iss: 'https://appleid.apple.com', aud: 'app.dwbar.ios', sub: 'a.b.c', email: 'x@privaterelay.appleid.com', email_verified: 'true', exp: t + 600, iat: t };
  const who = await verifyAppleIdToken(await sign(claims), { audience: 'app.dwbar.ios', keys, now: NOW });
  assert.deepEqual(who, { sub: 'a.b.c', email: 'x@privaterelay.appleid.com', emailVerified: true });
  assert.equal(await verifyAppleIdToken(await sign(claims), { audience: 'app.dwbar.signin', keys, now: NOW }), null);
  assert.equal(await verifyAppleIdToken(await sign({ ...claims, iss: 'https://accounts.google.com' }), { audience: 'app.dwbar.ios', keys, now: NOW }), null);
});

test('config needs every secret', () => {
  assert.equal(googleConfig({ GOOGLE_CLIENT_ID: 'x' }), null);
  assert.deepEqual(googleConfig({ GOOGLE_CLIENT_ID: 'x', GOOGLE_CLIENT_SECRET: 'y' }), { clientId: 'x', clientSecret: 'y' });
  assert.equal(appleConfig({ APPLE_SERVICES_ID: 'app.dwbar.signin' }), null);
  assert.equal(appleConfig({ APPLE_SERVICES_ID: 's', APPLE_TEAM_ID: 't', APPLE_KEY_ID: 'k', APPLE_PRIVATE_KEY: 'p' }).bundleId, 'app.dwbar.ios');
});

test('authorize URLs', () => {
  const g = new URL(googleAuthorizeUrl({ clientId: 'cid' }, { redirect: 'https://x/auth/google/callback', state: 'st', nonce: 'n' }));
  assert.equal(g.origin, 'https://accounts.google.com');
  assert.equal(g.searchParams.get('scope'), 'openid email');
  assert.equal(g.searchParams.get('response_type'), 'code');
  assert.equal(g.searchParams.get('state'), 'st');
  assert.equal(g.searchParams.get('nonce'), 'n');
  const a = new URL(appleAuthorizeUrl({ servicesId: 'app.dwbar.signin' }, { redirect: 'https://x/auth/apple/callback', state: 'st', nonce: 'n' }));
  assert.equal(a.origin, 'https://appleid.apple.com');
  assert.equal(a.searchParams.get('response_mode'), 'form_post');
  assert.equal(a.searchParams.get('response_type'), 'code id_token');
  assert.equal(a.searchParams.get('client_id'), 'app.dwbar.signin');
});

test('Google code exchange posts the right form', async () => {
  let seen;
  const fake = async (url, init) => {
    seen = { url, body: Object.fromEntries(init.body) };
    return new Response(JSON.stringify({ id_token: 'tok' }), { status: 200 });
  };
  assert.equal(await googleExchange({ clientId: 'c', clientSecret: 's' }, { code: 'abc', redirect: 'https://x/cb' }, fake), 'tok');
  assert.equal(seen.url, 'https://oauth2.googleapis.com/token');
  assert.deepEqual(seen.body, { code: 'abc', client_id: 'c', client_secret: 's', redirect_uri: 'https://x/cb', grant_type: 'authorization_code' });
  assert.equal(await googleExchange({ clientId: 'c', clientSecret: 's' }, { code: 'abc', redirect: 'r' }, async () => new Response('{}', { status: 400 })), null);
  await assert.rejects(googleExchange({ clientId: 'c', clientSecret: 's' }, { code: 'abc', redirect: 'r' }, async () => new Response('', { status: 503 })));
});

test('Apple client secret is an ES256 JWT that verifies with the key', async () => {
  const { publicKey, privateKey } = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
  const pkcs8 = Buffer.from(await crypto.subtle.exportKey('pkcs8', privateKey)).toString('base64');
  const pem = `-----BEGIN PRIVATE KEY-----\n${pkcs8.match(/.{1,64}/g).join('\n')}\n-----END PRIVATE KEY-----`;
  const cfg = { teamId: 'TEAM123456', keyId: 'KEY1234567', privateKey: pem };
  const jwt = await appleClientSecret(cfg, 'app.dwbar.signin', NOW);
  const [h, c, s] = jwt.split('.');
  assert.deepEqual(JSON.parse(Buffer.from(h, 'base64url')), { alg: 'ES256', kid: 'KEY1234567' });
  const claims = JSON.parse(Buffer.from(c, 'base64url'));
  assert.deepEqual(claims, { iss: 'TEAM123456', iat: t, exp: t + 600, aud: 'https://appleid.apple.com', sub: 'app.dwbar.signin' });
  const ok = await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, publicKey, Buffer.from(s, 'base64url'), new TextEncoder().encode(`${h}.${c}`));
  assert.equal(ok, true);
  // a key pasted with literal \n (single-line secret) works too
  assert.ok(await appleClientSecret({ ...cfg, privateKey: pem.replace(/\n/g, '\\n') }, 'x', NOW));
});
