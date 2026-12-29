//! Google Antigravity: read the quota the Antigravity app shows in its Model Quota
//! panel, from the app's own local language server (only while the app is open).
//!
//! Antigravity 2.34+ (the "hub"): the server announces itself in
//! `~/.gemini/antigravity/daemon/hub_<port>.json` (`pid`, `httpPort`, `httpsPort`,
//! `csrfToken`) for local clients, and no longer puts the token on its command line.
//! DW Bar reads that file and asks `RetrieveUserQuotaSummary` / `GetUserStatus` over
//! plain HTTP on 127.0.0.1. Works on Windows and macOS.
//!
//! Older builds: the token is on the command line, so a short PowerShell script
//! (hidden window) finds the process, its token and listening ports (Windows only).
//! Approach documented by CodexBar (MIT); this is an independent implementation.
use super::{Period, Reading, Window};
use serde_json::Value;

pub(crate) const NAME: &str = "Antigravity";

/// Finds Antigravity language servers and queries them. Prints one JSON line:
/// `{"found":bool,"summary":<json|null>,"status":<json|null>,"error":string|null}`.
#[cfg_attr(not(windows), allow(dead_code))]
const PROBE: &str = r#"
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
# Chinese / Japanese Windows default to a legacy code page; DW Bar reads UTF-8.
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$out = @{ found = $false; summary = $null; status = $null; error = $null; candidates = @(); tried = 0 }
try {
  $all = @(Get-CimInstance Win32_Process)
  # Anything that looks like Antigravity, for the diagnostics log (names only, never command lines).
  $out.candidates = @($all | Where-Object { ($_.Name + ' ' + $_.ExecutablePath) -match 'antigravity|language_server|agy' } |
    Select-Object -First 12 | ForEach-Object {
      $flags = if ($_.Name -match 'language_server') { (@([regex]::Matches([string]$_.CommandLine, '(?<=\s)--?[A-Za-z][\w-]*') | ForEach-Object { $_.Value } | Select-Object -Unique) -join ' ') } else { '' }
      @{ name = $_.Name; token = [bool]($_.CommandLine -match 'csrf[_-]token'); flags = $flags } })
  # Antigravity's language server: carries a CSRF token and an Antigravity path / data dir.
  $procs = @($all | Where-Object {
    ($_.CommandLine -match 'csrf[_-]token') -and (($_.CommandLine + ' ' + $_.ExecutablePath) -match 'antigravity')
  })
  if ($procs.Count -eq 0) { $out.error = 'not_running'; $out | ConvertTo-Json -Compress -Depth 30; exit }
  $out.found = $true
  Add-Type -TypeDefinition @"
using System.Net; using System.Security.Cryptography.X509Certificates;
public class DwBarTrust : ICertificatePolicy { public bool CheckValidationResult(ServicePoint s, X509Certificate c, WebRequest r, int p) { return true; } }
"@
  [System.Net.ServicePointManager]::CertificatePolicy = New-Object DwBarTrust
  [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
  $body = '{"metadata":{"ideName":"antigravity","extensionName":"antigravity","locale":"en","ideVersion":"unknown"}}'
  foreach ($p in $procs) {
    $cmd = $p.CommandLine
    $token = if ($cmd -match '-?-csrf[_-]token[= ]+"?([^\s"]+)') { $Matches[1] } else { '' }
    $ports = @(Get-NetTCPConnection -OwningProcess $p.ProcessId -State Listen | Select-Object -ExpandProperty LocalPort -Unique)
    if ($cmd -match '--extension_server_port[= ]+(\d+)') { $ports += [int]$Matches[1] }
    foreach ($port in $ports) {
      foreach ($scheme in @('https', 'http')) {
        $out.tried++
        $base = "${scheme}://127.0.0.1:$port/exa.language_server_pb.LanguageServerService"
        $h = @{ 'X-Codeium-Csrf-Token' = $token; 'Connect-Protocol-Version' = '1' }
        try {
          $s = Invoke-RestMethod -Method Post -Uri "$base/RetrieveUserQuotaSummary" -Headers $h -ContentType 'application/json' -Body $body -TimeoutSec 4
          $out.summary = $s
        } catch {}
        try {
          $u = Invoke-RestMethod -Method Post -Uri "$base/GetUserStatus" -Headers $h -ContentType 'application/json' -Body $body -TimeoutSec 4
          $out.status = $u
        } catch {}
        if ($out.summary -or $out.status) { $out | ConvertTo-Json -Compress -Depth 30; exit }
      }
    }
  }
  $out.error = 'no_answer'
} catch { $out.error = "$_" }
$out | ConvertTo-Json -Compress -Depth 30
"#;

/// Whether the Antigravity app (or IDE) language server is running, and its answer.
pub fn read() -> Reading {
    // Antigravity 2.34+: the hub's own discovery file.
    let hubs = hub_files();
    if !hubs.is_empty() {
        match read_hubs(&hubs) {
            Some(v) => {
                let mut r = parse(&v);
                r.source = Some("app".into());
                if !r.ok && r.notice.is_none() {
                    r.notice = Some("Antigravity 正在啟動，稍後自動重試".into());
                }
                return r;
            }
            None => crate::log!("antigravity", "hub files={} but none answered", hubs.len()),
        }
    }
    #[cfg(windows)]
    {
        match run_probe() {
            Ok(v) => {
                let names: Vec<String> = v["candidates"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|c| {
                        let flags = c["flags"].as_str().unwrap_or("");
                        format!(
                            "{}{}{}",
                            c["name"].as_str().unwrap_or("?"),
                            if c["token"] == true { "*" } else { "" },
                            if flags.is_empty() { String::new() } else { format!(" [{flags}]") }
                        )
                    })
                    .collect();
                crate::log!(
                    "antigravity",
                    "found={} tried={} error={} processes=[{}]",
                    v["found"],
                    v["tried"],
                    v["error"].as_str().unwrap_or("-"),
                    names.join(", ")
                );
                if v["found"] != true {
                    let why = match v["error"].as_str() {
                        Some("not_running") | None => "打開 Antigravity 後就會顯示用量".to_string(),
                        Some(e) => format!("讀取 Antigravity 失敗：{e}"),
                    };
                    let mut r = Reading::failed("antigravity", NAME, why);
                    r.source = Some("app".into());
                    return r;
                }
                if v["summary"].is_null() && v["status"].is_null() {
                    let mut r = Reading::failed("antigravity", NAME, "找到 Antigravity，但它的額度服務沒有回應");
                    r.source = Some("app".into());
                    return r;
                }
                let mut r = parse(&v);
                r.source = Some("app".into());
                if !r.ok && r.notice.is_none() {
                    r.notice = Some("Antigravity 正在啟動，稍後自動重試".into());
                }
                r
            }
            Err(e) => Reading::failed("antigravity", NAME, e),
        }
    }
    #[cfg(not(windows))]
    {
        let why = if needs_permission() { NOT_ALLOWED } else { "打開 Antigravity 後就會顯示用量" };
        let mut r = Reading::failed("antigravity", NAME, why);
        r.source = Some("app".into());
        r
    }
}

/// One running Antigravity hub, from `~/.gemini/antigravity/daemon/hub_<port>.json`.
#[derive(Debug, Clone, PartialEq)]
pub struct Hub {
    pub http_port: Option<u16>,
    pub token: String,
    modified: std::time::SystemTime,
}

/// Parse one hub file. The token stays in memory only: never logged, never on a command line.
pub fn parse_hub(text: &str) -> Option<(Option<u16>, String)> {
    let v: Value = serde_json::from_str(text.trim().trim_start_matches('\u{feff}')).ok()?;
    let token = v["csrfToken"].as_str().or_else(|| v["csrf_token"].as_str())?.trim().to_owned();
    if token.is_empty() {
        return None;
    }
    let port = |k: &str| v[k].as_u64().filter(|p| (1..=65535).contains(p)).map(|p| p as u16);
    Some((port("httpPort").or_else(|| port("http_port")), token))
}

/// Mac App Store version: the folder of hub files the user let DW Bar read. The App Sandbox
/// keeps everything in the home folder closed until the user picks it once.
static ALLOWED: std::sync::RwLock<Option<std::path::PathBuf>> = std::sync::RwLock::new(None);

pub const NOT_ALLOWED: &str = "要先允許 DW Bar 讀取 Antigravity 的用量（設定 → AI 帳號）";

pub fn allow(folder: Option<std::path::PathBuf>) {
    *ALLOWED.write().unwrap_or_else(|e| e.into_inner()) = folder;
}

/// The user still has to let DW Bar read the folder.
pub fn needs_permission() -> bool {
    cfg!(feature = "appstore") && ALLOWED.read().unwrap_or_else(|e| e.into_inner()).is_none()
}

/// Where Antigravity announces itself.
pub fn hub_dir() -> Option<std::path::PathBuf> {
    if cfg!(feature = "appstore") {
        if let Some(dir) = ALLOWED.read().unwrap_or_else(|e| e.into_inner()).clone() {
            return Some(dir);
        }
    }
    let home = std::env::var_os("USERPROFILE").map(std::path::PathBuf::from).or_else(crate::real_home)?;
    Some(home.join(".gemini").join("antigravity").join("daemon"))
}

/// The folder of hub files for what the user picked: the folder itself, or one or two levels
/// above it (`antigravity`, `.gemini`). `None` when it is some other folder.
pub fn hub_dir_in(picked: &std::path::Path) -> Option<std::path::PathBuf> {
    let is_hub_dir = |p: &std::path::Path| p.ends_with("antigravity/daemon");
    [picked.to_path_buf(), picked.join("daemon"), picked.join("antigravity").join("daemon")].into_iter().find(|p| is_hub_dir(p) && p.is_dir())
}

/// Hub files, newest first (stale ones from earlier launches simply refuse the connection).
fn hub_files() -> Vec<Hub> {
    let Some(dir) = hub_dir() else { return Vec::new() };
    let Ok(entries) = std::fs::read_dir(&dir) else {
        return Vec::new();
    };
    let mut hubs: Vec<Hub> = entries
        .flatten()
        .filter(|e| {
            let n = e.file_name().to_string_lossy().to_lowercase();
            n.starts_with("hub_") && n.ends_with(".json")
        })
        .filter_map(|e| {
            let modified = e.metadata().ok()?.modified().ok()?;
            let text = std::fs::read_to_string(e.path()).ok()?;
            let (http_port, token) = parse_hub(&text)?;
            // The file name carries the HTTP port too (hub_<port>.json).
            let http_port = http_port.or_else(|| {
                let n = e.file_name().to_string_lossy().to_lowercase();
                n.trim_start_matches("hub_").trim_end_matches(".json").parse().ok()
            });
            Some(Hub { http_port, token, modified })
        })
        .collect();
    hubs.sort_by_key(|h| std::cmp::Reverse(h.modified));
    hubs.truncate(6);
    hubs
}

/// Ask the newest hub that answers; returns the same shape as the PowerShell probe.
fn read_hubs(hubs: &[Hub]) -> Option<Value> {
    const BODY: &str = r#"{"metadata":{"ideName":"antigravity","extensionName":"antigravity","locale":"en","ideVersion":"unknown"}}"#;
    for hub in hubs {
        let Some(port) = hub.http_port else { continue };
        let summary = rpc(port, "RetrieveUserQuotaSummary", BODY, &hub.token);
        if matches!(summary, Err(RpcError::Unreachable)) {
            continue;
        }
        let status = rpc(port, "GetUserStatus", BODY, &hub.token);
        let (summary, status) = (summary.ok(), status.ok());
        if summary.is_none() && status.is_none() {
            crate::log!("antigravity", "hub on port {port} answered but gave no quota");
            continue;
        }
        return Some(serde_json::json!({
            "found": true,
            "summary": summary.unwrap_or(Value::Null),
            "status": status.unwrap_or(Value::Null),
        }));
    }
    None
}

#[derive(Debug)]
enum RpcError {
    Unreachable,
    Status,
    Bad,
}

/// One Connect-RPC (JSON) call to the hub on 127.0.0.1 over plain HTTP/1.0.
fn rpc(port: u16, method: &str, body: &str, token: &str) -> Result<Value, RpcError> {
    use std::io::{Read, Write};
    use std::net::{SocketAddr, TcpStream};
    use std::time::Duration;
    let addr = SocketAddr::from(([127, 0, 0, 1], port));
    let mut s = TcpStream::connect_timeout(&addr, Duration::from_millis(1500)).map_err(|_| RpcError::Unreachable)?;
    let _ = s.set_read_timeout(Some(Duration::from_secs(8)));
    let _ = s.set_write_timeout(Some(Duration::from_secs(4)));
    let req = format!(
        "POST /exa.language_server_pb.LanguageServerService/{method} HTTP/1.0\r\nHost: 127.0.0.1:{port}\r\nContent-Type: application/json\r\nConnect-Protocol-Version: 1\r\nX-Codeium-Csrf-Token: {token}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
        body.len()
    );
    s.write_all(req.as_bytes()).map_err(|_| RpcError::Unreachable)?;
    let mut raw = Vec::new();
    let _ = s.take(8 << 20).read_to_end(&mut raw);
    let (code, payload) = split_http(&raw).ok_or(RpcError::Bad)?;
    if code != 200 {
        crate::log!("antigravity", "hub {method} → HTTP {code}");
        return Err(RpcError::Status);
    }
    serde_json::from_slice(&payload).map_err(|_| RpcError::Bad)
}

/// Status code and body of a raw HTTP response (handles chunked bodies too).
pub fn split_http(raw: &[u8]) -> Option<(u16, Vec<u8>)> {
    let head_end = raw.windows(4).position(|w| w == b"\r\n\r\n")?;
    let head = String::from_utf8_lossy(&raw[..head_end]).to_ascii_lowercase();
    let code: u16 = head.split_whitespace().nth(1)?.parse().ok()?;
    let body = &raw[head_end + 4..];
    if !head.contains("transfer-encoding: chunked") {
        return Some((code, body.to_vec()));
    }
    let mut out = Vec::new();
    let mut rest = body;
    loop {
        let line_end = rest.windows(2).position(|w| w == b"\r\n")?;
        let size_text = String::from_utf8_lossy(&rest[..line_end]);
        let size = usize::from_str_radix(size_text.split(';').next()?.trim(), 16).ok()?;
        rest = &rest[line_end + 2..];
        if size == 0 {
            return Some((code, out));
        }
        out.extend_from_slice(rest.get(..size)?);
        rest = rest.get(size + 2..).unwrap_or(&[]);
    }
}

#[cfg(windows)]
fn run_probe() -> Result<Value, String> {
    use std::io::Read;
    use std::os::windows::process::CommandExt;
    use std::time::{Duration, Instant};
    let system = std::env::var_os("SystemRoot").unwrap_or_else(|| "C:\\Windows".into());
    let ps = std::path::Path::new(&system).join("System32\\WindowsPowerShell\\v1.0\\powershell.exe");
    // -EncodedCommand (UTF-16LE base64) avoids Windows PowerShell's quote stripping.
    let script = encoded(PROBE);
    let mut child = std::process::Command::new(ps)
        .args(["-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-EncodedCommand", script.as_str()])
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::null())
        .creation_flags(0x0800_0000)
        .spawn()
        .map_err(|e| format!("無法啟動 PowerShell：{e}"))?;
    // Drain stdout on a thread so a large answer can never fill the pipe and stall the child.
    let mut stdout = child.stdout.take().ok_or_else(|| "沒有輸出".to_string())?;
    let reader = std::thread::spawn(move || {
        // Bytes, then lossy UTF-8: one stray byte must not throw away the whole answer.
        let mut bytes = Vec::new();
        let _ = stdout.read_to_end(&mut bytes);
        String::from_utf8_lossy(&bytes).into_owned()
    });
    let deadline = Instant::now() + Duration::from_secs(30);
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) if Instant::now() < deadline => std::thread::sleep(Duration::from_millis(100)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return Err("Antigravity 沒有在 30 秒內回應".into());
            }
        }
    }
    let text = reader.join().unwrap_or_default();
    let body = text.trim().trim_start_matches('\u{feff}');
    // PowerShell can print stray lines before the JSON; take the last line that parses.
    let parsed = serde_json::from_str::<Value>(body).ok().or_else(|| {
        body.lines().rev().find_map(|l| serde_json::from_str::<Value>(l.trim()).ok().filter(Value::is_object))
    });
    parsed.ok_or_else(|| {
        let head: String = body.chars().take(240).collect();
        crate::log!("antigravity", "unparseable probe output ({} bytes): {}", body.len(), head.replace(['\r', '\n'], " "));
        "Antigravity 回傳了無法辨識的資料".to_string()
    })
}

/// PowerShell `-EncodedCommand`: base64 of the UTF-16LE script.
#[cfg_attr(not(windows), allow(dead_code))]
fn encoded(script: &str) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let bytes: Vec<u8> = script.encode_utf16().flat_map(|u| u.to_le_bytes()).collect();
    let mut out = String::with_capacity(bytes.len() * 4 / 3 + 4);
    for chunk in bytes.chunks(3) {
        let n = (chunk[0] as u32) << 16 | (*chunk.get(1).unwrap_or(&0) as u32) << 8 | *chunk.get(2).unwrap_or(&0) as u32;
        for i in 0..4 {
            if i <= chunk.len() {
                out.push(T[(n >> (18 - 6 * i) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

fn reset_of(v: &Value) -> Option<i64> {
    for key in ["resetTime", "reset_time", "resetsAt", "nextResetTime"] {
        let r = &v[key];
        if let Some(s) = r.as_str() {
            if let Ok(d) = chrono::DateTime::parse_from_rfc3339(s) {
                return Some(d.timestamp());
            }
            if let Ok(n) = s.parse::<i64>() {
                return Some(n);
            }
        }
        if let Some(n) = r.as_i64() {
            return Some(n);
        }
    }
    None
}

fn period_of(text: &str) -> Period {
    let t = text.to_lowercase();
    if t.contains("week") || t.contains("7d") {
        Period::Week
    } else if t.contains("5h") || t.contains("hour") || t.contains("session") {
        Period::FiveHour
    } else {
        Period::Other
    }
}

/// `remainingFraction` of a quota object. proto3 JSON leaves out fields equal to zero, so an
/// exhausted quota arrives as `{"resetTime": …}` with no fraction: a quota object that is
/// present but has no fraction means nothing is left.
fn quota_fraction(q: &Value) -> Option<f64> {
    match q.get("remainingFraction").and_then(Value::as_f64) {
        Some(f) => Some(f),
        None if q.is_object() => Some(0.0),
        None => None,
    }
}

/// Remaining fraction of a summary bucket: its `remaining` object, else a flat field.
fn fraction_of(b: &Value) -> Option<f64> {
    if let Some(f) = b["remainingFraction"].as_f64() {
        return Some(f);
    }
    quota_fraction(&b["remaining"])
}

/// Parse the probe output: quota summary groups first, else per-model quotas from user status.
pub fn parse(v: &Value) -> Reading {
    let mut r = Reading::empty("antigravity", NAME);
    let summary = if v["summary"]["response"].is_object() { &v["summary"]["response"] } else { &v["summary"] };
    for group in summary["groups"].as_array().into_iter().flatten() {
        let gname = group["displayName"].as_str().unwrap_or("模型");
        for b in group["buckets"].as_array().into_iter().flatten() {
            let Some(frac) = fraction_of(b) else {
                continue;
            };
            let cadence = [&b["window"], &b["bucketId"], &b["displayName"]]
                .iter()
                .filter_map(|x| x.as_str())
                .collect::<Vec<_>>()
                .join(" ");
            let period = period_of(&cadence);
            let label = match period {
                Period::FiveHour => format!("{gname} · 5 小時"),
                Period::Week => format!("{gname} · 每週"),
                _ => format!("{gname} · {}", b["displayName"].as_str().unwrap_or("額度")),
            };
            r.windows.push(Window {
                period,
                label,
                used_percent: ((1.0 - frac) * 100.0).clamp(0.0, 100.0),
                resets_at: reset_of(&b["remaining"]).or_else(|| reset_of(b)),
                group: group["displayName"].as_str().map(str::to_owned),
            });
        }
    }
    if r.windows.is_empty() {
        // Legacy: per-model quota; the most constrained model stands for the session.
        let models = v["status"]["userStatus"]["cascadeModelConfigData"]["clientModelConfigs"].as_array().cloned().unwrap_or_default();
        let lowest = models
            .iter()
            .filter_map(|m| Some((quota_fraction(&m["quotaInfo"])?, m)))
            .min_by(|a, b| a.0.total_cmp(&b.0));
        if let Some((frac, m)) = lowest {
            r.windows.push(Window {
                period: Period::FiveHour,
                label: "模型額度".into(),
                used_percent: ((1.0 - frac) * 100.0).clamp(0.0, 100.0),
                resets_at: reset_of(&m["quotaInfo"]),
                group: None,
            });
        }
    }
    // The tightest window of each period comes first, so the rings show what runs out first.
    r.windows.sort_by(|a, b| b.used_percent.total_cmp(&a.used_percent));
    let us = &v["status"]["userStatus"];
    r.account = us["email"].as_str().map(str::to_owned);
    r.plan = us["planStatus"]["planInfo"]["planName"]
        .as_str()
        .or_else(|| us["userTier"]["name"].as_str())
        .map(str::to_owned);
    r.ok = !r.windows.is_empty();
    r
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn picked_folder() {
        let root = std::env::temp_dir().join(format!("dwbar-hub-dir-{}", std::process::id()));
        let hubs = root.join(".gemini").join("antigravity").join("daemon");
        std::fs::create_dir_all(&hubs).unwrap();
        for picked in [&hubs, &root.join(".gemini/antigravity"), &root.join(".gemini")] {
            assert_eq!(hub_dir_in(picked).as_ref(), Some(&hubs));
        }
        assert_eq!(hub_dir_in(&root), None);
        let _ = std::fs::remove_dir_all(&root);
    }
    use serde_json::json;

    #[test]
    fn summary_groups() {
        let r = parse(&json!({"found": true, "summary": {"response": {"groups": [
            {"displayName": "Gemini Models", "buckets": [
                {"bucketId": "gemini-5h", "remaining": {"remainingFraction": 0.8, "resetTime": "2026-10-29T12:00:00Z"}},
                {"bucketId": "gemini-weekly", "remaining": {"remainingFraction": 0.4}}
            ]},
            {"displayName": "Claude and GPT models", "buckets": [
                {"bucketId": "claude-gpt-5h", "window": "5h", "remaining": {"remainingFraction": 0.1}}
            ]}
        ]}}, "status": {"userStatus": {"email": "a@b.c"}}}));
        assert!(r.ok);
        assert_eq!(r.windows.len(), 3);
        // tightest five-hour window first
        assert_eq!(r.window(Period::FiveHour).unwrap().label, "Claude and GPT models · 5 小時");
        assert_eq!(r.window(Period::FiveHour).unwrap().group.as_deref(), Some("Claude and GPT models"));
        assert_eq!(r.window(Period::Week).unwrap().group.as_deref(), Some("Gemini Models"));
        assert!((r.window(Period::Week).unwrap().used_percent - 60.0).abs() < 1e-9);
        assert_eq!(r.account.as_deref(), Some("a@b.c"));
    }

    #[test]
    fn hub_file() {
        let (port, token) = parse_hub(r#"{"pid":44772,"httpsPort":5739,"httpPort":5740,"lsVersion":"2.39.0","csrfToken":"abc-123"}"#).unwrap();
        assert_eq!(port, Some(5740));
        assert_eq!(token, "abc-123");
        assert!(parse_hub(r#"{"pid":1,"httpPort":5740}"#).is_none());
        assert!(parse_hub("not json").is_none());
    }

    #[test]
    fn http_bodies() {
        let (c, b) = split_http(b"HTTP/1.0 200 OK\r\nContent-Type: application/json\r\n\r\n{\"a\":1}").unwrap();
        assert_eq!((c, b.as_slice()), (200, &b"{\"a\":1}"[..]));
        let (c, b) = split_http(b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\n{\"a\r\n4\r\n\":1}\r\n0\r\n\r\n").unwrap();
        assert_eq!((c, b.as_slice()), (200, &b"{\"a\":1}"[..]));
        assert_eq!(split_http(b"HTTP/1.1 401 Unauthorized\r\n\r\n{}").unwrap().0, 401);
    }

    #[test]
    fn hub_round_trip() {
        use std::io::{Read, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            for _ in 0..2 {
                let (mut s, _) = listener.accept().unwrap();
                let mut buf = vec![0u8; 4096];
                let n = s.read(&mut buf).unwrap();
                let req = String::from_utf8_lossy(&buf[..n]).to_string();
                let body = if !req.contains("X-Codeium-Csrf-Token: tok") {
                    "HTTP/1.0 401 Unauthorized\r\n\r\n{}".to_string()
                } else if req.contains("RetrieveUserQuotaSummary") {
                    "HTTP/1.0 200 OK\r\n\r\n{\"groups\":[{\"displayName\":\"Gemini\",\"buckets\":[{\"bucketId\":\"gemini-5h\",\"remaining\":{\"remainingFraction\":0.75}}]}]}".to_string()
                } else {
                    "HTTP/1.0 200 OK\r\n\r\n{\"userStatus\":{\"email\":\"a@b.c\"}}".to_string()
                };
                s.write_all(body.as_bytes()).unwrap();
            }
        });
        let hub = Hub { http_port: Some(port), token: "tok".into(), modified: std::time::SystemTime::now() };
        let v = read_hubs(&[hub]).unwrap();
        server.join().unwrap();
        let r = parse(&v);
        assert!(r.ok);
        assert_eq!(r.window(Period::FiveHour).unwrap().used_percent, 25.0);
        assert_eq!(r.account.as_deref(), Some("a@b.c"));
    }

    #[test]
    fn encoded_command() {
        // "ab" in UTF-16LE = 61 00 62 00
        assert_eq!(encoded("ab"), "YQBiAA==");
        assert_eq!(encoded("a"), "YQA=");
    }

    #[test]
    fn exhausted_buckets_omit_the_fraction() {
        // proto3 JSON drops remainingFraction when it is 0.
        let r = parse(&json!({"summary": {"groups": [{"displayName": "Gemini", "buckets": [
            {"bucketId": "gemini-5h", "remaining": {"resetTime": "2026-10-29T12:00:00Z"}},
            {"bucketId": "gemini-weekly", "remaining": {"remainingFraction": 0.5}},
            {"bucketId": "no-quota-info"}
        ]}]}}));
        assert!(r.ok);
        assert_eq!(r.windows.len(), 2);
        let five = r.window(Period::FiveHour).unwrap();
        assert_eq!(five.used_percent, 100.0);
        assert!(five.resets_at.is_some());
        let legacy = parse(&json!({"status": {"userStatus": {"cascadeModelConfigData": {"clientModelConfigs": [
            {"quotaInfo": {"remainingFraction": 0.9}},
            {"quotaInfo": {"resetTime": "2026-10-29T12:00:00Z"}},
            {"modelName": "no quota"}
        ]}}}}));
        assert_eq!(legacy.window(Period::FiveHour).unwrap().used_percent, 100.0);
    }

    #[test]
    fn legacy_model_quota() {
        let r = parse(&json!({"found": true, "summary": null, "status": {"userStatus": {"cascadeModelConfigData": {"clientModelConfigs": [
            {"quotaInfo": {"remainingFraction": 0.9}},
            {"quotaInfo": {"remainingFraction": 0.25, "resetTime": "2026-10-29T12:00:00Z"}}
        ]}}}}));
        assert!(r.ok);
        assert_eq!(r.window(Period::FiveHour).unwrap().used_percent, 75.0);
    }
}
