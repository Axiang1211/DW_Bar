// /api/sync/<id> — relay between DW Bar on a computer and the DW Bar iPhone widget.
//
// The computer encrypts its usage snapshot (AES-256-GCM) with a key that exists only on the
// computer and the paired phone (it travels in the pairing QR code, never to this server).
// The server stores the ciphertext and nothing else: it cannot read the usage.
//
//   PUT    /api/sync/<id>   Authorization: Bearer <write secret>   body: base64 ciphertext
//   GET    /api/sync/<id>   → base64 ciphertext (404 when nothing was uploaded)
//   DELETE /api/sync/<id>   Authorization: Bearer <write secret>
//
// The first PUT remembers a hash of the write secret; only the same computer can replace or
// delete the box afterwards. A box nobody writes to for 30 days deletes itself.

const ID = /^[A-Za-z0-9_-]{22}$/;
const SECRET = /^[A-Za-z0-9_-]{22,64}$/;
const MAX_BODY = 64 * 1024;
const TTL_MS = 30 * 24 * 3600 * 1000;
const CORS = { "Access-Control-Allow-Origin": "*", "Cache-Control": "no-store" };

const json = (status, body) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

export async function sync(request, env, id) {
  if (!ID.test(id)) return json(404, { error: "not_found" });
  if (!env.SYNC) return json(503, { error: "sync_unavailable" });
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: { ...CORS, "Access-Control-Allow-Methods": "GET, PUT, DELETE", "Access-Control-Allow-Headers": "Authorization, Content-Type" } });
  }
  if (!["GET", "PUT", "DELETE"].includes(request.method)) return json(405, { error: "method" });
  const stub = env.SYNC.get(env.SYNC.idFromName(id));
  return stub.fetch(request);
}

async function sha256(text) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function bearer(request) {
  const m = (request.headers.get("Authorization") || "").match(/^Bearer\s+(\S+)$/i);
  return m && SECRET.test(m[1]) ? m[1] : null;
}

/** One box per pairing (Durable Object, SQLite storage). */
export class SyncBox {
  constructor(ctx) {
    this.ctx = ctx;
  }

  async fetch(request) {
    const store = this.ctx.storage;
    if (request.method === "GET") {
      const blob = await store.get("blob");
      if (!blob) return json(404, { error: "empty" });
      const at = (await store.get("at")) || 0;
      return new Response(blob, {
        headers: { ...CORS, "Content-Type": "text/plain", "X-DWBar-Updated": String(Math.floor(at / 1000)) },
      });
    }
    const secret = bearer(request);
    if (!secret) return json(401, { error: "unauthorized" });
    const hash = await sha256(secret);
    const owner = await store.get("owner");
    if (owner && owner !== hash) return json(403, { error: "forbidden" });
    if (request.method === "DELETE") {
      await store.deleteAlarm();
      await store.deleteAll();
      return new Response(null, { status: 204, headers: CORS });
    }
    // PUT
    const len = Number(request.headers.get("Content-Length") || 0);
    if (len > MAX_BODY) return json(413, { error: "too_large" });
    const body = (await request.text()).trim();
    if (!body || body.length > MAX_BODY || !/^[A-Za-z0-9+/=_-]+$/.test(body)) return json(400, { error: "bad_body" });
    const now = Date.now();
    await store.put({ owner: hash, blob: body, at: now });
    await store.setAlarm(now + TTL_MS);
    return new Response(null, { status: 204, headers: CORS });
  }

  async alarm() {
    await this.ctx.storage.deleteAll();
  }
}
