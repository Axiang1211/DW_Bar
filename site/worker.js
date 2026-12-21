// Cloudflare Worker entry (the dw-bar project is a Worker with static assets).
// These paths run here (see run_worker_first in wrangler.jsonc); every other path is a static file:
//   /download[/<os>], /api/latest            downloads and version
//   /api/sync/<id>                           old 2.0.0 relay (SyncBox), kept for 2.0.0 clients
//   /auth/*, /api/auth/*, /api/account,
//   /api/devices/*, /api/state,
//   /api/widgets                             2.0.1 accounts + 2.0.3 小工具 (server/auth.js, AccountBox)
//   /api/report, /api/issues, /admin/*       error reports (server/reports-http.js, Reports)
import { serve } from "./functions/download.js";
import { onRequestGet as latest } from "./functions/api/latest.js";
import { sync, SyncBox } from "./functions/api/sync.js";
import { accountApi, authWeb, json } from "./server/auth.js";
import { admin, reportApi } from "./server/reports-http.js";

export { SyncBox };
export { AccountBox } from "./server/account-box.js";
export { Reports } from "./server/reports.js";

async function route(request, env, url) {
  const raw = url.pathname;
  if (raw === "/admin" || raw.startsWith("/admin/")) return admin(request, env);
  const path = raw.replace(/\/+$/, "") || "/";
  if (path === "/download") return serve(url.searchParams.get("os"), request);
  const m = path.match(/^\/download\/([\w-]+)$/);
  if (m) return serve(m[1], request);
  if (path.startsWith("/auth/")) return authWeb(request, env, path);
  if (path === "/api/latest") return latest();
  const s = path.match(/^\/api\/sync\/([^/]+)$/);
  if (s) return sync(request, env, s[1]);
  if (path.startsWith("/api/")) {
    const res = (await accountApi(request, env, path)) ?? (await reportApi(request, env, path));
    return res ?? json({ error: "not_found" }, 404);
  }
  return env.ASSETS.fetch(request);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    try {
      return await route(request, env, url);
    } catch (e) {
      console.error("worker", url.pathname, e?.stack || e);
      return json({ error: "server" }, 500);
    }
  },
};
