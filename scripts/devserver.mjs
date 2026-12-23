// Preview only: the real worker with in-memory storage on localhost, one test account.
import { readFileSync, writeFileSync } from 'node:fs';
const src = readFileSync('site/test/worker.test.js', 'utf8');
const head = src.slice(0, src.indexOf("\ntest('full account flow'")).replace("import { test } from 'node:test';", '');
writeFileSync('site/test/_dev.mjs', head + `
import http from 'node:http';
import { writeFileSync } from 'node:fs';
const { call, post, signIn } = await setup();
const mac = await (await post('/api/auth/exchange', { code: await signIn(), device: MAC })).json();
const phone = await (await post('/api/auth/exchange', { code: await signIn(), device: { ...PHONE, name: 'Test iPhone' } })).json();
writeFileSync('/tmp/phone.json', JSON.stringify(phone));
const t = Math.floor(Date.now() / 1000);
const w = (period, used, h) => ({ period, label: period, group: null, used, resets_at: t + h * 3600 });
const put = (id, tok, body) => call('/api/devices/' + id, { method: 'PUT', headers: { Authorization: 'Bearer ' + tok }, body: JSON.stringify(body) });
await put(MAC.id, mac.access, { name: 'Test Mac', os: 'macos', kind: 'computer', app_version: '2.0.8', snapshot: { v: 2, at: t, battery: { percent: 33, charging: false },
  agents: [{ agent: 'claude', name: 'Claude', ok: true, plan: 'Pro', updated: t, windows: [w('five_hour', 28, 2), w('week', 40, 80)] }, { agent: 'codex', name: 'Codex', ok: true, updated: t, windows: [w('week', 85, 30)] }],
  bluetooth: [{ id: 'bt:test01', name: 'Test Mouse', kind: 'mouse', percent: 77, charging: false }] } });
http.createServer(async (q, r) => {
  const chunks = []; for await (const c of q) chunks.push(c);
  const body = Buffer.concat(chunks);
  const res = await call(q.url, { method: q.method, headers: q.headers.authorization ? { Authorization: q.headers.authorization, 'Content-Type': 'application/json' } : {}, body: ['GET', 'HEAD'].includes(q.method) ? undefined : body });
  let who = '-'; try { who = JSON.parse(Buffer.from(q.headers.authorization.split('.')[1], 'base64url')).d; } catch {}
  console.log(q.method, q.url, res.status, who, q.method === 'PUT' ? body.toString().slice(0, 160) : '');
  r.writeHead(res.status, Object.fromEntries(res.headers)); r.end(Buffer.from(await res.arrayBuffer()));
}).listen(8799, '127.0.0.1', () => console.log('ready'));
`);
await import(process.cwd() + '/site/test/_dev.mjs');
