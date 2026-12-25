//! Error reports (ported from CopyC's diag_core): what a problem is, how often to ask about
//! it, what goes to `POST {BASE}/api/report`, and the crash file a panic leaves for the
//! next launch. The log itself is [`crate::log`] (`logs/dwbar.log`), which never holds
//! emails or the computer's user name in a path ([`scrub`]).
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

/// Log lines sent with a report.
pub const REPORT_LINES: usize = 200;
/// The same problem is asked about at most this often a day; after that the setting decides.
pub const PROMPTS_PER_DAY: u32 = 2;
/// The same problem is uploaded anonymously at most this often a day.
pub const UPLOADS_PER_DAY: u32 = 5;
/// No answer for this long counts as unanswered: then the setting decides.
pub const ANSWER_WAIT: Duration = Duration::from_secs(10 * 60);

pub fn now_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

/// What may not leave this computer in a log or a report: every word that looks like an email
/// becomes `<email>`, and the user name in a path (`C:\\Users\\name\\…`, `/Users/name/…`) `<user>`.
pub fn scrub(text: &str) -> String {
    scrub_emails(&scrub_users(text, home()))
}

/// This user's home folder, e.g. `C:\\Users\\name`.
fn home() -> Option<&'static str> {
    static HOME: OnceLock<Option<String>> = OnceLock::new();
    HOME.get_or_init(|| {
        let home = std::env::var(if cfg!(windows) { "USERPROFILE" } else { "HOME" }).ok()?;
        Some(home.trim_end_matches(['\\', '/']).to_string())
    })
    .as_deref()
}

/// Folders whose subfolders are named after the users.
const USER_DIRS: [&str; 2] = ["users", "home"];

/// The user name in every path becomes `<user>`. `home` settles a name with spaces that ends the
/// path; any other name is read from the path itself, so a colleague's or a build machine's
/// path is covered too.
fn scrub_users(text: &str, home: Option<&str>) -> String {
    let own = home.and_then(|h| h.rsplit(['\\', '/']).next()).filter(|n| !n.is_empty());
    let is_sep = |c: char| c == '\\' || c == '/';
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find(is_sep) {
        // `rest[at..]` starts with a separator (or a doubled one: `C:\\\\Users`).
        let after = rest[at..].trim_start_matches(is_sep);
        out.push_str(&rest[..rest.len() - after.len()]);
        rest = after;
        let Some(dir) = USER_DIRS.iter().find(|d| after.get(..d.len()).is_some_and(|w| w.eq_ignore_ascii_case(d))) else { continue };
        let tail = &after[dir.len()..];
        let name = tail.trim_start_matches(is_sep);
        if name.len() == tail.len() {
            continue; // `/users.json`, `/homebrew`
        }
        out.push_str(&after[..after.len() - name.len()]);
        let len = user_len(name, own);
        if len > 0 {
            out.push_str("<user>");
        }
        rest = &name[len..];
    }
    out.push_str(rest);
    out
}

/// How many bytes at the start of `text` are the user name.
fn user_len(text: &str, own: Option<&str>) -> usize {
    if text.starts_with("<user>") {
        return 0; // scrubbed before (the log is scrubbed again when it is sent)
    }
    if let Some(own) = own {
        let ends = |t: &str| t.chars().next().is_none_or(|c| !c.is_alphanumeric());
        if text.get(..own.len()).is_some_and(|t| t.eq_ignore_ascii_case(own)) && ends(&text[own.len()..]) {
            return own.len();
        }
    }
    // Up to a character no user name can hold. A separator there: all of it is the name, spaces
    // included. Otherwise the path ends with the name, and the name ends at the first space.
    let end = text
        .find(|c: char| c.is_control() || matches!(c, '\\' | '/' | ':' | '*' | '?' | '"' | '<' | '>' | '|' | '[' | ']' | ';' | '=' | ',' | '+' | '\'' | '`' | ')'))
        .unwrap_or(text.len());
    if text[end..].starts_with(['\\', '/']) {
        end
    } else {
        text[..end].find(char::is_whitespace).unwrap_or(end)
    }
}

/// Every word that looks like an email becomes `<email>`.
fn scrub_emails(text: &str) -> String {
    text.split_inclusive(|c: char| c.is_whitespace())
        .map(|word| {
            let core = word.trim_end();
            // Keep surrounding punctuation like "(a@b.c)" readable but still scrubbed.
            let start = core.find(|c: char| c.is_alphanumeric()).unwrap_or(0);
            let body = core[start..].trim_end_matches(|c: char| !c.is_alphanumeric());
            match body.find('@') {
                Some(i) if i > 0 && body[i + 1..].contains('.') && !body[i + 1..].starts_with('.') => {
                    let end = start + body.len();
                    format!("{}<email>{}{}", &core[..start], &core[end..], &word[core.len()..])
                }
                _ => word.to_string(),
            }
        })
        .collect()
}

/// The same problem at most `limit` times a day.
pub struct Limiter {
    limit: u32,
    seen: Mutex<HashMap<String, (u64, u32)>>,
}

impl Limiter {
    pub fn new(limit: u32) -> Self {
        Limiter { limit, seen: Mutex::new(HashMap::new()) }
    }

    /// True (and counted) while today's limit for `sig` is not reached.
    pub fn allow(&self, sig: &str, now_ms: u64) -> bool {
        let day = now_ms / 86_400_000;
        let mut seen = self.seen.lock().unwrap_or_else(|e| e.into_inner());
        let entry = seen.entry(sig.to_string()).or_insert((day, 0));
        if entry.0 != day {
            *entry = (day, 0);
        }
        if entry.1 >= self.limit {
            return false;
        }
        entry.1 += 1;
        true
    }
}

/// The problems answered 「不用」 today: none of them is sent by itself until tomorrow.
#[derive(Default)]
pub struct Refused {
    seen: Mutex<HashMap<String, u64>>,
}

impl Refused {
    pub fn add(&self, sig: &str, now_ms: u64) {
        self.seen.lock().unwrap_or_else(|e| e.into_inner()).insert(sig.to_string(), now_ms / 86_400_000);
    }

    pub fn has(&self, sig: &str, now_ms: u64) -> bool {
        self.seen.lock().unwrap_or_else(|e| e.into_inner()).get(sig) == Some(&(now_ms / 86_400_000))
    }
}

/// Something went wrong (not decided yet whether it is sent).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Problem {
    /// crash / sync / signin / app / manual
    pub kind: String,
    /// e.g. `sync.upload`
    pub code: String,
    pub message: String,
    /// The log when it happened.
    #[serde(default)]
    pub log: String,
    pub at: u64,
}

impl Problem {
    pub fn new(kind: &str, code: &str, message: &str, log: String) -> Self {
        Problem { kind: clean_code(kind), code: clean_code(code), message: scrub(message).chars().take(500).collect(), log, at: now_ms() }
    }

    /// The same kind of problem (for the limits).
    pub fn sig(&self) -> String {
        format!("{}|{}", self.kind, self.code)
    }
}

/// Lower-case letters, digits and `._-` only, at most 64 (the server's rule).
pub fn clean_code(code: &str) -> String {
    let out: String = code
        .to_ascii_lowercase()
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-') { c } else { '-' })
        .take(64)
        .collect();
    let out = out.trim_start_matches(['.', '_', '-']).to_string();
    if out.is_empty() {
        "unknown".into()
    } else {
        out
    }
}

/// `("sync", "upload: http 500")` → `sync.upload`.
pub fn code_from(prefix: &str, message: &str) -> String {
    let step = message.split([':', ' ']).next().unwrap_or("").trim();
    if step.is_empty() {
        clean_code(prefix)
    } else {
        clean_code(&format!("{prefix}.{step}"))
    }
}

/// A fixed short code for a code location, so one panic site is one problem.
pub fn panic_code(location: &str) -> String {
    let mut h: u32 = 0x811c_9dc5;
    for b in location.bytes() {
        h ^= u32::from(b);
        h = h.wrapping_mul(0x0100_0193);
    }
    format!("panic.{h:08x}")
}

/// What this device fills in.
pub struct Context<'a> {
    /// "windows" | "macos"
    pub platform: &'a str,
    /// 16 hex characters.
    pub device: &'a str,
    pub version: &'a str,
    pub os: &'a str,
    pub lang: &'a str,
}

/// The `POST /api/report` body. `email` empty = anonymous.
pub fn payload(ctx: &Context<'_>, p: &Problem, description: &str, email: &str) -> Vec<u8> {
    let device = if ctx.device.len() == 16 && ctx.device.chars().all(|c| c.is_ascii_hexdigit()) {
        ctx.device.to_ascii_lowercase()
    } else {
        "0000000000000000".to_string()
    };
    let log = scrub(&p.log);
    let log: String = log.chars().rev().take(60_000).collect::<Vec<_>>().into_iter().rev().collect();
    let description: String = description.trim().chars().take(1000).collect();
    serde_json::json!({
        "v": 1,
        "platform": ctx.platform,
        "kind": p.kind,
        "code": p.code,
        "device": device,
        "version": ctx.version,
        "os": ctx.os,
        // Again: a crash file may come from a version that kept the user name.
        "message": scrub(&p.message),
        "log": log,
        "description": description,
        "email": email.trim(),
        "lang": ctx.lang,
    })
    .to_string()
    .into_bytes()
}

/// `logs/crash.json`: the panic of the last run, asked about on the next launch.
pub fn crash_path() -> PathBuf {
    crate::data_dir().join("logs").join("crash.json")
}

/// Called from the panic hook: keep this crash for the next launch.
pub fn write_crash(path: &Path, message: &str, location: &str) {
    crate::log::write("crash", &format!("{message} at {location}"));
    let problem = Problem::new("crash", &panic_code(location), &format!("{message} ({location})"), crate::log::tail(REPORT_LINES).join("\n"));
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    if let Ok(json) = serde_json::to_vec(&problem) {
        let _ = std::fs::write(path, json);
    }
}

/// The panic's message and `file:line` from the hook's info.
pub fn panic_parts(info: &std::panic::PanicHookInfo<'_>) -> (String, String) {
    let location = info.location().map(|l| format!("{}:{}", l.file(), l.line())).unwrap_or_default();
    let message = info
        .payload()
        .downcast_ref::<&str>()
        .map(|s| s.to_string())
        .or_else(|| info.payload().downcast_ref::<String>().cloned())
        .unwrap_or_else(|| "panic".into());
    (message, location)
}

/// The crash the last run left (the file is removed).
pub fn take_crash(path: &Path) -> Option<Problem> {
    let raw = std::fs::read(path).ok()?;
    let _ = std::fs::remove_file(path);
    serde_json::from_slice(&raw).ok()
}

/// "Windows 10.0.22631 (x86_64)" / "macOS 15.2 (aarch64)".
pub fn os_version() -> String {
    static OS: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    OS.get_or_init(read_os_version).clone()
}

fn read_os_version() -> String {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        // "Microsoft Windows [Version 10.0.22631.4460]"
        let out = std::process::Command::new("cmd").args(["/c", "ver"]).creation_flags(0x0800_0000).output();
        let text = out.ok().map(|o| String::from_utf8_lossy(&o.stdout).into_owned()).unwrap_or_default();
        let version = text.split(['[', ']']).nth(1).unwrap_or("").replace("Version ", "");
        format!("Windows {} ({})", version.trim(), std::env::consts::ARCH)
    }
    #[cfg(target_os = "macos")]
    {
        let out = std::process::Command::new("/usr/bin/sw_vers").arg("-productVersion").output();
        let version = out.ok().map(|o| String::from_utf8_lossy(&o.stdout).into_owned()).unwrap_or_default();
        format!("macOS {} ({})", version.trim(), std::env::consts::ARCH)
    }
    #[cfg(not(any(windows, target_os = "macos")))]
    {
        format!("{} ({})", std::env::consts::OS, std::env::consts::ARCH)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn emails_are_scrubbed() {
        assert_eq!(scrub("signed in as a.b@gmail.com ok"), "signed in as <email> ok");
        assert_eq!(scrub("account (me@x.co) linked"), "account (<email>) linked");
        assert_eq!(scrub("price @ 5"), "price @ 5");
        assert_eq!(scrub("user@localhost"), "user@localhost");
        assert_eq!(scrub("no email here\nnext"), "no email here\nnext");
    }

    #[test]
    fn user_names_are_scrubbed() {
        let win = Some(r"C:\Users\Kim Lee");
        let u = |t: &str| scrub_users(t, win);
        // This user's own folder, also with a space at the end of the path.
        assert_eq!(u(r"open C:\Users\Kim Lee\AppData\x.json failed"), r"open C:\Users\<user>\AppData\x.json failed");
        assert_eq!(u(r"cwd C:\Users\Kim Lee not found"), r"cwd C:\Users\<user> not found");
        assert_eq!(u(r"c:\users\kim lee\a"), r"c:\users\<user>\a");
        assert_eq!(u("C:/Users/Kim Lee/a"), "C:/Users/<user>/a");
        // Anyone else's: with spaces, not Latin, a short name, doubled separators, a URL.
        assert_eq!(u(r"C:\Users\Mary Ann Lee\.cargo\registry"), r"C:\Users\<user>\.cargo\registry");
        assert_eq!(u(r"D:\Users\小明\桌面"), r"D:\Users\<user>\桌面");
        assert_eq!(u(r"C:\Users\ROBERT~1\AppData"), r"C:\Users\<user>\AppData");
        assert_eq!(u(r#""C:\\Users\\bob\\a""#), r#""C:\\Users\\<user>\\a""#);
        assert_eq!(u("file:///C:/Users/bob/x (/home/ann/y)"), "file:///C:/Users/<user>/x (/home/<user>/y)");
        assert_eq!(u(r"C:\Users\bob failed: C:\Users\ann\x"), r"C:\Users\<user> failed: C:\Users\<user>\x");
        assert_eq!(u("(/Users/bob) and '/Users/ann'"), "(/Users/<user>) and '/Users/<user>'");
        // A name that only starts like this user's.
        assert_eq!(scrub_users("/Users/bobby/x /Users/bob", Some("/Users/bob")), "/Users/<user>/x /Users/<user>");
        // Everything else stays, and doing it twice changes nothing.
        for t in [r"C:\Program Files\DW Bar\a", "/opt/homebrew/bin", "/api/users.json", "users / home", "50/50", "", "/Users/", "C:\\"] {
            assert_eq!(u(t), t);
        }
        let once = u(r"C:\Users\Kim Lee\a and /Users/bob");
        assert_eq!(u(&once), once);
        assert_eq!(scrub_users("/Users/bob/x", None), "/Users/<user>/x");
        // Together with the emails.
        assert_eq!(scrub(r"a@b.co at C:\Users\bob\x"), r"<email> at C:\Users\<user>\x");
    }

    #[test]
    fn a_no_lasts_for_the_day() {
        let r = Refused::default();
        let day = 20_000 * 86_400_000;
        assert!(!r.has("sync|sync.upload", day));
        r.add("sync|sync.upload", day);
        assert!(r.has("sync|sync.upload", day + 5));
        assert!(!r.has("crash|panic.1", day + 5));
        assert!(!r.has("sync|sync.upload", day + 86_400_000));
    }

    #[test]
    fn an_old_crash_file_is_scrubbed_when_sent() {
        let ctx = Context { platform: "windows", device: "0123456789abcdef", version: "2.1.0", os: "Windows 11", lang: "en" };
        let mut p = Problem::new("crash", "panic.1", "", r"[app] C:\Users\bob\x".into());
        p.message = r"boom (C:\Users\bob\.cargo\a.rs:1)".into();
        let v: serde_json::Value = serde_json::from_slice(&payload(&ctx, &p, "", "")).unwrap();
        assert_eq!(v["message"], r"boom (C:\Users\<user>\.cargo\a.rs:1)");
        assert_eq!(v["log"], r"[app] C:\Users\<user>\x");
    }

    #[test]
    fn limits_per_day() {
        let l = Limiter::new(PROMPTS_PER_DAY);
        let day = 20_000 * 86_400_000;
        assert!(l.allow("sync|sync.upload", day));
        assert!(l.allow("sync|sync.upload", day + 1));
        assert!(!l.allow("sync|sync.upload", day + 2));
        assert!(l.allow("crash|panic.1", day + 3));
        assert!(l.allow("sync|sync.upload", day + 86_400_000));
    }

    #[test]
    fn codes() {
        assert_eq!(code_from("sync", "upload: http 500"), "sync.upload");
        assert_eq!(code_from("sync", ""), "sync");
        assert_eq!(clean_code("Sign In/Apple Error"), "sign-in-apple-error");
        assert_eq!(clean_code("..."), "unknown");
        assert_eq!(panic_code("src/a.rs:10"), panic_code("src/a.rs:10"));
        assert_ne!(panic_code("src/a.rs:10"), panic_code("src/a.rs:11"));
        assert_eq!(panic_code("x").len(), 14);
    }

    #[test]
    fn payload_shape() {
        let ctx = Context { platform: "macos", device: "0123456789ABCDEF", version: "2.0.1", os: "macOS 15", lang: "zh-TW" };
        let p = Problem::new("sync", "sync.upload", "failed for a@b.com", "line x@y.org\nline 2".into());
        assert_eq!(p.message, "failed for <email>");
        let v: serde_json::Value = serde_json::from_slice(&payload(&ctx, &p, "  it broke ", "")).unwrap();
        assert_eq!(v["platform"], "macos");
        assert_eq!(v["device"], "0123456789abcdef");
        assert_eq!(v["description"], "it broke");
        assert_eq!(v["log"], "line <email>\nline 2");
        assert_eq!(v["email"], "");
        let bad = Context { device: "short", ..ctx };
        let v: serde_json::Value = serde_json::from_slice(&payload(&bad, &p, "", "me@x.com")).unwrap();
        assert_eq!(v["device"], "0000000000000000");
        assert_eq!(v["email"], "me@x.com");
    }

    #[test]
    fn crash_file_round_trip() {
        let dir = std::env::temp_dir().join(format!("dwbar-crash-{}", std::process::id()));
        let path = dir.join("crash.json");
        write_crash(&path, "boom", "src/main.rs:1");
        let p = take_crash(&path).unwrap();
        assert_eq!(p.kind, "crash");
        assert!(p.code.starts_with("panic."));
        assert!(p.message.contains("boom"));
        assert!(take_crash(&path).is_none(), "read once");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
