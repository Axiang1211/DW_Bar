// Cloudflare Worker entry (the dw-bar project is a Worker with static assets).
// /download[/<os>], /api/latest and /api/sync/<id> run here; every other path is a static file.
import { serve } from "./functions/download.js";
import { onRequestGet as latest } from "./functions/api/latest.js";
import { sync, SyncBox } from "./functions/api/sync.js";

export { SyncBox };

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";
    if (path === "/download") return serve(url.searchParams.get("os"), request);
    const m = path.match(/^\/download\/([\w-]+)$/);
    if (m) return serve(m[1], request);
    if (path === "/api/latest") return latest();
    const s = path.match(/^\/api\/sync\/([^/]+)$/);
    if (s) return sync(request, env, s[1]);
    return env.ASSETS.fetch(request);
  },
};
