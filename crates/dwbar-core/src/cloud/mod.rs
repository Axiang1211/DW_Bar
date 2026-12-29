//! DW Bar account sync (2.0.1): sign in with Google / Apple, upload this computer's usage,
//! battery and Bluetooth batteries, and read the other devices of the same account.
//! The contract with the Worker is `dw-bar-2.0.1-plan/api.md`.
//!
//! Everything here is plain Rust (no webview, no async), so it is unit-tested on any OS;
//! `src-tauri/src/cloud.rs` only does the HTTP calls and the windows.
//!
//! * [`auth`]     – sign-in URL, the loopback redirect listener, tokens on disk
//! * [`api`]      – response bodies and error classification
//! * [`snapshot`] – snapshot v2 (what is uploaded) and when an upload is due
//! * [`merge`]    – `/api/state` → other devices and the AIs only they report
pub mod api;
pub mod auth;
pub mod merge;
pub mod snapshot;

use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};

/// The DW Bar website's Worker.
pub const BASE: &str = "https://dwbar.app.dreamsworld.top";

/// `n` random bytes from the OS, as lower-case hex.
pub fn random_hex(n: usize) -> String {
    let mut b = vec![0u8; n];
    if getrandom::getrandom(&mut b).is_err() {
        // No OS randomness (never seen in practice): fall back to time + process id, hashed.
        let seed = format!("{:?}{}{:?}", std::time::SystemTime::now(), std::process::id(), std::thread::current().id());
        let h = Sha256::digest(seed.as_bytes());
        for (i, x) in b.iter_mut().enumerate() {
            *x = h[i % h.len()];
        }
    }
    b.iter().map(|x| format!("{x:02x}")).collect()
}

/// SHA-256 of `text`, lower-case hex.
pub fn sha256_hex(text: &str) -> String {
    Sha256::digest(text.as_bytes()).iter().map(|x| format!("{x:02x}")).collect()
}

/// What the server knows this computer as.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Identity {
    /// 32 lower-case hex characters, made once and kept in `device-id`.
    pub id: String,
    pub name: String,
    /// "windows" | "macos".
    pub os: &'static str,
}

impl Identity {
    pub fn load() -> Self {
        Self::load_in(&crate::data_dir())
    }

    pub fn load_in(dir: &Path) -> Self {
        Identity { id: device_id_in(dir), name: device_name(), os: os() }
    }

    /// The `device` object of `/api/auth/exchange`.
    pub fn json(&self) -> serde_json::Value {
        serde_json::json!({ "id": self.id, "name": self.name, "os": self.os, "kind": "computer" })
    }

    /// The 16 hex characters error reports identify this device by.
    pub fn report_id(&self) -> String {
        self.id.chars().take(16).collect()
    }
}

/// "windows" or "macos" (what the server accepts for a computer).
pub fn os() -> &'static str {
    if cfg!(target_os = "macos") {
        "macos"
    } else {
        "windows"
    }
}

fn device_id_path(dir: &Path) -> PathBuf {
    dir.join("device-id")
}

fn valid_device_id(s: &str) -> bool {
    s.len() == 32 && s.chars().all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase())
}

/// This computer's persistent random id (created on first use).
pub fn device_id_in(dir: &Path) -> String {
    let path = device_id_path(dir);
    if let Ok(text) = std::fs::read_to_string(&path) {
        let id = text.trim();
        if valid_device_id(id) {
            return id.to_string();
        }
    }
    let id = random_hex(16);
    let _ = std::fs::create_dir_all(dir);
    if let Err(e) = std::fs::write(&path, &id) {
        crate::log::write("cloud", &format!("could not save the device id: {e}"));
    }
    id
}

/// This computer's name, shown in the device list of the other apps.
pub fn device_name() -> String {
    static NAME: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    NAME.get_or_init(read_device_name).clone()
}

fn read_device_name() -> String {
    #[cfg(target_os = "macos")]
    {
        if let Ok(out) = std::process::Command::new("/usr/sbin/scutil").args(["--get", "ComputerName"]).output() {
            let n = String::from_utf8_lossy(&out.stdout).trim().to_string();
            if !n.is_empty() {
                return n.chars().take(64).collect();
            }
        }
    }
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .map(|n| n.chars().take(64).collect())
        .unwrap_or_else(|_| "Computer".into())
}

/// Open `url` in the default browser. Only `https://` addresses are opened.
pub fn open_url(url: &str) -> bool {
    if !url.starts_with("https://") {
        return false;
    }
    #[cfg(windows)]
    {
        shell_open(url)
    }
    #[cfg(target_os = "macos")]
    {
        if let Some(open) = crate::OPEN_URL.get() {
            return open(url);
        }
        std::process::Command::new("/usr/bin/open").arg(url).spawn().is_ok()
    }
    #[cfg(not(any(windows, target_os = "macos")))]
    {
        std::process::Command::new("xdg-open").arg(url).spawn().is_ok()
    }
}

/// ShellExecuteW "open": the default browser, without a console window or `cmd` quoting.
#[cfg(any(windows, feature = "lint-win"))]
#[cfg_attr(not(windows), allow(dead_code))]
fn shell_open(url: &str) -> bool {
    use windows_sys::Win32::UI::Shell::ShellExecuteW;
    use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;
    let wide = |s: &str| s.encode_utf16().chain(std::iter::once(0)).collect::<Vec<u16>>();
    let (verb, file) = (wide("open"), wide(url));
    // Returns a value greater than 32 on success.
    let r = unsafe {
        ShellExecuteW(std::ptr::null_mut(), verb.as_ptr(), file.as_ptr(), std::ptr::null(), std::ptr::null(), SW_SHOWNORMAL)
    };
    r as usize > 32
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn device_id_persists() {
        let dir = std::env::temp_dir().join(format!("dwbar-devid-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let a = device_id_in(&dir);
        assert!(valid_device_id(&a), "{a}");
        assert_eq!(device_id_in(&dir), a);
        // A damaged file is replaced.
        std::fs::write(dir.join("device-id"), "nope").unwrap();
        let b = device_id_in(&dir);
        assert!(valid_device_id(&b) && b != a);
        let id = Identity::load_in(&dir);
        assert_eq!(id.report_id().len(), 16);
        assert_eq!(id.json()["kind"], "computer");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn hashes_and_randomness() {
        assert_eq!(sha256_hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
        assert_eq!(random_hex(8).len(), 16);
        assert_ne!(random_hex(16), random_hex(16));
    }

    #[test]
    fn only_https_is_opened() {
        assert!(!open_url("file:///etc/passwd"));
        assert!(!open_url("javascript:alert(1)"));
    }
}
