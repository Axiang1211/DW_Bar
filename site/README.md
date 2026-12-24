# dwbar.app.dreamsworld.top

DW Bar 的官方網站（靜態頁面 + Cloudflare Pages Functions）。

- `index.html` 介紹、使用方式、安裝須知、常見問題、下載（Windows 只提供 [Microsoft Store](https://apps.microsoft.com/detail/9PK1N7M4P647) 版本，Mac 提供 `.dmg`，iPhone／iPad 在 `index.html` 的 `IOS_URL` 填上 App Store 或公開 TestFlight 連結後才會出現下載連結）
- `privacy.html`、`terms.html` 隱私權政策、服務條款
- `worker.js` + `wrangler.jsonc`：Cloudflare Worker。`/download` 與 `/download/store` 導向 Microsoft Store，`/download/mac` 直接串流最新版 DMG（網址不離開本站），舊的 `/download/win-x64`、`win-arm64`、`win-msi` 連結改導向 Microsoft Store，`/api/latest` 提供版本與檔案大小；其他路徑是靜態檔
- `functions/`：實際的下載與版本程式（Worker 引用；若改用 Pages 專案也能直接當 Pages Functions）
- `_redirects`：備援，萬一程式沒在跑，直接導向 Store 或安裝檔本身
- `.assetsignore`：不對外公開的檔案（程式碼、設定）

## 部署（Cloudflare Workers，連接 Git）

Cloudflare 後台 → Workers 和 Pages → `dw-bar` → 設定 → 建置：

- Git 存放庫 `Axiang1211/DW_Bar`，生產分支 `main`
- 組建命令 `npm run build`、部署命令 `npx wrangler deploy`、**根目錄 `site`**
- 自訂網域 `dwbar.app.dreamsworld.top`（安裝步驟用 `site/package-lock.json`，請一起提交）

之後每次推送到 `main`，Cloudflare 會自動重新部署網站；下載按鈕和版本號跟著 GitHub 最新的 Release 走（新版本由 Mac mini 上的「Local build」發布，推送不會自動發布）。

注意：提交訊息或 PR 標題含有 `[skip ci]` 時，Cloudflare 也會跳過部署。改了 `site/` 的 PR，標題不要加 `[skip ci]`；Windows／Mac 建置都是手動啟動，推送本來就不會觸發雲端建置。

## 帳號同步（2.0.1）與錯誤回報

程式在 `server/`（不會被當成靜態檔公開，見 `.assetsignore`），測試在 `test/`：在存放庫根目錄執行 `node --test site/test`（只用 Node 內建模組，不用安裝套件）。

| 網址 | 用途 |
| --- | --- |
| `/auth/google/*`、`/auth/apple/*` | 網頁登入（電腦版：Google、Apple；iPhone：Google），完成後帶一次性代碼回到 App |
| `/api/auth/*`、`/api/account`、`/api/devices/<id>`、`/api/state` | 帳號、權杖、各裝置資料（格式見 `dw-bar-2.0.1-plan/api.md`） |
| `POST /api/auth/companion` | iPhone 替配對的 Apple Watch 登入（2.0.9）：帶 iPhone 的權杖和手錶的 `device`，回傳手錶自己的權杖 |
| `GET`／`PUT /api/widgets` | 小工具清單（每個帳號一份，PUT 時合併；格式見 `docs/widgets-2.0.3.md`） |
| `/api/sync/<id>` | 舊的 2.0.0 加密轉送，保留給還沒更新的 App |
| `POST /api/report`、`GET /api/issues`、`/issues/`、`/en/issues/`、`/zh-cn/issues/` | 錯誤回報與公開的問題列表 |
| `/admin/` | 錯誤回報後台（Cloudflare Access） |

資料都在 Durable Objects（SQLite）：`AccountBox` 每個帳號一個、`Reports` 全站一個（migration `v2`）。
**下面的設定還沒做完之前**：登入相關的 API 回 `503 {"error":"not_configured"}`（App 顯示「登入暫時無法使用」），錯誤回報照常收但不寄信，`/admin/` 顯示「後台尚未設定」。

### 1. 祕密（Cloudflare → Workers 和 Pages → dw-bar → 設定 → 變數和祕密，類型都選「祕密」）

`wrangler.jsonc` 有 `"keep_vars": true`，部署不會清掉這些值。

- `SESSION_SECRET`：隨機長字串（例如 `openssl rand -base64 48`）。換掉它只會讓 1 小時的存取權杖失效，App 會自動用長效權杖換新的，不會被登出。
- `GOOGLE_CLIENT_ID`、`GOOGLE_CLIENT_SECRET`：Google Cloud Console → API 和服務 → 憑證 → 建立 OAuth 用戶端 ID，類型「網頁應用程式」，**已授權的重新導向 URI** 填 `https://dwbar.app.dreamsworld.top/auth/google/callback`；OAuth 同意畫面的範圍只要 `openid`、`email`。
- `APPLE_SERVICES_ID`（`app.dwbar.signin`）、`APPLE_TEAM_ID`、`APPLE_KEY_ID`、`APPLE_PRIVATE_KEY`：Apple Developer → Identifiers 建立 Services ID `app.dwbar.signin`，勾選 Sign in with Apple → Configure：Primary App ID 選 `app.dwbar.ios`，Domains 填 `dwbar.app.dreamsworld.top`，Return URLs 填 `https://dwbar.app.dreamsworld.top/auth/apple/callback`。Keys 建立一把勾選 Sign in with Apple 的金鑰，Key ID 填 `APPLE_KEY_ID`，下載的 `.p8` 整個內容填 `APPLE_PRIVATE_KEY`。App ID `app.dwbar.ios` 也要開啟 Sign in with Apple（iPhone 原生登入用）。
- `REPORT_TO`、`ACCESS_TEAM`、`ACCESS_AUD`：見下面 2、3。

### 2. 錯誤回報的通知信（Email Routing）

1. Cloudflare → 網域 **dreamsworld.top** → Email → Email Routing（CopyC 已經開過就不用再開）。
2. Destination addresses → 加入要收報告的信箱並點驗證信。
3. 新增祕密 `REPORT_TO` = 那個信箱。寄件地址預設 `dwbar-reports@dreamsworld.top`（不用另外建立；要改就加純文字變數 `MAIL_FROM`）。

### 3. 後台（Cloudflare Access）

1. Zero Trust → Access → Applications → Add → Self-hosted：Public hostname 填 `dwbar.app.dreamsworld.top`、Path `admin`，再加一組 Path `admin/*`；Policy 只允許你的 email。
2. 複製應用程式的 **Application Audience (AUD) Tag**。
3. 新增 `ACCESS_TEAM`（Zero Trust 團隊名稱，例如 `dreamsworld`）與 `ACCESS_AUD`（上一步的 AUD Tag）。Worker 自己也會驗證 Access 的簽章，沒通過一律 403。

### App 上傳錯誤回報的格式（`POST /api/report`，JSON，整份 256 KB 內）

| 欄位 | 說明 |
| --- | --- |
| `v` | 固定 `1` |
| `platform` | `windows`／`macos`／`ios` |
| `kind` | `crash`／`usage`（讀取 AI 用量）／`sync`（帳號登入、上傳、讀取其他裝置）／`ble`（藍牙電量）／`widget`／`update`／`other`／`manual`（使用者按「回報問題」）；不認得的歸到 `other` |
| `code` | 錯誤代碼，小寫英數與 `._-`，例如 `usage.claude.http`、`sync.refresh`；同平台＋類型＋代碼合併成一個問題 |
| `device` | 裝置編號（8–64 個英數、`_`、`-`） |
| `version` | App 版本，例如 `2.0.1`（當機時以日誌裡 `[app] DW Bar 2.0.1 on …` 那行為準） |
| `os` | 系統版本（80 字內） |
| `message` | 錯誤訊息（500 字內） |
| `log` | 日誌（64 KB 內，不含密碼、權杖、Cookie、對話） |
| `description` | 使用者填的簡述（1,000 字內，選填） |
| `email` | 選填，使用者要我們回覆時才填 |
| `lang` | App 語言 |

回應：`200 {"ok":true,"id":123}`；格式錯誤 `400 {"error":"..."}`；太頻繁 `429 {"ok":false,"error":"rate"}`（同一台裝置每小時 20 則、同一個 IP 每小時 60 則）。報告保留 90 天。
