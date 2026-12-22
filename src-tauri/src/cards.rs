//! 桌面浮動小卡 (2.0.3): a widget placed on the desktop. One borderless, transparent window per
//! card (`card-<id>`, page `card.html?id=<id>`), kept below normal windows, not in the taskbar.
//! Where it sits, its size, lock and opacity are `config.cards` (this computer only).
use crate::state::AppState;
use dwbar_core::{config::CardConfig, log};
use std::{
    collections::{HashMap, HashSet},
    sync::{
        atomic::{AtomicU64, Ordering},
        LazyLock, Mutex,
    },
    time::Duration,
};
use tauri::{AppHandle, Manager, WebviewUrl, WebviewWindowBuilder};

pub const PREFIX: &str = "card-";

/// Cards being built right now (a second sync must not build the same window twice).
static CREATING: LazyLock<Mutex<HashSet<String>>> = LazyLock::new(|| Mutex::new(HashSet::new()));
/// Moves waiting to be saved (a drag sends many): id → (x, y, sequence).
static MOVES: LazyLock<Mutex<HashMap<String, (i32, i32, u64)>>> = LazyLock::new(|| Mutex::new(HashMap::new()));
static MOVE_SEQ: AtomicU64 = AtomicU64::new(0);

fn label(id: &str) -> String {
    format!("{PREFIX}{id}")
}

/// A 組合看板 card: 80 px squares, 8 px apart, around the grid 20 px sides and a 64 px header +
/// padding (same as `baseSize` in src/card.js).
pub fn board_size(w: &dwbar_core::widgets::Widget) -> (u32, u32) {
    let cols = w.extra.get("cols").and_then(|c| c.as_f64()).map_or(4, |c| (c.round() as i64).clamp(2, 6) as u32);
    let rows = (dwbar_core::widgets::board_layout(w).1 as u32).clamp(1, 8);
    (40 + cols * 80 + (cols - 1) * 8, 64 + rows * 80 + (rows - 1) * 8)
}

/// A new card's size for this kind of widget (logical px).
fn default_size(kind: &str, zones: usize) -> (u32, u32) {
    match kind {
        "countdown" => (300, 168),
        "mix" => (300, 250),
        "code" => (280, 330),
        "clock" => (300, 64 + 46 * zones.clamp(1, 4) as u32),
        "pomodoro" => (260, 200),
        "progress" => (260, 190),
        _ => (280, 180),
    }
}

/// Open the windows of the cards whose widget exists, close the others. Cards of deleted widgets
/// (a tombstone) are dropped from the settings. Safe to call from any thread.
pub fn sync(app: &AppHandle) {
    let (cards, keep, dropped) = {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        let before = s.config.cards.len();
        let doc = s.widgets.clone();
        s.config.cards.retain(|c| !doc.is_deleted(&c.id));
        let dropped = s.config.cards.len() != before;
        let keep: HashSet<String> = s
            .config
            .cards
            .iter()
            .filter(|c| doc.widget(&c.id).is_some_and(|w| dwbar_core::widgets::KINDS.contains(&w.kind.as_str())))
            .map(|c| label(&c.id))
            .collect();
        (s.config.cards.clone(), keep, dropped)
    };
    if dropped {
        save_config(app);
    }
    for (name, win) in app.webview_windows() {
        if name.starts_with(PREFIX) && !keep.contains(&name) {
            let _ = win.close();
        }
    }
    for card in cards {
        let name = label(&card.id);
        if keep.contains(&name) && app.get_webview_window(&name).is_none() {
            create(app, card);
        }
    }
}

fn save_config(app: &AppHandle) {
    let config = app.state::<AppState>().inner.lock().unwrap().config.clone();
    if let Err(e) = config.save() {
        log::write("cards", &format!("could not save the settings: {e}"));
    }
}

/// Build one card window, off the UI thread (see `off_ui_thread` in main.rs).
fn create(app: &AppHandle, card: CardConfig) {
    let name = label(&card.id);
    if !CREATING.lock().unwrap().insert(name.clone()) {
        return;
    }
    let app = app.clone();
    crate::off_ui_thread(move || {
        let url = WebviewUrl::App(format!("card.html?id={}", card.id).into());
        let built = WebviewWindowBuilder::new(&app, &name, url)
            .title("DW Bar")
            .decorations(false)
            .transparent(true)
            .shadow(false)
            .skip_taskbar(true)
            .resizable(false)
            .focused(false)
            .always_on_bottom(true)
            .visible_on_all_workspaces(cfg!(target_os = "macos"))
            .accept_first_mouse(true)
            .inner_size(card.w as f64, card.h as f64)
            .position(card.x as f64, card.y as f64)
            .build();
        if let Err(e) = built {
            crate::report::error("cards", "app.window", &format!("card window failed: {e}"));
        }
        CREATING.lock().unwrap().remove(&name);
    });
}

/// Where a new card goes: the top right of the main screen's work area, each next one lower.
fn default_spot(app: &AppHandle, w: u32, n: usize) -> (i32, i32) {
    let mon = app.primary_monitor().ok().flatten();
    let (right, top) = match mon {
        Some(m) => {
            let scale = m.scale_factor().max(0.5);
            let wa = m.work_area();
            (
                ((wa.position.x as f64 + wa.size.width as f64) / scale) as i32,
                (wa.position.y as f64 / scale) as i32,
            )
        }
        None => (1600, 0),
    };
    (right - w as i32 - 28, top + 28 + (n as i32 % 8) * 36)
}

/// 放到桌面 (`on`) / 從桌面移除.
#[tauri::command]
pub async fn card_set(app: AppHandle, id: String, on: bool) -> Result<(), String> {
    let spot = {
        let state = app.state::<AppState>();
        let s = state.inner.lock().unwrap();
        let w = s.widgets.widget(&id).cloned();
        match (on, w) {
            (true, None) => return Err("no_widget".into()),
            (true, Some(w)) if !s.config.cards.iter().any(|c| c.id == id) => {
                let zones = w.extra.get("zones").and_then(|z| z.as_array()).map_or(1, Vec::len);
                let size = if w.kind == "board" { board_size(&w) } else { default_size(&w.kind, zones) };
                Some((size, s.config.cards.len()))
            }
            _ => None,
        }
    };
    let spot = spot.map(|((w, h), n)| (w, h, default_spot(&app, w, n)));
    {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        if on {
            if let Some((w, h, (x, y))) = spot {
                s.config.cards.push(CardConfig { id: id.clone(), x, y, w, h, ..Default::default() });
                s.config.clamp();
            }
        } else {
            s.config.cards.retain(|c| c.id != id);
        }
    }
    save_config(&app);
    sync(&app);
    crate::broadcast(&app);
    Ok(())
}

/// The card's own buttons: 鎖定, 透明度, 大小.
#[tauri::command]
pub async fn card_update(app: AppHandle, id: String, locked: Option<bool>, opacity: Option<u8>, w: Option<u32>, h: Option<u32>) {
    let size = {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        let Some(c) = s.config.cards.iter_mut().find(|c| c.id == id) else { return };
        if let Some(v) = locked {
            c.locked = v;
        }
        if let Some(v) = opacity {
            c.opacity = v;
        }
        let resized = w.is_some() || h.is_some();
        if let Some(v) = w {
            c.w = v;
        }
        if let Some(v) = h {
            c.h = v;
        }
        s.config.clamp();
        let c = s.config.cards.iter().find(|c| c.id == id).cloned();
        c.filter(|_| resized).map(|c| (c.w, c.h))
    };
    if let (Some((w, h)), Some(win)) = (size, app.get_webview_window(&label(&id))) {
        let _ = app.run_on_main_thread(move || {
            let _ = win.set_size(tauri::LogicalSize::new(w as f64, h as f64));
        });
    }
    save_config(&app);
    crate::broadcast(&app);
}

/// A card window moved (dragged): save where, once the drag has settled.
pub fn moved(window: &tauri::Window, pos: tauri::PhysicalPosition<i32>) {
    let Some(id) = window.label().strip_prefix(PREFIX).map(str::to_owned) else { return };
    let scale = window.scale_factor().unwrap_or(1.0).max(0.5);
    let (x, y) = ((pos.x as f64 / scale).round() as i32, (pos.y as f64 / scale).round() as i32);
    let seq = MOVE_SEQ.fetch_add(1, Ordering::SeqCst) + 1;
    MOVES.lock().unwrap().insert(id.clone(), (x, y, seq));
    let app = window.app_handle().clone();
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(700));
        let latest = MOVES.lock().unwrap().get(&id).copied();
        let Some((x, y, _)) = latest.filter(|m| m.2 == seq) else { return };
        MOVES.lock().unwrap().remove(&id);
        let changed = {
            let state = app.state::<AppState>();
            let mut st = state.inner.lock().unwrap();
            match st.config.cards.iter_mut().find(|c| c.id == id) {
                Some(c) if (c.x, c.y) != (x, y) => {
                    c.x = x;
                    c.y = y;
                    true
                }
                _ => false,
            }
        };
        if changed {
            save_config(&app);
        }
    });
}
