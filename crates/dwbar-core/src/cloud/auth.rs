//! Signing in: the browser goes to `{BASE}/auth/{google|apple}/start`, the Worker sends it back
//! to a one-shot listener on `http://127.0.0.1:<port>/done?code&state`, and the one-time code
//! is exchanged for tokens (`POST /api/auth/exchange`). The tokens live in `account.json`
//! next to the settings, readable by this user only.
use super::api::{Account, ApiError};
use serde::{Deserialize, Serialize};
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

/// The browser may take this long to come back.
pub const SIGN_IN_TIMEOUT: Duration = Duration::from_secs(5 * 60);
/// Path the Worker redirects to on the loopback listener.
pub const RET_PATH: &str = "/done";
pub const PROVIDERS: [&str; 2] = ["google", "apple"];

/// Percent-encode everything but the URL-safe unreserved characters.
pub fn encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

fn decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'+' => out.push(b' '),
            b'%' if i + 2 < bytes.len() => {
                let hex = std::str::from_utf8(&bytes[i + 1..i + 3]).ok().and_then(|h| u8::from_str_radix(h, 16).ok());
                match hex {
                    Some(v) => {
                        out.push(v);
                        i += 2;
                    }
                    None => out.push(b'%'),
                }
            }
            b => out.push(b),
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// A fresh app `state` for one sign-in (url-safe, 32 chars).
pub fn new_state() -> String {
    super::random_hex(16)
}

/// `{base}/auth/{provider}/start?ret=http://127.0.0.1:<port>/done&state=<state>`.
pub fn start_url(base: &str, provider: &str, port: u16, state: &str) -> String {
    let ret = format!("http://127.0.0.1:{port}{RET_PATH}");
    format!("{base}/auth/{provider}/start?ret={}&state={}", encode(&ret), encode(state))
}

/// What came back on the loopback listener.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Redirect {
    Code(String),
    /// `?error=` from the Worker (`cancelled`, `not_configured`, …), or `cancelled`.
    Error(String),
    /// Not ours (favicon, another state): answer 404 and keep waiting.
    Ignore,
}

/// Read the request line `GET /done?code=…&state=… HTTP/1.1`.
pub fn parse_redirect(request: &str, state: &str) -> Redirect {
    let target = request.lines().next().and_then(|l| l.split_whitespace().nth(1)).unwrap_or("");
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    if path != RET_PATH {
        return Redirect::Ignore;
    }
    let mut code = None;
    let mut error = None;
    let mut got_state = None;
    for pair in query.split('&') {
        let (k, v) = pair.split_once('=').unwrap_or((pair, ""));
        let v = decode(v);
        match k {
            "code" => code = Some(v),
            "error" => error = Some(v),
            "state" => got_state = Some(v),
            _ => {}
        }
    }
    if got_state.as_deref() != Some(state) {
        return Redirect::Ignore;
    }
    match (code, error) {
        (Some(c), _) if !c.is_empty() && c.len() <= 512 => Redirect::Code(c),
        (_, Some(e)) => {
            let clean: String = e.chars().filter(|c| c.is_ascii_alphanumeric() || *c == '_').take(40).collect();
            Redirect::Error(if clean.is_empty() { "cancelled".into() } else { clean })
        }
        _ => Redirect::Error("cancelled".into()),
    }
}

fn html_escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

/// The little page the browser tab shows once it is back.
pub fn done_page(message: &str) -> String {
    format!(
        "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><title>DW Bar</title>\
         <body style=\"font:600 17px system-ui,sans-serif;display:grid;place-items:center;height:90vh;margin:0;\
         background:#120d26;color:#f3f1ff\"><p style=\"padding:18px 26px;border-radius:16px;background:#1f1840;\
         border:1px solid #2f2758\"><span style=\"color:#f8a628\">●</span> {}</p>",
        html_escape(message)
    )
}

/// The one-shot listener on 127.0.0.1 that the Worker sends the browser back to.
pub struct Loopback {
    listener: TcpListener,
    port: u16,
}

impl Loopback {
    pub fn bind() -> std::io::Result<Self> {
        let listener = TcpListener::bind("127.0.0.1:0")?;
        let port = listener.local_addr()?.port();
        listener.set_nonblocking(true)?;
        Ok(Loopback { listener, port })
    }

    pub fn port(&self) -> u16 {
        self.port
    }

    /// Wait (blocking) for the browser. `Ok(code)`, or `Err` with `cancelled`, `timeout`,
    /// `network` or the Worker's error code. The tab gets `ok_page` / `fail_page`.
    pub fn wait(&self, state: &str, ok_page: &str, fail_page: &str, timeout: Duration, cancel: &AtomicBool) -> Result<String, String> {
        let deadline = Instant::now() + timeout;
        loop {
            if cancel.load(Ordering::SeqCst) {
                return Err("cancelled".into());
            }
            if Instant::now() >= deadline {
                return Err("timeout".into());
            }
            match self.listener.accept() {
                Ok((stream, _)) => {
                    if let Some(result) = answer(stream, state, ok_page, fail_page) {
                        return result;
                    }
                }
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => std::thread::sleep(Duration::from_millis(100)),
                Err(_) => std::thread::sleep(Duration::from_millis(200)),
            }
        }
    }
}

/// Handle one connection: `None` when it was not the redirect we wait for.
fn answer(mut stream: TcpStream, state: &str, ok_page: &str, fail_page: &str) -> Option<Result<String, String>> {
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));
    let mut buf = vec![0u8; 8192];
    let mut n = 0;
    // Read until the end of the request line (browsers send it in the first packet anyway).
    while n < buf.len() {
        match stream.read(&mut buf[n..]) {
            Ok(0) => break,
            Ok(k) => {
                n += k;
                if buf[..n].windows(2).any(|w| w == b"\r\n") {
                    break;
                }
            }
            Err(_) => break,
        }
    }
    let head = String::from_utf8_lossy(&buf[..n]).into_owned();
    let result = match parse_redirect(&head, state) {
        Redirect::Ignore => {
            let _ = stream.write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
            return None;
        }
        Redirect::Code(c) => Ok(c),
        Redirect::Error(e) => Err(e),
    };
    let body = done_page(if result.is_ok() { ok_page } else { fail_page });
    let resp = format!(
        "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
        body.len()
    );
    let _ = stream.write_all(resp.as_bytes());
    let _ = stream.flush();
    Some(result)
}

/// Tokens of the signed-in DW Bar account.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Session {
    pub access: String,
    /// Unix seconds.
    pub access_expires: i64,
    pub refresh: String,
    pub account: Account,
    /// The provider used for this sign-in ("google" / "apple").
    #[serde(default)]
    pub method: String,
}

#[derive(Deserialize)]
struct TokenBody {
    access: String,
    access_expires: i64,
    refresh: String,
    account: Account,
}

impl Session {
    /// The body of `/api/auth/exchange` and `/api/auth/refresh`.
    pub fn from_body(body: &str, method: &str) -> Result<Session, ApiError> {
        let t: TokenBody = serde_json::from_str(body).map_err(|_| ApiError::Server(200, "bad_body".into()))?;
        if t.access.is_empty() || t.refresh.is_empty() || t.account.id.is_empty() {
            return Err(ApiError::Server(200, "bad_body".into()));
        }
        Ok(Session { access: t.access, access_expires: t.access_expires, refresh: t.refresh, account: t.account, method: method.into() })
    }

    /// After a refresh: the new tokens, keeping how this sign-in was made.
    pub fn refreshed(&self, body: &str) -> Result<Session, ApiError> {
        Session::from_body(body, &self.method)
    }

    /// The access token is good for at least another minute.
    pub fn access_valid(&self, now: i64) -> bool {
        !self.access.is_empty() && now + 60 < self.access_expires
    }

    pub fn path() -> PathBuf {
        Self::path_in(&crate::data_dir())
    }

    pub fn path_in(dir: &Path) -> PathBuf {
        dir.join("account.json")
    }

    pub fn load_from(path: &Path) -> Option<Session> {
        let text = std::fs::read_to_string(path).ok()?;
        serde_json::from_str::<Session>(&text).ok().filter(|s| !s.refresh.is_empty())
    }

    /// Write-then-rename; on macOS / Linux the file is created with mode 0600.
    pub fn save_to(&self, path: &Path) -> std::io::Result<()> {
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        let body = serde_json::to_vec(self).map_err(std::io::Error::other)?;
        let tmp = path.with_file_name(format!("account.json.{}.tmp", std::process::id()));
        let _ = std::fs::remove_file(&tmp);
        write_private(&tmp, &body).inspect_err(|_| {
            let _ = std::fs::remove_file(&tmp);
        })?;
        std::fs::rename(&tmp, path).inspect_err(|_| {
            let _ = std::fs::remove_file(&tmp);
        })
    }

    pub fn delete_at(path: &Path) {
        let _ = std::fs::remove_file(path);
    }

    /// `/api/auth/refresh` body.
    pub fn refresh_body(&self) -> Vec<u8> {
        serde_json::json!({ "refresh": self.refresh }).to_string().into_bytes()
    }
}

/// `/api/auth/exchange` body.
pub fn exchange_body(code: &str, device: &super::Identity) -> Vec<u8> {
    serde_json::json!({ "code": code, "device": device.json() }).to_string().into_bytes()
}

#[cfg(unix)]
fn write_private(path: &Path, body: &[u8]) -> std::io::Result<()> {
    use std::os::unix::fs::OpenOptionsExt;
    let mut f = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(path)?;
    f.write_all(body)?;
    f.sync_all()
}

/// Windows: `%LOCALAPPDATA%` is already private to the user (its ACL grants only the user,
/// SYSTEM and Administrators).
#[cfg(not(unix))]
fn write_private(path: &Path, body: &[u8]) -> std::io::Result<()> {
    let mut f = std::fs::OpenOptions::new().write(true).create_new(true).open(path)?;
    f.write_all(body)?;
    f.sync_all()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn start_url_shape() {
        let u = start_url("https://x.test", "google", 51234, "abc_123");
        assert_eq!(u, "https://x.test/auth/google/start?ret=http%3A%2F%2F127.0.0.1%3A51234%2Fdone&state=abc_123");
        assert_eq!(new_state().len(), 32);
    }

    #[test]
    fn redirects() {
        let req = |t: &str| format!("GET {t} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n");
        assert_eq!(parse_redirect(&req("/done?code=acct.AbC-_9&state=s1"), "s1"), Redirect::Code("acct.AbC-_9".into()));
        assert_eq!(parse_redirect(&req("/done?state=s1&code=a%2Eb"), "s1"), Redirect::Code("a.b".into()));
        assert_eq!(parse_redirect(&req("/done?error=not_configured&state=s1"), "s1"), Redirect::Error("not_configured".into()));
        assert_eq!(parse_redirect(&req("/done?error=%3Cscript%3E&state=s1"), "s1"), Redirect::Error("script".into()));
        assert_eq!(parse_redirect(&req("/done?state=s1"), "s1"), Redirect::Error("cancelled".into()));
        assert_eq!(parse_redirect(&req("/done?code=x&state=other"), "s1"), Redirect::Ignore);
        assert_eq!(parse_redirect(&req("/favicon.ico"), "s1"), Redirect::Ignore);
        assert_eq!(parse_redirect("", "s1"), Redirect::Ignore);
        assert_eq!(decode("a%20b+c%zz%4"), "a b c%zz%4");
    }

    fn get(port: u16, target: &str) -> String {
        let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
        write!(s, "GET {target} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n").unwrap();
        let mut out = String::new();
        let _ = s.read_to_string(&mut out);
        out
    }

    #[test]
    fn loopback_round_trip() {
        let lb = Loopback::bind().unwrap();
        let port = lb.port();
        let client = std::thread::spawn(move || {
            let miss = get(port, "/favicon.ico");
            let hit = get(port, "/done?code=one.time&state=st");
            (miss, hit)
        });
        let cancel = AtomicBool::new(false);
        let r = lb.wait("st", "可以回到 DW Bar 了", "fail", Duration::from_secs(10), &cancel);
        assert_eq!(r, Ok("one.time".into()));
        let (miss, hit) = client.join().unwrap();
        assert!(miss.starts_with("HTTP/1.1 404"));
        assert!(hit.starts_with("HTTP/1.1 200") && hit.contains("可以回到 DW Bar 了"));
    }

    #[test]
    fn loopback_cancel_and_timeout() {
        let lb = Loopback::bind().unwrap();
        let cancel = AtomicBool::new(true);
        assert_eq!(lb.wait("s", "", "", Duration::from_secs(10), &cancel), Err("cancelled".into()));
        let cancel = AtomicBool::new(false);
        assert_eq!(lb.wait("s", "", "", Duration::from_millis(150), &cancel), Err("timeout".into()));
        let port = lb.port();
        let t = std::thread::spawn(move || get(port, "/done?error=access_denied&state=s"));
        assert_eq!(lb.wait("s", "", "沒有完成", Duration::from_secs(10), &cancel), Err("access_denied".into()));
        assert!(t.join().unwrap().contains("沒有完成"));
    }

    #[test]
    fn session_file() {
        let body = r#"{"access":"v1.a.b","access_expires":1000,"refresh":"acc.ses.rnd","account":{"id":"acc","email":"a@b.c","providers":["google"]}}"#;
        let s = Session::from_body(body, "google").unwrap();
        assert_eq!(s.account.email, "a@b.c");
        assert!(s.access_valid(900) && !s.access_valid(950));
        assert!(Session::from_body("{}", "google").is_err());
        assert!(Session::from_body(r#"{"access":"","access_expires":1,"refresh":"r","account":{"id":"a","email":""}}"#, "google").is_err());
        let dir = std::env::temp_dir().join(format!("dwbar-session-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let path = Session::path_in(&dir);
        s.save_to(&path).unwrap();
        s.save_to(&path).unwrap(); // overwrite works
        assert_eq!(Session::load_from(&path), Some(s.clone()));
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(std::fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o600);
        }
        let r = s.refreshed(&body.replace("v1.a.b", "v1.c.d")).unwrap();
        assert_eq!((r.access.as_str(), r.method.as_str()), ("v1.c.d", "google"));
        Session::delete_at(&path);
        assert!(Session::load_from(&path).is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
