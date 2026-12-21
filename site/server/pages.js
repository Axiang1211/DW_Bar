// Small zh-Hant pages the browser shows when sign-in can't send the user back to the app
// (bad or expired link, sign-in not set up yet). Colours: 夜紫琥珀 (night purple / amber).

const TEXT = {
  bad_ret: ['登入連結無效', '這個登入連結不是由 DW Bar 開啟的。請回到 DW Bar，重新按「登入」。'],
  bad_state: ['登入已逾時', '登入連結已過期或無效。請回到 DW Bar，重新按「登入」。'],
  not_configured: ['登入暫時無法使用', '帳號登入還沒開放，請稍後再試。DW Bar 的其他功能照常可以使用。'],
  failed: ['登入沒有完成', '請回到 DW Bar 再試一次。'],
  not_found: ['找不到頁面', '這個網址不存在。'],
};

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

export function authPage(kind, status = 400) {
  const [title, body] = TEXT[kind] ?? TEXT.failed;
  const html = `<!doctype html>
<html lang="zh-Hant"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>${esc(title)}｜DW Bar</title>
<style>
:root{color-scheme:dark}
body{margin:0;min-height:100vh;display:grid;place-items:center;background:#120D26;color:#f3f1ff;
font:16px/1.65 "Segoe UI","Microsoft JhengHei UI","PingFang TC","Noto Sans TC",system-ui,sans-serif}
main{max-width:420px;margin:24px;padding:28px 26px;border-radius:20px;background:#1c1538;border:1px solid rgba(248,166,40,.28);text-align:center}
.mark{width:44px;height:44px;margin:0 auto 12px;border-radius:50%;border:4px solid #F8A628;border-right-color:transparent}
h1{font-size:20px;margin:0 0 8px;color:#F8A628}
p{margin:0;color:rgba(243,241,255,.78)}
a{color:#ffc165}
</style></head>
<body><main><div class="mark" aria-hidden="true"></div><h1>${esc(title)}</h1><p>${esc(body)}</p>
<p style="margin-top:14px;font-size:13px"><a href="/">DW Bar 官網</a></p></main></body></html>`;
  return new Response(html, {
    status,
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
      'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
      'Referrer-Policy': 'no-referrer',
      'X-Robots-Tag': 'noindex',
    },
  });
}
