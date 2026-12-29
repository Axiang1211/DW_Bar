//! The Mac App Store version: the App Store updates it, so none of `updates.rs` is built in.
use serde::Serialize;
use std::sync::Mutex;
use tauri::AppHandle;

#[derive(Clone, Debug, Default, Serialize)]
pub struct Status {
    pub state: &'static str,
    pub version: Option<String>,
    pub error: Option<String>,
}

/// Never holds anything.
#[derive(Default)]
pub struct Pending(pub Mutex<Option<((), Vec<u8>)>>);

pub fn supported() -> bool {
    false
}

pub async fn check(_app: &AppHandle, _install_now: bool) {}

pub fn install(_app: &AppHandle, _update: (), _bytes: Vec<u8>) {}

pub fn start(_app: &AppHandle) {}
