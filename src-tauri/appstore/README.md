# Mac App Store 版

和官網的 DMG 同一套程式，差別在建置選項 `--no-default-features --features appstore`：

| | 官網版 DMG | Mac App Store 版 |
| --- | --- | --- |
| 沙盒 | 無（Developer ID 簽章＋公證） | App Sandbox（`DWBar.entitlements`） |
| 套件 ID | `app.dwbar.desktop` | `app.dwbar.ios`（和 iPhone 版是 App Store Connect 上同一個 App） |
| 設定和登入 | `~/Library/Application Support/DWBar` | 自己的沙盒資料夾，第一次要重新登入 |
| 在 DW Bar 裡連結的 AI 帳號 | 可以 | 可以 |
| 只用命令列工具（Claude Code、Codex）登入的用量 | 可以 | 讀不到，要在 DW Bar 裡連結帳號 |
| Antigravity | 自動 | 在「設定 → AI 帳號」按一次「允許讀取」（`src/sandbox.rs`） |
| 藍牙裝置電量 | 可以 | 耳機讀不到（沙盒裡 `system_profiler` 查不到藍牙） |
| 更新 | 內建更新器（GitHub Release） | App Store；更新器不編進去 |
| 開機啟動 | LaunchAgent | 系統「登入項目」（SMAppService） |
| 最低系統 | macOS 11 | macOS 13 |

建置、簽章、打包：`src-tauri/appstore/build.sh`（在 Mac mini 上，Xcode 已登入開發者帳號）。上傳不在這支腳本裡。
