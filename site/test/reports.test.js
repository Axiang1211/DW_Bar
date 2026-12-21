import assert from 'node:assert/strict';
import { test } from 'node:test';
import { LANGS, QUIET_CODES, bump, crashVersion, digestMail, mime, parseReport, reportMail, signature, title } from '../server/reports-core.js';
import { accessConfig, verifyAccess } from '../server/access.js';

const good = {
  v: 1,
  platform: 'windows',
  kind: 'usage',
  code: 'usage.claude.http',
  device: 'device-0001',
  version: '2.0.1',
  os: 'Windows 11 24H2',
  message: 'HTTP 403',
  log: 'line 1\nline 2',
  description: '  Claude 一直顯示錯誤  ',
  email: '',
  lang: 'zh-Hant',
};

test('a valid report is accepted and trimmed', () => {
  const r = parseReport(good);
  assert.equal(r.ok, true);
  assert.equal(r.report.description, 'Claude 一直顯示錯誤');
  assert.equal(signature(r.report), 'windows|usage|usage.claude.http');
});

test('bad fields are rejected; unknown kinds go to other', () => {
  assert.equal(parseReport(null).ok, false);
  assert.equal(parseReport({ ...good, v: 2 }).error, 'bad_version');
  assert.equal(parseReport({ ...good, platform: 'android' }).error, 'bad_platform');
  assert.equal(parseReport({ ...good, kind: 'Bad Kind' }).error, 'bad_kind');
  assert.equal(parseReport({ ...good, kind: 'future' }).report.kind, 'other');
  assert.equal(parseReport({ ...good, code: 'Has Spaces' }).error, 'bad_code');
  assert.equal(parseReport({ ...good, device: 'x' }).error, 'bad_device');
  assert.equal(parseReport({ ...good, device: '0123456789abcdef' }).ok, true);
  assert.equal(parseReport({ ...good, version: 'abc' }).error, 'bad_app_version');
  assert.equal(parseReport({ ...good, email: 'not an email' }).error, 'bad_email');
  assert.equal(parseReport({ ...good, email: 'a@b.co' }).report.email, 'a@b.co');
  for (const p of ['windows', 'macos', 'ios']) assert.equal(parseReport({ ...good, platform: p }).ok, true);
});

test('long fields are clipped', () => {
  const r = parseReport({ ...good, log: 'x'.repeat(200_000), description: 'y'.repeat(5000), message: 'z'.repeat(5000) });
  assert.equal(r.report.log.length, 64 * 1024);
  assert.equal(r.report.description.length, 1000);
  assert.equal(r.report.message.length, 500);
});

test('titles in three languages', () => {
  assert.equal(title('windows', 'usage', 'usage.claude.http'), 'Windows・Claude：讀取用量失敗');
  assert.equal(title('macos', 'usage', 'usage.unknownai.x'), 'Mac・讀取 AI 用量失敗');
  assert.equal(title('ios', 'sync', 'sync.refresh.401', 'en'), 'iPhone/iPad・Account: sign-in expired');
  assert.equal(title('ios', 'widget', 'widget.timeline', 'zh-Hans'), 'iPhone／iPad・小组件显示失败');
  assert.equal(title('windows', 'usage', 'usage.antigravity.local', 'en'), 'Windows・Antigravity: reading usage failed');
  assert.deepEqual(LANGS, ['zh-Hant', 'zh-Hans', 'en']);
});

test('crash: version from the log, Windows session end is not a crash', () => {
  const crash = {
    ...good,
    kind: 'crash',
    code: 'panic.1',
    version: '2.0.2',
    message: 'either event handler is re-entrant (C:\\x\\tao-0.34.5\\src\\platform_impl\\windows\\event_loop\\runner.rs:246)',
    log: '[app] DW Bar 2.0.1 on windows 10.0.26100\n[crash] boom',
  };
  const r = parseReport(crash).report;
  assert.equal(r.version, '2.0.1');
  assert.equal(r.code, 'win.session-end');
  assert.ok(QUIET_CODES.has(r.code));
  assert.equal(crashVersion('nothing'), null);
  assert.equal(parseReport({ ...crash, message: 'index out of bounds' }).report.code, 'panic.1');
});

test('hourly window counts and resets', () => {
  const t = Date.UTC(2026, 11, 1, 10, 5);
  let state = null;
  for (let i = 1; i <= 3; i++) {
    const r = bump(state, t, 2);
    state = r.next;
    assert.equal(r.over, i > 2);
  }
  assert.equal(bump(state, t + 3_600_000, 2).next.n, 1);
});

test('mail is valid MIME, no header injection', () => {
  const r = parseReport({ ...good, email: 'user@example.com' }).report;
  const m = reportMail(r, { id: 7, adminUrl: 'https://dwbar.app.dreamsworld.top/admin/', isNew: true });
  assert.match(m.subject, /^\[DW Bar 新問題\]/);
  assert.match(m.text, /#report-7/);
  const raw = mime({ from: 'dwbar-reports@dreamsworld.top', fromName: 'DW Bar 錯誤回報', to: 'me@example.com', replyTo: r.email, subject: m.subject, text: m.text, id: 'abc' });
  assert.match(raw, /^From: =\?UTF-8\?B\?[^\r\n]+\?= <dwbar-reports@dreamsworld\.top>\r\n/);
  assert.match(raw, /\r\nReply-To: <user@example\.com>\r\n/);
  const body = raw.split('\r\n\r\n')[1].replace(/\r\n/g, '');
  assert.equal(new TextDecoder().decode(Uint8Array.from(atob(body), (c) => c.charCodeAt(0))), m.text);
  assert.doesNotMatch(mime({ from: 'a@b.c', to: 'x@y.z\r\nBcc: evil@z.z', subject: 's', text: 't', id: '1' }), /\r\nBcc:/);
  assert.match(digestMail([{ platform: 'macos', kind: 'sync', code: 'sync.upload', version: '2.0.1', email: '' }], { adminUrl: 'u' }).text, /Mac・帳號：上傳/);
});

test('admin: Access config and JWT verification', async () => {
  assert.equal(accessConfig({}), null);
  assert.equal(accessConfig({ ACCESS_TEAM: 'bad team', ACCESS_AUD: 'x' }), null);
  assert.equal(accessConfig({ ACCESS_TEAM: 'dreams', ACCESS_AUD: 'aud1' }).issuer, 'https://dreams.cloudflareaccess.com');
  const { publicKey, privateKey } = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  );
  const keys = [{ ...(await crypto.subtle.exportKey('jwk', publicKey)), kid: 'k1' }];
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const sign = async (claims) => {
    const data = `${b64({ alg: 'RS256', kid: 'k1' })}.${b64(claims)}`;
    return `${data}.${Buffer.from(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', privateKey, new TextEncoder().encode(data))).toString('base64url')}`;
  };
  const issuer = 'https://dreams.cloudflareaccess.com';
  const now = Date.now();
  const claims = { iss: issuer, aud: ['aud1'], exp: Math.floor(now / 1000) + 600, email: 'admin@example.com' };
  const opts = { issuer, aud: 'aud1', keys, now };
  assert.equal(await verifyAccess(await sign(claims), opts), 'admin@example.com');
  assert.equal(await verifyAccess(await sign({ ...claims, aud: ['other'] }), opts), null);
  assert.equal(await verifyAccess(await sign({ ...claims, exp: Math.floor(now / 1000) - 600 }), opts), null);
  assert.equal(await verifyAccess('', opts), null);
});
