// DW Bar error reports — HTTP routes (ported from CopyC-dev worker/index.js):
//   POST /api/report      the app uploads a report (format: site/README.md, "錯誤回報")
//   GET  /api/issues      public list (title, platform, version, count, status only)
//   /admin/…              back office behind Cloudflare Access (ACCESS_TEAM / ACCESS_AUD);
//                         the Worker verifies the Access JWT itself as well.

import { LIMITS, parseReport } from './reports-core.js';
import { accessConfig, accessKeys, verifyAccess } from './access.js';
import { ADMIN_CSS, ADMIN_HTML, ADMIN_JS } from './admin-page.js';
import { json, readLimited } from './auth.js';

const reportsDb = (env) => env.REPORTS.get(env.REPORTS.idFromName('global'));

/** Only a hash of the source IP is kept (rate limit), never the IP itself. */
async function hashIp(ip) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`dwbar-ip-1:${ip}`));
  return [...new Uint8Array(digest).slice(0, 12)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** /api/report and /api/issues, or null when the path is not ours. */
export async function reportApi(request, env, path) {
  if (path !== '/api/report' && path !== '/api/issues') return null;
  if (!env.REPORTS) return json({ error: 'not_configured' }, 503);
  if (path === '/api/report') {
    if (request.method !== 'POST') return json({ error: 'method' }, 405);
    const text = await readLimited(request, LIMITS.body);
    if (text == null) return json({ error: 'too_large' }, 413);
    let body;
    try {
      body = JSON.parse(text);
    } catch {
      return json({ error: 'bad_json' }, 400);
    }
    const parsed = parseReport(body);
    if (!parsed.ok) return json({ error: parsed.error }, 400);
    const ip = request.headers.get('CF-Connecting-IP');
    const result = await reportsDb(env).addReport(parsed.report, ip ? await hashIp(ip) : '');
    return json(result, result.ok ? 200 : 429);
  }
  if (request.method !== 'GET') return json({ error: 'method' }, 405);
  return json(await reportsDb(env).publicIssues(), 200, { 'Cache-Control': 'public, max-age=60' });
}

const ADMIN_CSP =
  "default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'";

function adminAsset(body, type) {
  return new Response(body, {
    headers: {
      'Content-Type': `${type}; charset=utf-8`,
      'Cache-Control': 'no-store',
      'Content-Security-Policy': ADMIN_CSP,
      'X-Frame-Options': 'DENY',
      'X-Content-Type-Options': 'nosniff',
      'Referrer-Policy': 'no-referrer',
      'X-Robots-Tag': 'noindex',
    },
  });
}

const text = (body, status) => new Response(body, { status, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' } });

export async function admin(request, env) {
  const url = new URL(request.url);
  const cfg = accessConfig(env);
  if (!cfg || !env.REPORTS) return text('後台尚未設定：請依 site/README.md 的「錯誤回報」一節設定 Cloudflare Access。', 503);
  let who = null;
  try {
    who = await verifyAccess(request.headers.get('Cf-Access-Jwt-Assertion') ?? '', { ...cfg, keys: await accessKeys(cfg.certs) });
  } catch {
    return text('Upstream error', 502);
  }
  if (!who) return text('Forbidden', 403);

  const path = url.pathname;
  if (path === '/admin') return Response.redirect(`${url.origin}/admin/`, 302);
  if (path === '/admin/') return adminAsset(ADMIN_HTML, 'text/html');
  if (path === '/admin/app.js') return adminAsset(ADMIN_JS, 'text/javascript');
  if (path === '/admin/app.css') return adminAsset(ADMIN_CSS, 'text/css');
  if (!path.startsWith('/admin/api/')) return text('Not found', 404);

  const db = reportsDb(env);
  const action = path.slice('/admin/api/'.length);
  if (request.method === 'GET') {
    if (action === 'overview') return json({ ...(await db.adminOverview()), who });
    if (action === 'reports') return json(await db.adminReports(url.searchParams.get('sig') ?? ''));
    if (action === 'report') return json(await db.adminReport(url.searchParams.get('id') ?? ''));
    return json({ error: 'not_found' }, 404);
  }
  if (request.method !== 'POST') return json({ error: 'method' }, 405);
  // Changes only from the back-office page itself.
  if (request.headers.get('Origin') !== url.origin) return json({ error: 'origin' }, 403);
  let body;
  try {
    body = JSON.parse((await readLimited(request, 4096)) ?? '');
  } catch {
    return json({ error: 'bad_json' }, 400);
  }
  const sig = String(body?.sig ?? '');
  if (action === 'status') return json({ ok: await db.setStatus(sig, String(body?.status ?? '')) });
  if (action === 'read') return json({ ok: await db.markRead(sig) });
  if (action === 'delete') return json({ ok: await db.deleteIssue(sig) });
  return json({ error: 'not_found' }, 404);
}
