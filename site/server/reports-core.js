// DW Bar error reports — pure logic (no Cloudflare runtime imports; site/test/reports.test.js):
// checks a report from the app, decides which issue it belongs to, the issue title, the mail.
// Ported from CopyC-dev worker/reports-core.js (same owner), adapted to DW Bar.

export const PLATFORMS = ['windows', 'macos', 'ios'];
/** crash · usage (reading an AI's usage) · sync (account sign-in / upload / other devices) · ble (Bluetooth batteries) · widget · update · other · manual */
export const KINDS = ['crash', 'usage', 'sync', 'ble', 'widget', 'update', 'other', 'manual'];
/** hidden = not looked at yet (not public); seen = known, being worked on (public ✗); fixed (public ✓) */
export const STATUSES = ['hidden', 'seen', 'fixed'];

export const LIMITS = {
  body: 256 * 1024, // whole report (JSON)
  log: 64 * 1024,
  message: 500,
  description: 1000,
  os: 80,
  version: 24,
};

const CODE = /^[a-z0-9][a-z0-9_.-]{0,63}$/;
const DEVICE = /^[A-Za-z0-9_-]{8,64}$/;
const EMAIL = /^[^\s@<>()",;:]{1,64}@[^\s@<>()",;:]{1,189}\.[A-Za-z]{2,24}$/;

const clip = (v, n) => (typeof v === 'string' ? v.replace(/\u0000/g, '').slice(0, n) : '');

/** Check and tidy a report. Returns { ok: true, report } or { ok: false, error }. */
export function parseReport(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'bad_json' };
  if (body.v !== 1) return { ok: false, error: 'bad_version' };
  const platform = String(body.platform ?? '');
  if (!PLATFORMS.includes(platform)) return { ok: false, error: 'bad_platform' };
  let kind = String(body.kind ?? '');
  if (!/^[a-z]{1,16}$/.test(kind)) return { ok: false, error: 'bad_kind' };
  // A kind this server doesn't know yet (newer app) is filed under "other" instead of being lost.
  if (!KINDS.includes(kind)) kind = 'other';
  const code = String(body.code ?? '');
  if (!CODE.test(code)) return { ok: false, error: 'bad_code' };
  const device = String(body.device ?? '');
  if (!DEVICE.test(device)) return { ok: false, error: 'bad_device' };
  let version = clip(body.version, LIMITS.version);
  if (!/^\d+\.\d+\.\d+/.test(version)) return { ok: false, error: 'bad_app_version' };
  let email = '';
  if (body.email != null && body.email !== '') {
    email = String(body.email).trim();
    if (email.length > 254 || !EMAIL.test(email)) return { ok: false, error: 'bad_email' };
  }
  const message = clip(body.message, LIMITS.message);
  const log = clip(body.log, LIMITS.log);
  let finalCode = code;
  if (kind === 'crash') {
    // A crash is reported on the next launch; if the app was updated in between, the log line
    // "[app] DW Bar 2.0.1 on …" from the launch that crashed has the right version.
    version = crashVersion(log) ?? version;
    if (platform === 'windows' && isSessionEnd(message)) finalCode = SESSION_END_CODE;
  }
  return {
    ok: true,
    report: {
      platform,
      kind,
      code: finalCode,
      device,
      version,
      os: clip(body.os, LIMITS.os),
      message,
      log,
      description: clip(body.description, LIMITS.description).trim(),
      email,
      lang: clip(body.lang, 16),
    },
  };
}

/**
 * Windows closing the app for an update, shutdown or sign-out can make tao panic with
 * "either event handler is re-entrant". The app was ending anyway — not a crash: one issue, no mail.
 */
export const SESSION_END_CODE = 'win.session-end';
export const QUIET_CODES = new Set([SESSION_END_CODE]);

export function isSessionEnd(message) {
  return /event handler is re-entrant/.test(message) && /tao-[0-9.]+[\\/]src[\\/]platform_impl[\\/]windows/.test(message);
}

/** The version logged at the last launch ("[app] DW Bar 2.0.1 on windows …"), or null. */
export function crashVersion(log) {
  const all = [...String(log).matchAll(/\[app\] DW ?Bar (\d+\.\d+\.\d+[0-9A-Za-z.+-]*) on /g)];
  const v = all.length ? all[all.length - 1][1] : null;
  return v && v.length <= LIMITS.version ? v : null;
}

/** One issue per platform + kind + code, across versions. */
export const signature = (r) => `${r.platform}|${r.kind}|${r.code}`;

/* ---------------- titles ---------------- */

export const LANGS = ['zh-Hant', 'zh-Hans', 'en'];

const PLATFORM_NAME = {
  'zh-Hant': { windows: 'Windows', macos: 'Mac', ios: 'iPhone／iPad' },
  'zh-Hans': { windows: 'Windows', macos: 'Mac', ios: 'iPhone／iPad' },
  en: { windows: 'Windows', macos: 'Mac', ios: 'iPhone/iPad' },
};

const KIND_TITLE = {
  'zh-Hant': {
    crash: '程式意外關閉',
    usage: '讀取 AI 用量失敗',
    sync: '帳號同步失敗',
    ble: '讀取藍牙裝置電量失敗',
    widget: '小工具顯示失敗',
    update: '檢查或安裝更新失敗',
    other: '其他錯誤',
    manual: '使用者回報的問題',
  },
  'zh-Hans': {
    crash: '程序意外关闭',
    usage: '读取 AI 用量失败',
    sync: '账号同步失败',
    ble: '读取蓝牙设备电量失败',
    widget: '小组件显示失败',
    update: '检查或安装更新失败',
    other: '其他错误',
    manual: '用户反馈的问题',
  },
  en: {
    crash: 'App closed unexpectedly',
    usage: 'Reading AI usage failed',
    sync: 'Account sync failed',
    ble: 'Reading Bluetooth battery failed',
    widget: 'Widget failed to show',
    update: 'Update check or install failed',
    other: 'Other error',
    manual: 'Reported by a user',
  },
};

const CODE_TITLE = {
  'zh-Hant': {
    'sync.signin': '帳號：登入失敗',
    'sync.refresh': '帳號：登入已失效',
    'sync.upload': '帳號：上傳這台裝置的資料失敗',
    'sync.state': '帳號：讀取其他裝置的資料失敗',
    'ble.adapter': '藍牙：找不到藍牙裝置',
    'ble.permission': '藍牙：沒有藍牙權限',
    'ble.read': '藍牙：讀不到裝置電量',
    'update.check': '更新：檢查新版本失敗',
    'update.install': '更新：安裝新版本失敗',
    'win.session-end': '更新或關機時被 Windows 關閉（不是當機）',
  },
  'zh-Hans': {
    'sync.signin': '账号：登录失败',
    'sync.refresh': '账号：登录已失效',
    'sync.upload': '账号：上传这台设备的数据失败',
    'sync.state': '账号：读取其他设备的数据失败',
    'ble.adapter': '蓝牙：找不到蓝牙适配器',
    'ble.permission': '蓝牙：没有蓝牙权限',
    'ble.read': '蓝牙：读不到设备电量',
    'update.check': '更新：检查新版本失败',
    'update.install': '更新：安装新版本失败',
    'win.session-end': '更新或关机时被 Windows 关闭（不是崩溃）',
  },
  en: {
    'sync.signin': 'Account: sign-in failed',
    'sync.refresh': 'Account: sign-in expired',
    'sync.upload': 'Account: uploading this device’s data failed',
    'sync.state': 'Account: reading other devices failed',
    'ble.adapter': 'Bluetooth: no Bluetooth adapter',
    'ble.permission': 'Bluetooth: no Bluetooth permission',
    'ble.read': 'Bluetooth: can’t read device battery',
    'update.check': 'Update: checking for a new version failed',
    'update.install': 'Update: installing the new version failed',
    'win.session-end': 'Closed by Windows for an update or shutdown (not a crash)',
  },
};

/** AI names for usage.<agent>.… codes. */
const AGENTS = {
  claude: 'Claude',
  chatgpt: 'ChatGPT',
  codex: 'Codex',
  gemini: 'Gemini',
  antigravity: 'Antigravity',
  cursor: 'Cursor',
  windsurf: 'Windsurf',
  deepseek: 'DeepSeek',
  copilot: 'GitHub Copilot',
  kiro: 'Kiro',
};
const USAGE_TITLE = { 'zh-Hant': '讀取用量失敗', 'zh-Hans': '读取用量失败', en: 'reading usage failed' };

/** Issue title, e.g. "Windows・Claude：讀取用量失敗". */
export function title(platform, kind, code, lang = 'zh-Hant') {
  const L = KIND_TITLE[lang] ? lang : 'zh-Hant';
  const seg = code.split('.');
  const prefix = seg.slice(0, 2).join('.');
  let what = CODE_TITLE[L][code] ?? CODE_TITLE[L][prefix];
  if (!what && kind === 'usage' && AGENTS[seg[1]]) what = `${AGENTS[seg[1]]}${L === 'en' ? ': ' : '：'}${USAGE_TITLE[L]}`;
  what ??= KIND_TITLE[L][kind] ?? code;
  return `${PLATFORM_NAME[L][platform] ?? platform}・${what}`;
}

/* ---------------- mail ---------------- */

const enc = new TextEncoder();

function base64(bytes) {
  let bin = '';
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(bin);
}

/** Non-ASCII header text (RFC 2047). */
function word(s) {
  // eslint-disable-next-line no-control-regex
  return /^[\x20-\x7e]*$/.test(s) ? s : `=?UTF-8?B?${base64(enc.encode(s))}?=`;
}

const headerSafe = (s) => String(s).replace(/[\r\n]+/g, ' ').trim();

/** Plain-text mail as raw MIME (Cloudflare send_email). */
export function mime({ from, fromName = 'DW Bar', to, replyTo, subject, text, id, date = new Date() }) {
  const body = base64(enc.encode(text)).replace(/.{76}(?=.)/g, '$&\r\n');
  const domain = from.split('@')[1] ?? 'localhost';
  const lines = [
    `From: ${word(headerSafe(fromName))} <${headerSafe(from)}>`,
    `To: <${headerSafe(to)}>`,
    ...(replyTo ? [`Reply-To: <${headerSafe(replyTo)}>`] : []),
    `Subject: ${word(headerSafe(subject))}`,
    `Date: ${date.toUTCString()}`,
    `Message-ID: <${headerSafe(id)}@${domain}>`,
    'MIME-Version: 1.0',
    'Content-Type: text/plain; charset=UTF-8',
    'Content-Transfer-Encoding: base64',
    '',
    body,
    '',
  ];
  return lines.join('\r\n');
}

export function reportMail(r, { id, adminUrl, isNew }) {
  const t = title(r.platform, r.kind, r.code);
  const subject = `[DW Bar ${isNew ? '新問題' : '回報'}] ${t}（${r.version}）`;
  const logTail = r.log.split('\n').slice(-40).join('\n');
  const text = [
    t,
    '',
    `平台：${r.platform}　版本：${r.version}　系統：${r.os || '—'}`,
    `代碼：${r.kind} / ${r.code}`,
    `裝置：${r.device}`,
    `使用者 email：${r.email || '（匿名）'}`,
    '',
    '問題簡述：',
    r.description || '（沒有填）',
    '',
    '錯誤訊息：',
    r.message || '—',
    '',
    '日誌最後 40 行（完整內容在後台）：',
    logTail || '—',
    '',
    `後台：${adminUrl}#report-${id}`,
  ].join('\n');
  return { subject, text };
}

export function digestMail(items, { adminUrl }) {
  const subject = `[DW Bar 回報摘要] 另外 ${items.length} 則報告`;
  const text = [
    `這一小時的報告超過寄信上限，以下 ${items.length} 則沒有個別寄出，完整內容都在後台：`,
    '',
    ...items.map((i) => `・${title(i.platform, i.kind, i.code)}（${i.version}）${i.email ? `　${i.email}` : ''}`),
    '',
    `後台：${adminUrl}`,
  ].join('\n');
  return { subject, text };
}

/* ---------------- rate limits ---------------- */

export const RATE = {
  perDevice: 20, // per device per hour
  perIp: 60, // per IP (hashed) per hour
  mailPerHour: 30, // single mails per hour; the rest go into a digest
};

/** Hourly window: counts within the same hour, resets on the next. */
export function bump(prev, now, limit) {
  const hour = Math.floor(now / 3_600_000) * 3_600_000;
  const n = prev && prev.start === hour ? prev.n + 1 : 1;
  return { next: { start: hour, n }, over: n > limit };
}
