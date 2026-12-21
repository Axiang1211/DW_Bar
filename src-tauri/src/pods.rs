//! AirPods pop-up (2.0.4, Windows): when AirPods connect, a card slides up above the taskbar
//! with the pair, the case and their batteries, drawn for the exact model.
//!
//! * A thread looks at the connected Bluetooth devices every few seconds. A pair of AirPods
//!   that wasn't there before (not at start-up, not again within two minutes) opens the card.
//! * The levels come from the earbuds' own Bluetooth broadcast ([`dwbar_core::pods`]); when
//!   none is heard, the one level Windows knows is shown.
//! * Beats and other headphones: no pop-up, they just connect.
//! * 設定 → 一般 has the switch and a 預覽 button (a demo with sample levels).
use dwbar_core::{devices::Device, log, pods};
use serde::Serialize;
use std::sync::Mutex;
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, Manager, WebviewUrl, WebviewWindowBuilder};

use crate::state::AppState;

pub const LABEL: &str = "pods";

/// What the card shows. Levels are 0..=100 or none (not reported).
#[derive(Clone, Debug, Default, Serialize)]
pub struct Popup {
    /// The name Windows shows ("阿翔的 AirPods Pro").
    pub name: String,
    /// [`pods::Model::key`] ("pro2", …), "unknown" when it can't be told.
    pub model: String,
    pub left: Option<u8>,
    pub right: Option<u8>,
    pub case: Option<u8>,
    pub left_charging: bool,
    pub right_charging: bool,
    pub case_charging: bool,
    /// The single level Windows reports, for when no broadcast was heard.
    pub single: Option<u8>,
    /// From the settings' 預覽 button.
    pub demo: bool,
    /// Bumped on every new card, so the page restarts its animation.
    pub seq: u64,
}

/// The card waiting for the page (it may still be loading when the card is opened).
static CURRENT: Mutex<Option<Popup>> = Mutex::new(None);
static SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

fn model_key(m: pods::Model) -> String {
    m.key().to_string()
}

fn enabled(app: &AppHandle) -> bool {
    app.state::<AppState>().inner.lock().unwrap().config.pods_popup
}

/// Start the watch (Windows only; elsewhere the OS has its own).
pub fn start(app: &AppHandle) {
    #[cfg(not(windows))]
    let _ = app;
    #[cfg(windows)]
    {
        let app = app.clone();
        std::thread::Builder::new()
            .name("dwbar-pods".into())
            .spawn(move || watch(app))
            .ok();
    }
}

#[cfg_attr(not(windows), allow(dead_code))]
fn watch(app: AppHandle) {
    let mut present: Vec<String> = Vec::new();
    let mut shown: Vec<(String, Instant)> = Vec::new();
    let mut first = true;
    loop {
        std::thread::sleep(Duration::from_secs(if first { 2 } else { 4 }));
        if app.state::<AppState>().inner.lock().unwrap().quitting {
            break;
        }
        if !enabled(&app) {
            present.clear();
            first = true; // turning it back on must not pop up for pods already connected
            continue;
        }
        let pods_now: Vec<Device> =
            dwbar_core::devices::read().into_iter().filter(|d| pods::is_pods_name(&d.name)).collect();
        shown.retain(|(_, t)| t.elapsed() < Duration::from_secs(120));
        for d in &pods_now {
            let new = !present.contains(&d.id);
            let recent = shown.iter().any(|(id, _)| id == &d.id);
            if new && !first && !recent {
                shown.push((d.id.clone(), Instant::now()));
                log::write("pods", &format!("connected: {}", d.name));
                let (app, d) = (app.clone(), d.clone());
                std::thread::spawn(move || announce(&app, &d));
            }
        }
        present = pods_now.into_iter().map(|d| d.id).collect();
        first = false;
    }
}

/// Listen for the broadcast a moment, show the card, then keep listening a few seconds more
/// and refresh it if the broadcast brings better numbers.
fn announce(app: &AppHandle, d: &Device) {
    let hint = pods::model_for_name(&d.name);
    let mut card = Popup {
        name: d.name.clone(),
        model: model_key(hint),
        single: Some(d.percent),
        ..Default::default()
    };
    let apply = |card: &mut Popup, heard: &[pods::PodsStatus]| -> bool {
        let Some(s) = pods::best(heard, Some(hint)) else { return false };
        if let Some(m) = pods::model_for(s.product) {
            card.model = model_key(m);
        }
        card.left = s.left;
        card.right = s.right;
        card.case = s.case;
        card.left_charging = s.left_charging;
        card.right_charging = s.right_charging;
        card.case_charging = s.case_charging;
        true
    };
    apply(&mut card, &pods::scan(3));
    show(app, card.clone());
    if apply(&mut card, &pods::scan(5)) {
        update(app, card);
    }
}

/// Open the card (creating its window the first time).
pub fn show(app: &AppHandle, mut card: Popup) {
    card.seq = SEQ.fetch_add(1, std::sync::atomic::Ordering::SeqCst) + 1;
    *CURRENT.lock().unwrap() = Some(card.clone());
    if app.get_webview_window(LABEL).is_some() {
        let _ = app.emit_to(LABEL, "pods", card);
        return;
    }
    let app = app.clone();
    crate::off_ui_thread(move || {
        let built = WebviewWindowBuilder::new(&app, LABEL, WebviewUrl::App("pods.html".into()))
            .title("DW Bar")
            .decorations(false)
            .transparent(true)
            .shadow(false)
            .skip_taskbar(true)
            .resizable(false)
            .focused(false)
            .visible(false)
            .always_on_top(true)
            .visible_on_all_workspaces(cfg!(target_os = "macos"))
            .inner_size(480.0, 380.0)
            .build();
        match built {
            // The page asks for the card with `pods_get` once it has loaded.
            Ok(win) => {
                let _ = app.run_on_main_thread(move || crate::platform::prepare(&win));
            }
            Err(e) => crate::report::error("app", "app.window", &format!("pods window failed: {e}")),
        }
    });
}

/// Newer numbers for the card on screen (same card, no new animation).
fn update(app: &AppHandle, mut card: Popup) {
    let mut cur = CURRENT.lock().unwrap();
    let Some(old) = cur.as_ref() else { return };
    card.seq = old.seq;
    *cur = Some(card.clone());
    drop(cur);
    let _ = app.emit_to(LABEL, "pods-update", card);
}

/// The page loaded: the card to show, if any.
#[tauri::command]
pub fn pods_get() -> Option<Popup> {
    CURRENT.lock().unwrap().clone()
}

/// The page measured the card: place and show the window.
#[tauri::command]
pub async fn pods_show(app: AppHandle, width: f64, height: f64) {
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || crate::platform::show_pods(&app2, width, height));
}

/// The card slid away (timer or ×).
#[tauri::command]
pub async fn pods_hide(app: AppHandle) {
    *CURRENT.lock().unwrap() = None;
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || crate::platform::hide_pods(&app2));
}

/// 設定 → 預覽: one model's card with sample levels.
#[tauri::command]
pub async fn pods_preview(app: AppHandle, model: Option<String>) {
    let model = model.unwrap_or_else(|| "pro2".into());
    let card = Popup {
        // The page names a demo card after its model.
        name: String::new(),
        model,
        left: Some(80),
        right: Some(70),
        case: Some(50),
        case_charging: true,
        demo: true,
        ..Default::default()
    };
    show(&app, card);
}
