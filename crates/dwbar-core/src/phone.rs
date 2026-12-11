//! iPhone widget sync: what the phone sees, and how it is sealed before it leaves this computer.
//!
//! The usage snapshot is JSON, encrypted with AES-256-GCM (`nonce ‖ ciphertext ‖ tag`, the
//! layout CryptoKit's `AES.GCM.SealedBox(combined:)` reads) and uploaded as base64 to the
//! relay at `RELAY/<id>`. The key travels only in the pairing link / QR code.
use crate::battery::Battery;
use crate::config::PhoneConfig;
use crate::quota::{Period, Reading};
use aes_gcm::aead::{Aead, AeadCore, KeyInit, OsRng};
use aes_gcm::aead::rand_core::RngCore;
use aes_gcm::{Aes256Gcm, Key, Nonce};
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine;
use serde_json::{json, Value};

/// Where the sealed snapshots go (the DW Bar website's Worker).
pub const RELAY: &str = "https://dwbar.app.dreamsworld.top/api/sync";

fn random(n: usize) -> String {
    let mut b = vec![0u8; n];
    OsRng.fill_bytes(&mut b);
    URL_SAFE_NO_PAD.encode(b)
}

/// Fresh pairing: box id (16 bytes), encryption key (32 bytes), write secret (24 bytes).
pub fn new_pairing() -> PhoneConfig {
    PhoneConfig { enabled: true, id: random(16), key: random(32), write: random(24) }
}

/// `dwbar://pair?v=1&id=…&k=…&n=<computer name>`: what the QR code holds. No write secret.
pub fn pair_link(p: &PhoneConfig, device: &str) -> String {
    let name: String = device
        .chars()
        .filter(|c| c.is_alphanumeric() || *c == '-' || *c == '_')
        .take(40)
        .collect();
    format!("dwbar://pair?v=1&id={}&k={}&n={}", p.id, p.key, name)
}

/// This computer's name (shown in the phone app).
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
                return n;
            }
        }
    }
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .unwrap_or_else(|_| "Computer".into())
}

fn period(p: Period) -> &'static str {
    match p {
        Period::FiveHour => "five_hour",
        Period::Day => "day",
        Period::Week => "week",
        Period::Month => "month",
        Period::Other => "other",
    }
}

/// The plaintext the phone gets: shown AIs, their windows, and the battery.
pub fn snapshot(readings: &[Reading], battery: Option<Battery>, device: &str, os: &str, now: i64) -> Value {
    let agents: Vec<Value> = readings
        .iter()
        .filter(|r| r.installed)
        .map(|r| {
            json!({
                "agent": r.agent,
                "name": r.name,
                "ok": r.ok,
                "plan": r.plan,
                "notice": r.notice,
                "updated": r.updated,
                "windows": r.windows.iter().map(|w| json!({
                    "period": period(w.period),
                    "label": w.label,
                    "used": (w.used_percent * 10.0).round() / 10.0,
                    "resets_at": w.resets_at,
                })).collect::<Vec<_>>(),
            })
        })
        .collect();
    json!({
        "v": 1,
        "at": now,
        "device": { "name": device, "os": os },
        "battery": battery,
        "agents": agents,
    })
}

/// What changed enough to be worth an upload (whole percents, resets, battery).
pub fn fingerprint(snapshot: &Value) -> String {
    let mut parts = Vec::new();
    for a in snapshot["agents"].as_array().into_iter().flatten() {
        parts.push(format!("{}:{}", a["agent"].as_str().unwrap_or(""), a["ok"]));
        for w in a["windows"].as_array().into_iter().flatten() {
            parts.push(format!(
                "{}={:.0}@{}",
                w["period"].as_str().unwrap_or(""),
                w["used"].as_f64().unwrap_or(0.0),
                w["resets_at"].as_i64().unwrap_or(0) / 60
            ));
        }
    }
    parts.push(format!("bat={}", snapshot["battery"]));
    parts.join(",")
}

/// Encrypt `plain` with the base64url key: base64(nonce ‖ ciphertext ‖ tag).
pub fn seal(key_b64: &str, plain: &[u8]) -> Result<String, String> {
    let key = URL_SAFE_NO_PAD.decode(key_b64).map_err(|_| "bad key".to_string())?;
    if key.len() != 32 {
        return Err("bad key".into());
    }
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(&key));
    let nonce = Aes256Gcm::generate_nonce(&mut OsRng);
    let ct = cipher.encrypt(&nonce, plain).map_err(|_| "encrypt failed".to_string())?;
    let mut out = nonce.to_vec();
    out.extend_from_slice(&ct);
    Ok(STANDARD.encode(out))
}

/// The reverse of [`seal`] (tests, and a check that a pairing still decrypts).
pub fn open(key_b64: &str, sealed: &str) -> Result<Vec<u8>, String> {
    let key = URL_SAFE_NO_PAD.decode(key_b64).map_err(|_| "bad key".to_string())?;
    let raw = STANDARD.decode(sealed.trim()).map_err(|_| "bad data".to_string())?;
    if key.len() != 32 || raw.len() < 28 {
        return Err("bad data".into());
    }
    let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(&key));
    cipher.decrypt(Nonce::from_slice(&raw[..12]), &raw[12..]).map_err(|_| "decrypt failed".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::quota::Window;

    #[test]
    fn pairing_values() {
        let p = new_pairing();
        assert_eq!(p.id.len(), 22);
        assert_eq!(p.key.len(), 43);
        assert_eq!(p.write.len(), 32);
        assert_ne!(p.id, new_pairing().id);
        let link = pair_link(&p, "acer-laptop 2N0P");
        assert!(link.starts_with("dwbar://pair?v=1&id="));
        assert!(link.ends_with("&n=acer-laptop2N0P"));
        assert!(!link.contains(&p.write));
    }

    #[test]
    fn seal_round_trip() {
        let p = new_pairing();
        let sealed = seal(&p.key, b"{\"v\":1}").unwrap();
        assert_eq!(open(&p.key, &sealed).unwrap(), b"{\"v\":1}");
        assert!(open(&new_pairing().key, &sealed).is_err());
        assert_ne!(sealed, seal(&p.key, b"{\"v\":1}").unwrap(), "fresh nonce each time");
    }

    #[test]
    fn snapshot_shape() {
        let mut r = Reading::empty("claude", "Claude");
        r.installed = true;
        r.ok = true;
        r.windows.push(Window { period: Period::FiveHour, label: "5 小時".into(), used_percent: 12.345, resets_at: Some(100) });
        let mut hidden = Reading::empty("cursor", "Cursor");
        hidden.installed = false;
        let s = snapshot(&[r, hidden], Some(Battery { percent: 60, charging: true }), "PC", "windows", 5);
        assert_eq!(s["agents"].as_array().unwrap().len(), 1);
        assert_eq!(s["agents"][0]["windows"][0]["period"], "five_hour");
        assert_eq!(s["agents"][0]["windows"][0]["used"], 12.3);
        assert_eq!(s["battery"]["percent"], 60);
        let f = fingerprint(&s);
        assert!(f.contains("five_hour=12@1") && f.contains("bat="));
    }
}
