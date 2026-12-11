//! iPhone widget sync: after each refresh, seal the usage (+ this computer's battery) with the
//! pairing key and upload it to the relay. Only changes are uploaded, plus a heartbeat every
//! 30 minutes so the phone can tell the computer is still on.
use crate::state::AppState;
use dwbar_core::{config::PhoneConfig, log, phone};
use serde::Serialize;
use std::sync::Mutex;
use std::time::Duration;
use tauri::{AppHandle, Manager};

const HEARTBEAT_SECS: i64 = 30 * 60;

/// Shown on the settings page.
#[derive(Clone, Debug, Default, Serialize)]
pub struct Status {
    /// Unix seconds of the last successful upload.
    pub uploaded: Option<i64>,
    pub error: Option<String>,
}

/// Fingerprint and time of the last upload.
static LAST: Mutex<Option<(String, i64)>> = Mutex::new(None);

fn client() -> Result<reqwest::Client, String> {
    if rustls::crypto::CryptoProvider::get_default().is_none() {
        let _ = rustls::crypto::ring::default_provider().install_default();
    }
    reqwest::Client::builder()
        .user_agent(concat!("DWBar/", env!("CARGO_PKG_VERSION")))
        .timeout(Duration::from_secs(20))
        .build()
        .map_err(|e| e.to_string())
}

fn url(p: &PhoneConfig) -> String {
    format!("{}/{}", phone::RELAY, p.id)
}

fn set_status(app: &AppHandle, status: Status) {
    app.state::<AppState>().inner.lock().unwrap().phone = status;
    crate::broadcast(app);
}

/// Called by the quota thread after every refresh.
pub fn after_refresh(app: &AppHandle) {
    let (cfg, snapshot) = {
        let state = app.state::<AppState>();
        let s = state.inner.lock().unwrap();
        let cfg = s.config.phone.clone();
        if !cfg.enabled || cfg.id.is_empty() || cfg.key.is_empty() {
            return;
        }
        let snap = phone::snapshot(&s.quotas, s.battery, &phone::device_name(), std::env::consts::OS, dwbar_core::now());
        (cfg, snap)
    };
    let print = phone::fingerprint(&snapshot);
    let now = dwbar_core::now();
    if let Some((last, at)) = LAST.lock().unwrap().as_ref() {
        if *last == print && now - at < HEARTBEAT_SECS {
            return;
        }
    }
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        match upload(&cfg, &snapshot).await {
            Ok(()) => {
                *LAST.lock().unwrap() = Some((print, now));
                set_status(&app, Status { uploaded: Some(now), error: None });
            }
            Err(e) => {
                log::write("phone", &format!("upload failed: {e}"));
                let uploaded = app.state::<AppState>().inner.lock().unwrap().phone.uploaded;
                set_status(&app, Status { uploaded, error: Some(e) });
            }
        }
    });
}

async fn upload(cfg: &PhoneConfig, snapshot: &serde_json::Value) -> Result<(), String> {
    let body = phone::seal(&cfg.key, snapshot.to_string().as_bytes())?;
    let r = client()?
        .put(url(cfg))
        .bearer_auth(&cfg.write)
        .header("Content-Type", "text/plain")
        .body(body)
        .send()
        .await
        .map_err(|e| format!("連不到同步伺服器（{}）", e.without_url()))?;
    match r.status().as_u16() {
        200..=299 => Ok(()),
        403 => Err("配對已失效，請重新產生配對".into()),
        code => Err(format!("同步伺服器回應 {code}")),
    }
}

/// Remove this computer's box from the relay (on unpair / new pairing).
pub async fn forget(cfg: &PhoneConfig) {
    if cfg.id.is_empty() || cfg.write.is_empty() {
        return;
    }
    let Ok(c) = client() else { return };
    if let Err(e) = c.delete(url(cfg)).bearer_auth(&cfg.write).send().await {
        log::write("phone", &format!("forget failed: {}", e.without_url()));
    }
}

/// Forget the next upload's fingerprint so it goes out right away.
pub fn reset() {
    *LAST.lock().unwrap() = None;
}
