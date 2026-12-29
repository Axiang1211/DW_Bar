// No console window in release builds.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod accounts;
mod cards;
mod cloud;
mod i18n;
mod link;
#[cfg(target_os = "macos")]
mod mac;
mod platform;
mod pods;
mod report;
#[cfg(all(target_os = "macos", feature = "appstore"))]
mod sandbox;
mod state;
#[cfg_attr(not(feature = "updater"), path = "updates_off.rs")]
mod updates;
mod widgets;

use dwbar_core::{config::Config, log};
use state::{AppState, Snapshot};
use std::{sync::mpsc, time::Duration};
use tauri::{
    menu::{Menu, MenuItem, PredefinedMenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    AppHandle, Emitter, Manager, RunEvent, WebviewUrl, WebviewWindowBuilder, WindowEvent,
};
#[cfg(not(feature = "appstore"))]
use tauri_plugin_autostart::MacosLauncher;
#[cfg(not(any(windows, feature = "lint-win", feature = "appstore")))]
use tauri_plugin_autostart::ManagerExt;

pub const CAPSULE: &str = "capsule";
pub const SETTINGS: &str = "settings";
pub const TIP: &str = "tip";
pub const PANEL: &str = "panel";

// ───────────────────────── windows ─────────────────────────

/// On Windows, building a window on the UI thread from inside a command or an event
/// handler deadlocks the event loop (the window appears but stays blank). Every window
/// is therefore built on a short-lived worker thread.
pub fn off_ui_thread(f: impl FnOnce() + Send + 'static) {
    std::thread::spawn(f);
}

static CREATING_CAPSULE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

fn create_capsule(app: &AppHandle) {
    use std::sync::atomic::Ordering;
    if app.get_webview_window(CAPSULE).is_some() || CREATING_CAPSULE.swap(true, Ordering::SeqCst) {
        return;
    }
    let app = app.clone();
    off_ui_thread(move || {
        build_capsule(&app);
        CREATING_CAPSULE.store(false, Ordering::SeqCst);
    });
}

fn build_capsule(app: &AppHandle) {
    let width = app.state::<AppState>().inner.lock().unwrap().capsule_width;
    let built = WebviewWindowBuilder::new(app, CAPSULE, WebviewUrl::App("index.html".into()))
        .title("DW Bar")
        .decorations(false)
        .transparent(true)
        .shadow(false)
        .skip_taskbar(true)
        .resizable(false)
        .focused(false)
        .visible(false)
        .inner_size(width, 40.0)
        .always_on_top(cfg!(not(windows)))
        .visible_on_all_workspaces(cfg!(target_os = "macos"))
        // macOS: a click on the inactive (accessory-app) capsule reaches the page at once.
        .accept_first_mouse(true)
        .build();
    match built {
        Ok(win) => {
            let app2 = app.clone();
            let _ = app.run_on_main_thread(move || {
                platform::prepare(&win);
                platform::apply(&app2);
            });
            log::write("app", "capsule window created");
        }
        Err(e) => report::error("app", "app.window", &format!("capsule window failed: {e}")),
    }
}

/// The hover usage card: one hidden, click-through, top-most window reused for every ring.
fn create_tip(app: &AppHandle) {
    let app = app.clone();
    off_ui_thread(move || {
        let built = WebviewWindowBuilder::new(&app, TIP, WebviewUrl::App("tip.html".into()))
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
            .inner_size(272.0, 180.0)
            .build();
        match built {
            Ok(win) => {
                let _ = win.set_ignore_cursor_events(true);
                let _ = app.run_on_main_thread(move || platform::prepare(&win));
                apply_backdrop(&app);
            }
            Err(e) => report::error("app", "app.window", &format!("tip window failed: {e}")),
        }
    });
}

/// The usage panel that opens when a ring is clicked (the prototype's flyout).
fn create_panel(app: &AppHandle) {
    let app = app.clone();
    off_ui_thread(move || {
        let built = WebviewWindowBuilder::new(&app, PANEL, WebviewUrl::App("panel.html".into()))
            .title("DW Bar")
            .decorations(false)
            .transparent(true)
            .shadow(false)
            .skip_taskbar(true)
            .resizable(false)
            .visible(false)
            .always_on_top(true)
            .visible_on_all_workspaces(cfg!(target_os = "macos"))
            .accept_first_mouse(true)
            .inner_size(400.0, 520.0)
            .build();
        match built {
            Ok(_) => apply_backdrop(&app),
            Err(e) => report::error("app", "app.window", &format!("panel window failed: {e}")),
        }
    });
}

/// Desktop blur behind the panel and hover card, per the chosen background material.
fn apply_backdrop(app: &AppHandle) {
    let backdrop = app.state::<AppState>().inner.lock().unwrap().config.material.backdrop();
    for label in [TIP, PANEL] {
        if let Some(win) = app.get_webview_window(label) {
            let _ = app.run_on_main_thread(move || platform::set_backdrop(&win, backdrop));
        }
    }
}

static CREATING_SETTINGS: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

fn open_settings(app: &AppHandle, page: Option<&str>) {
    use std::sync::atomic::Ordering;
    if let Some(win) = app.get_webview_window(SETTINGS) {
        let _ = win.unminimize();
        let _ = win.show();
        let _ = win.set_focus();
        if let Some(page) = page {
            let _ = win.emit("goto", page);
        }
        return;
    }
    // A second click (or a second launch) while the window is still being built would
    // try to build it again and fail with "window already exists".
    if CREATING_SETTINGS.swap(true, Ordering::SeqCst) {
        return;
    }
    let url = match page {
        Some(p) => format!("settings.html#{p}"),
        None => "settings.html".into(),
    };
    let app = app.clone();
    off_ui_thread(move || {
        let built = WebviewWindowBuilder::new(&app, SETTINGS, WebviewUrl::App(url.into()))
            .title(i18n::tr(&app.state::<AppState>().inner.lock().unwrap().ui_lang, "DW Bar 設定"))
            .inner_size(820.0, 580.0)
            .min_inner_size(640.0, 460.0)
            .center()
            .build();
        if let Err(e) = built {
            log::write("app", &format!("settings window failed: {e}"));
        }
        CREATING_SETTINGS.store(false, Ordering::SeqCst);
    });
}

pub fn broadcast(app: &AppHandle) {
    let snap = app.state::<AppState>().inner.lock().unwrap().snapshot();
    #[cfg(target_os = "macos")]
    menu_bar_text(app, &snap);
    let _ = app.emit("state", &snap);
}

/// macOS: the menu bar item shows what is left of the tightest 5-hour (or daily) window.
#[cfg(target_os = "macos")]
fn menu_bar_text(app: &AppHandle, snap: &Snapshot) {
    use dwbar_core::quota::Period;
    // Usable share per AI: the short window, or 0 when the weekly / monthly limit is spent;
    // weekly-only AIs count their weekly share.
    let lowest = snap
        .quotas
        .iter()
        .filter(|q| q.ok)
        .filter_map(|q| {
            let short = q.window(Period::FiveHour).or_else(|| q.window(Period::Day));
            let long = q.window(Period::Week).or_else(|| q.window(Period::Month));
            let left = |w: &dwbar_core::quota::Window| 100.0 - w.used_percent;
            match (short, long) {
                (Some(_), Some(l)) if left(l) < 0.5 => Some(0.0),
                (Some(s), _) => Some(left(s)),
                (None, Some(l)) => Some(left(l)),
                _ => None,
            }
        })
        .min_by(|a, b| a.total_cmp(b));
    if let Some(tray) = app.tray_by_id("main") {
        let _ = tray.set_title(lowest.map(|v| format!("{:.0}%", v.clamp(0.0, 100.0))));
    }
}

// ───────────────────────── quota thread ─────────────────────────

fn start_quota_thread(app: &AppHandle) {
    let (tx, rx) = mpsc::channel::<()>();
    *app.state::<AppState>().refresh_now.lock().unwrap() = Some(tx);
    let app = app.clone();
    std::thread::Builder::new()
        .name("dwbar-quota".into())
        .spawn(move || loop {
            let config = {
                let state = app.state::<AppState>();
                let mut s = state.inner.lock().unwrap();
                s.refreshing = true;
                s.config.clone()
            };
            broadcast(&app);
            let readings = accounts::read_all(&app);
            let battery = dwbar_core::battery::read();
            // Signed in, the Bluetooth batteries go up with the usage: have them ready for the
            // first upload (the battery thread keeps them current after that).
            let first_devices = {
                let empty = app.state::<AppState>().inner.lock().unwrap().devices.is_empty();
                (empty && cloud::signed_in()).then(dwbar_core::devices::read)
            };
            let interval = config.refresh_minutes as i64 * 60;
            let now = dwbar_core::now();
            let next_reset = {
                let state = app.state::<AppState>();
                let mut s = state.inner.lock().unwrap();
                s.quotas = keep_good_readings(&s.quotas, readings, 2 * interval, now);
                s.battery = battery;
                if let Some(devices) = first_devices {
                    s.devices = devices;
                }
                s.refreshing = false;
                earliest_reset(&s.quotas, now)
            };
            broadcast(&app);
            cloud::after_refresh(&app);
            let wait = Duration::from_secs(next_wait(interval, next_reset, dwbar_core::now()));
            match rx.recv_timeout(wait) {
                Ok(()) | Err(mpsc::RecvTimeoutError::Timeout) => {
                    while rx.try_recv().is_ok() {} // collapse repeated clicks
                }
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
            }
        })
        .ok();
}

/// A failed read right after a good one is usually passing (network, a slow CLI): keep the
/// last good numbers for up to `max_age` seconds, with the new error as the notice and the
/// old `updated` time, instead of letting the rings vanish. A change in linking (signed out,
/// unlinked, not found any more) always shows at once.
fn keep_good_readings(
    prev: &[dwbar_core::quota::Reading],
    new: Vec<dwbar_core::quota::Reading>,
    max_age: i64,
    now: i64,
) -> Vec<dwbar_core::quota::Reading> {
    new.into_iter()
        .map(|r| {
            if r.ok || !r.installed || accounts::needs_sign_in(&r) {
                return r;
            }
            let Some(old) = prev.iter().find(|p| p.agent == r.agent) else { return r };
            if !old.ok || old.connected != r.connected || now - old.updated >= max_age {
                return r;
            }
            let mut kept = old.clone();
            kept.notice = r.notice;
            kept.cli = r.cli;
            kept.app = r.app;
            kept.installed = r.installed;
            kept
        })
        .collect()
}

/// The next reset still ahead among the numbers shown.
fn earliest_reset(quotas: &[dwbar_core::quota::Reading], now: i64) -> Option<i64> {
    quotas
        .iter()
        .filter(|q| q.ok)
        .flat_map(|q| q.windows.iter().filter_map(|w| w.resets_at))
        .filter(|&t| t > now)
        .min()
}

/// Seconds until the next refresh: the interval, or a few seconds after the next reset
/// when that comes sooner (so a fresh window shows promptly), but never under 30 s.
fn next_wait(interval: i64, earliest_reset: Option<i64>, now: i64) -> u64 {
    let mut wait = interval.max(60);
    if let Some(at) = earliest_reset {
        wait = wait.min(at - now + 5);
    }
    wait.max(30) as u64
}

/// Read the Bluetooth devices now (the settings page lists them to pick from).
#[tauri::command]
async fn list_devices(app: AppHandle) -> Vec<dwbar_core::devices::Device> {
    let devices = tauri::async_runtime::spawn_blocking(dwbar_core::devices::read).await.unwrap_or_default();
    let changed = {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        let changed = s.devices != devices;
        s.devices = devices.clone();
        changed
    };
    if changed {
        broadcast(&app);
    }
    devices
}

/// The capsule's battery item: check once a minute, redraw only when it changed.
fn start_battery_thread(app: &AppHandle) {
    let app = app.clone();
    std::thread::Builder::new()
        .name("dwbar-battery".into())
        .spawn(move || loop {
            std::thread::sleep(Duration::from_secs(60));
            let now = dwbar_core::battery::read();
            // Device blocks on the taskbar, or the DW Bar account (which uploads them).
            let wants_devices = app.state::<AppState>().inner.lock().unwrap().config.bar.uses_devices() || cloud::signed_in();
            let devices = wants_devices.then(dwbar_core::devices::read);
            let changed = {
                let state = app.state::<AppState>();
                let mut s = state.inner.lock().unwrap();
                if s.quitting {
                    break;
                }
                let mut changed = s.battery != now;
                s.battery = now;
                if let Some(devices) = devices {
                    changed |= s.devices != devices;
                    s.devices = devices;
                }
                changed
            };
            if changed {
                broadcast(&app);
            }
        })
        .ok();
}

pub fn request_refresh(app: &AppHandle) {
    if let Some(tx) = app.state::<AppState>().refresh_now.lock().unwrap().as_ref() {
        let _ = tx.send(());
    }
}

// ───────────────────────── shell watcher ─────────────────────────

#[cfg(any(windows, feature = "lint-win"))]
fn start_watcher(app: &AppHandle) {
    use dwbar_core::win::watcher::{self, Event};
    let app = app.clone();
    watcher::spawn(move |event| {
        let app2 = app.clone();
        // Detection happens on the watcher thread; window work on the UI thread.
        let _ = app.run_on_main_thread(move || match event {
            Event::Fullscreen(on) => {
                app2.state::<AppState>().inner.lock().unwrap().fullscreen = on;
                platform::apply(&app2);
            }
            Event::TaskbarCreated => {
                if app2.get_webview_window(CAPSULE).is_none() {
                    create_capsule(&app2);
                } else {
                    platform::apply(&app2);
                }
            }
            Event::SettingsChanged | Event::Reapply => platform::apply(&app2),
            Event::Tick => {
                if app2.get_webview_window(CAPSULE).is_none() {
                    create_capsule(&app2);
                } else {
                    platform::tick(&app2);
                }
            }
        });
    });
}

#[cfg(not(any(windows, feature = "lint-win")))]
fn start_watcher(_app: &AppHandle) {}

// ───────────────────────── tray icon ─────────────────────────

fn tray_menu(app: &AppHandle, lang: &str) -> tauri::Result<Menu<tauri::Wry>> {
    let settings = MenuItem::with_id(app, "settings", i18n::tr(lang, "設定…"), true, None::<&str>)?;
    let refresh = MenuItem::with_id(app, "refresh", i18n::tr(lang, "立即更新用量"), true, None::<&str>)?;
    let replace = MenuItem::with_id(app, "replace", i18n::tr(lang, "重新定位膠囊"), true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", i18n::tr(lang, "結束 DW Bar"), true, None::<&str>)?;
    let sep = PredefinedMenuItem::separator(app)?;
    Menu::with_items(app, &[&settings, &refresh, &replace, &sep, &quit])
}

fn build_tray(app: &AppHandle) -> tauri::Result<()> {
    let lang = app.state::<AppState>().inner.lock().unwrap().ui_lang.clone();
    let menu = tray_menu(app, &lang)?;
    let mut tray = TrayIconBuilder::with_id("main")
        .tooltip("DW Bar")
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id().as_ref() {
            "settings" => open_settings(app, None),
            "refresh" => request_refresh(app),
            "replace" => platform::apply(app),
            "quit" => quit_app(app.clone()),
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = event {
                open_settings(tray.app_handle(), None);
            }
        });
    // macOS: a monochrome template image (black + alpha) that the menu bar tints for light
    // and dark mode; the lowest % is shown beside it as the tray title.
    #[cfg(target_os = "macos")]
    {
        let icon = tauri::image::Image::from_bytes(include_bytes!("../icons/tray-template@2x.png"))?;
        tray = tray.icon(icon).icon_as_template(true);
    }
    // Windows / Linux: the full-colour app icon.
    #[cfg(not(target_os = "macos"))]
    if let Some(icon) = app.default_window_icon() {
        tray = tray.icon(icon.clone());
    }
    tray.build(app)?;
    Ok(())
}

// ───────────────────────── commands ─────────────────────────

/// Online reading rules downloaded by the capsule page: used when signed and newer.
#[tauri::command]
async fn apply_rules(app: AppHandle, text: String, sig: String) -> Result<String, String> {
    use dwbar_core::quota::rules::{self, Installed};
    match rules::install(&text, &sig, env!("CARGO_PKG_VERSION")) {
        Ok(Installed::Updated(v)) => {
            request_refresh(&app);
            broadcast(&app);
            Ok(format!("v{v}"))
        }
        Ok(Installed::Unchanged(v)) => Ok(format!("v{v}")),
        Err(e) => {
            log::write("rules", &format!("online rules not used: {e}"));
            Err(e)
        }
    }
}

/// 檢查更新: download a new version if there is one, then wait for install_update.
#[tauri::command]
async fn check_update(app: AppHandle) {
    updates::check(&app, false).await;
}

/// 重新啟動並更新.
#[tauri::command]
async fn install_update(app: AppHandle) {
    let pending = app.state::<updates::Pending>().0.lock().unwrap().take();
    if let Some((update, bytes)) = pending {
        updates::install(&app, update, bytes);
    }
}

/// The pages resolved the UI language (setting or system): follow it in native text.
#[tauri::command]
async fn set_ui_lang(app: AppHandle, lang: String) {
    let lang = match lang.as_str() {
        "zh-TW" | "zh-CN" | "en" => lang,
        _ => "en".to_string(),
    };
    {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        if s.ui_lang == lang {
            return;
        }
        s.ui_lang = lang.clone();
    }
    if let Some(tray) = app.tray_by_id("main") {
        match tray_menu(&app, &lang) {
            Ok(menu) => {
                let _ = tray.set_menu(Some(menu));
            }
            Err(e) => log::write("app", &format!("tray menu: {e}")),
        }
    }
    if let Some(win) = app.get_webview_window(SETTINGS) {
        let _ = win.set_title(i18n::tr(&lang, "DW Bar 設定"));
    }
}

#[tauri::command]
fn get_state(app: AppHandle) -> Snapshot {
    app.state::<AppState>().inner.lock().unwrap().snapshot()
}

#[tauri::command]
fn save_config(app: AppHandle, mut config: Config) -> Result<Snapshot, String> {
    config.clamp();
    let (agents_changed, autostart, backdrop_changed, auto_update_on) = {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        // Linking is owned by the sign-in flow; a settings page with an older copy must not undo it.
        for agent in dwbar_core::config::AGENTS {
            config.agent_mut(agent).connected = s.config.agent(agent).connected;
        }
        // Desktop cards are owned by the cards' own commands (moves, locks) for the same reason.
        config.cards = s.config.cards.clone();
        let changed = dwbar_core::config::AGENTS.iter().any(|a| s.config.agent(a) != config.agent(a))
            || s.config.refresh_minutes != config.refresh_minutes;
        let autostart = (s.config.autostart != config.autostart).then_some(config.autostart);
        let backdrop_changed = s.config.material.backdrop() != config.material.backdrop();
        let auto_update_on = !s.config.auto_update && config.auto_update;
        s.config = config;
        (changed, autostart, backdrop_changed, auto_update_on)
    };
    if backdrop_changed {
        apply_backdrop(&app);
    }
    let to_save = app.state::<AppState>().inner.lock().unwrap().config.clone();
    to_save.save().map_err(|e| format!("無法儲存設定：{e}"))?;
    if let Some(on) = autostart {
        set_autostart(&app, on);
        // Turning it on from here also clears a Task Manager "disabled" mark; a Mac's login
        // item can still wait for the user's OK in System Settings.
        #[cfg(all(target_os = "macos", feature = "appstore"))]
        let blocked = on && sandbox::login_item_blocked();
        #[cfg(not(all(target_os = "macos", feature = "appstore")))]
        let blocked = false;
        app.state::<AppState>().inner.lock().unwrap().autostart_blocked = blocked;
    }
    platform::apply(&app);
    if agents_changed {
        request_refresh(&app);
    }
    // Automatic updates were just switched on: check now rather than in up to 6 hours.
    if auto_update_on && app.state::<updates::Pending>().0.lock().unwrap().is_none() {
        let app = app.clone();
        tauri::async_runtime::spawn(async move { updates::check(&app, false).await });
    }
    broadcast(&app);
    log::write("app", "settings saved");
    Ok(app.state::<AppState>().inner.lock().unwrap().snapshot())
}

#[tauri::command]
async fn refresh_quotas(app: AppHandle) {
    request_refresh(&app);
    cloud::panel_opened(&app); // and what the other computers read by now
}

// ───────────────────────── DW Bar account ─────────────────────────

/// 用 Google 登入 / 用 Apple 登入: opens the browser and waits for it (up to 5 minutes).
#[tauri::command]
async fn account_sign_in(app: AppHandle, provider: String) -> Result<Snapshot, String> {
    cloud::sign_in(&app, &provider).await?;
    Ok(app.state::<AppState>().inner.lock().unwrap().snapshot())
}

/// 取消 while the browser sign-in runs.
#[tauri::command]
fn account_cancel() {
    cloud::cancel_sign_in();
}

#[tauri::command]
async fn account_sign_out(app: AppHandle) -> Snapshot {
    cloud::sign_out(&app).await;
    app.state::<AppState>().inner.lock().unwrap().snapshot()
}

/// 刪除帳號 (the page has already asked for confirmation).
#[tauri::command]
async fn account_delete(app: AppHandle) -> Result<Snapshot, String> {
    cloud::delete_account(&app).await?;
    Ok(app.state::<AppState>().inner.lock().unwrap().snapshot())
}

/// Remove another device of the account.
#[tauri::command]
async fn account_remove_device(app: AppHandle, id: String) -> Result<Snapshot, String> {
    cloud::remove_device(&app, &id).await?;
    Ok(app.state::<AppState>().inner.lock().unwrap().snapshot())
}

/// The account page opened: read the account and its devices again.
#[tauri::command]
async fn account_refresh(app: AppHandle) {
    if cloud::signed_in() {
        cloud::fetch_account(&app).await;
        cloud::fetch_state(&app).await;
        widgets::pull(&app).await;
    }
}

// ───────────────────────── error reports ─────────────────────────

#[tauri::command]
fn report_pending(id: u64) -> report::Pending {
    report::pending(id)
}

#[tauri::command]
async fn report_send(app: AppHandle, id: u64, description: String, with_email: bool) -> Result<(), String> {
    report::send(&app, id, description, with_email).await
}

#[tauri::command]
fn report_dismiss(id: u64) {
    report::dismiss(id);
}

/// 回報問題 on the diagnostics page.
#[tauri::command]
async fn open_report(app: AppHandle) {
    report::open_window(&app, 0);
}

#[tauri::command]
async fn close_report(app: AppHandle) {
    if let Some(win) = app.get_webview_window(report::REPORT) {
        let _ = win.close();
    }
}

#[tauri::command]
fn capsule_resize(app: AppHandle, width: f64, height: Option<f64>) {
    let width = width.clamp(32.0, 900.0);
    let height = height.unwrap_or(40.0).clamp(32.0, 900.0);
    {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        if (s.capsule_width - width).abs() < 0.5 && (s.capsule_height - height).abs() < 0.5 {
            return;
        }
        s.capsule_width = width;
        s.capsule_height = height;
    }
    platform::apply(&app);
}

/// The pointer is on a ring: `left/top/width/height` are its box inside the capsule (logical px).
#[tauri::command]
async fn show_tip(app: AppHandle, agent: String, left: f64, top: f64, width: f64, height: f64) {
    {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        let Some(cap) = s.placement.capsule else { return };
        let scale = if s.placement.scale > 0.0 { s.placement.scale } else { 1.0 };
        let px = |v: f64| (v * scale).round() as i32;
        s.tip_anchor = Some(dwbar_core::layout::Rect::new(
            cap.left + px(left),
            cap.top + px(top),
            cap.left + px(left + width),
            cap.top + px(top + height),
        ));
    }
    let _ = app.emit_to(TIP, "tip", agent);
}

/// The card page measured itself; place and show it.
#[tauri::command]
async fn tip_resize(app: AppHandle, width: f64, height: f64) {
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || platform::show_tip(&app2, width, height));
}

/// A ring was clicked: open the panel (focused on `agent`), or close it if it is open.
/// `widget` (2.0.3): a widget block was clicked: the panel shows that widget instead (the big
/// QR code / barcode, or the countdown / clock / progress details).
static PANEL_HIDDEN_AT: std::sync::Mutex<Option<std::time::Instant>> = std::sync::Mutex::new(None);
/// What the panel was last opened for: an AI id, "w:<widget id>", or none.
static PANEL_AGENT: std::sync::Mutex<Option<String>> = std::sync::Mutex::new(None);

#[tauri::command]
async fn open_panel(app: AppHandle, agent: Option<String>, widget: Option<String>) {
    link::end_peek(); // a click on a ring while DeskD looks: from now on it is the user's panel
    let key = widget.as_ref().map(|w| format!("w:{w}")).or_else(|| agent.clone());
    // Clicking the ring while the panel is open closes it. The click first blurs the
    // panel (which hides it), so a hide in the last moment also counts as "was open".
    let just_hidden = PANEL_HIDDEN_AT
        .lock()
        .unwrap()
        .is_some_and(|t| t.elapsed() < std::time::Duration::from_millis(350));
    let visible = app.get_webview_window(PANEL).is_some_and(|w| w.is_visible().unwrap_or(false));
    let same_agent = {
        let mut shown = PANEL_AGENT.lock().unwrap();
        let same = *shown == key;
        *shown = key.clone();
        same
    };
    if (visible || just_hidden) && same_agent {
        // The same ring again: toggle the panel closed.
        *PANEL_AGENT.lock().unwrap() = None;
        let _ = app.emit_to(PANEL, "panel-close", ());
        let app2 = app.clone();
        let _ = app.run_on_main_thread(move || platform::hide_panel(&app2));
        return;
    }
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || {
        platform::hide_tip(&app2);
        // Another ring while the panel is up: keep it focused so the blur that the
        // click on the capsule caused does not close it, and switch it to that AI.
        if visible {
            if let Some(win) = app2.get_webview_window(PANEL) {
                let _ = win.set_focus();
            }
        }
    });
    if let Some(id) = widget {
        let _ = app.emit_to(PANEL, "panel-widget", id);
        return;
    }
    let _ = app.emit_to(PANEL, "panel-open", agent);
    cloud::panel_opened(&app);
}

#[tauri::command]
async fn panel_resize(app: AppHandle, width: f64, height: f64) {
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || platform::show_panel(&app2, width, height));
}

/// Where the panel's close button is inside its window (logical px), for DeskD (see link.rs).
#[tauri::command]
fn panel_close_button(button: Option<[f64; 4]>) {
    link::set_close(button);
}

#[tauri::command]
async fn hide_panel(app: AppHandle) {
    *PANEL_HIDDEN_AT.lock().unwrap() = Some(std::time::Instant::now());
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || platform::hide_panel(&app2));
}

#[tauri::command]
async fn hide_tip(app: AppHandle) {
    app.state::<AppState>().inner.lock().unwrap().tip_anchor = None;
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || platform::hide_tip(&app2));
}

#[tauri::command]
async fn show_settings(app: AppHandle, page: Option<String>) {
    open_settings(&app, page.as_deref());
}

#[tauri::command]
fn read_log(lines: Option<usize>) -> Vec<String> {
    log::tail(lines.unwrap_or(200))
}

/// Hide / show the Windows widgets (weather) button. When Windows protects the
/// setting, open the Taskbar settings page so the user can flip it there.
#[tauri::command]
async fn set_widgets(app: AppHandle, show: bool) -> Result<String, String> {
    #[cfg(any(windows, feature = "lint-win"))]
    {
        // The Store package's registry writes go to a private copy, so they would "work"
        // without changing anything: send the user to Windows' own switch instead.
        let result = if dwbar_core::win::autostart::packaged() {
            Err("packaged".to_string())
        } else {
            dwbar_core::win::taskbar::set_widgets(show)
        };
        let _ = app.run_on_main_thread({
            let app = app.clone();
            move || platform::apply(&app)
        });
        broadcast(&app);
        match result {
            Ok(()) => Ok(if show { "已顯示小工具".into() } else { "已關閉小工具（天氣）".into() }),
            Err(_) => {
                let _ = std::process::Command::new("explorer.exe").arg("ms-settings:taskbar").spawn();
                Err(if show {
                    "Windows 不允許其他程式更改這個設定，已幫你打開「工作列設定」，請把「小工具」打開。".into()
                } else {
                    "Windows 不允許其他程式更改這個設定，已幫你打開「工作列設定」，請把「小工具」關掉。".into()
                })
            }
        }
    }
    #[cfg(not(any(windows, feature = "lint-win")))]
    {
        let _ = (app, show);
        Err("只支援 Windows".into())
    }
}

#[tauri::command]
async fn connect_account(app: AppHandle, agent: String) {
    accounts::open_login(&app, &agent);
}

#[tauri::command]
async fn disconnect_account(app: AppHandle, agent: String) {
    accounts::unlink(&app, &agent);
    request_refresh(&app);
    broadcast(&app);
}

/// Mac App Store version: the user lets DW Bar read Antigravity's folder (see sandbox.rs).
/// `Ok(false)` when they cancel.
#[tauri::command]
async fn allow_antigravity(app: AppHandle) -> Result<bool, String> {
    #[cfg(all(target_os = "macos", feature = "appstore"))]
    {
        let lang = app.state::<AppState>().inner.lock().unwrap().ui_lang.clone();
        let (tx, rx) = mpsc::channel();
        app.run_on_main_thread(move || {
            let _ = tx.send(sandbox::ask_for_folder(&lang));
        })
        .map_err(|e| e.to_string())?;
        let allowed = tauri::async_runtime::spawn_blocking(move || rx.recv()).await.ok().and_then(Result::ok).unwrap_or(Ok(false))?;
        if allowed {
            request_refresh(&app);
            broadcast(&app);
        }
        Ok(allowed)
    }
    #[cfg(not(all(target_os = "macos", feature = "appstore")))]
    {
        let _ = app;
        Ok(false)
    }
}

#[tauri::command]
async fn clear_accounts(app: AppHandle) {
    accounts::clear_sessions(&app);
    request_refresh(&app);
    broadcast(&app);
}

#[tauri::command]
fn quit(app: AppHandle) {
    quit_app(app);
}

fn quit_app(app: AppHandle) {
    app.state::<AppState>().inner.lock().unwrap().quitting = true;
    dwbar_core::link::remove();
    log::write("app", "quit");
    app.exit(0);
}

/// Start at login. Windows writes a quoted Run entry itself (the plugin's is unquoted,
/// and the install folder "DW Bar" has a space); macOS uses the plugin's LaunchAgent.
fn set_autostart(app: &AppHandle, on: bool) {
    #[cfg(any(windows, feature = "lint-win"))]
    {
        let _ = app;
        if let Err(e) = dwbar_core::win::autostart::set(on) {
            log::write("app", &format!("autostart: {e}"));
        }
    }
    #[cfg(all(target_os = "macos", feature = "appstore"))]
    {
        let _ = app;
        sandbox::set_login_item(on);
    }
    #[cfg(not(any(windows, feature = "lint-win", feature = "appstore")))]
    {
        let launcher = app.autolaunch();
        let result = if on { launcher.enable() } else { launcher.disable() };
        if let Err(e) = result {
            log::write("app", &format!("autostart: {e}"));
        }
    }
}

/// At every start, repair the login entry so it matches the setting and this install.
fn sync_autostart(app: &AppHandle, on: bool) {
    #[cfg(any(windows, feature = "lint-win"))]
    {
        let blocked = dwbar_core::win::autostart::sync(on);
        app.state::<AppState>().inner.lock().unwrap().autostart_blocked = blocked;
    }
    #[cfg(all(target_os = "macos", feature = "appstore"))]
    {
        // Switched off in System Settings: leave it, and say so on the settings page.
        let blocked = sandbox::login_item_blocked();
        if !(on && blocked) && sandbox::login_item_on() != on {
            set_autostart(app, on);
        }
        app.state::<AppState>().inner.lock().unwrap().autostart_blocked = on && blocked;
    }
    #[cfg(not(any(windows, feature = "lint-win", feature = "appstore")))]
    {
        let launcher = app.autolaunch();
        if launcher.is_enabled().unwrap_or(false) != on {
            set_autostart(app, on);
        }
    }
}

// ───────────────────────── main ─────────────────────────

#[cfg(not(feature = "appstore"))]
fn second_launch(app: &AppHandle, args: &[String]) {
    if args.iter().any(|a| a.starts_with(dwbar_core::link::PEEK_URL)) {
        link::peek(app);
        return;
    }
    open_settings(app, None);
}

fn main() {
    report::install_panic_hook();
    let at_login = std::env::args().any(|a| a == dwbar_core::startup::ARG);
    log::write("app", &format!("DW Bar {} starting{}", env!("CARGO_PKG_VERSION"), if at_login { " (at login)" } else { "" }));
    #[cfg(all(target_os = "macos", feature = "appstore"))]
    sandbox::init();
    let config = Config::load();

    let builder = tauri::Builder::default();
    // Not in the Mac App Store version: macOS itself keeps one copy running, the login item is
    // the system's, and the App Store updates it.
    #[cfg(not(feature = "appstore"))]
    let builder = builder
        // Must be first: a second launch just opens the settings of the running one.
        // On Windows DeskD asking for a look (`dwbar://peek`) also arrives as a second launch.
        .plugin(tauri_plugin_single_instance::init(|app, args, _cwd| second_launch(app, &args)))
        .plugin(tauri_plugin_autostart::init(MacosLauncher::LaunchAgent, Some(vec![dwbar_core::startup::ARG])));
    #[cfg(feature = "updater")]
    let builder = builder.plugin(tauri_plugin_updater::Builder::new().build());
    let app = builder
        .manage(updates::Pending::default())
        .manage(AppState::new(config))
        .invoke_handler(tauri::generate_handler![
            get_state,
            set_ui_lang,
            apply_rules,
            check_update,
            install_update,
            save_config,
            refresh_quotas,
            list_devices,
            account_sign_in,
            account_cancel,
            account_sign_out,
            account_delete,
            account_remove_device,
            account_refresh,
            report_pending,
            report_send,
            report_dismiss,
            open_report,
            close_report,
            capsule_resize,
            show_settings,
            read_log,
            connect_account,
            disconnect_account,
            allow_antigravity,
            set_widgets,
            show_tip,
            tip_resize,
            hide_tip,
            open_panel,
            panel_resize,
            hide_panel,
            panel_close_button,
            clear_accounts,
            widgets::widgets_get,
            widgets::widgets_save,
            widgets::pomodoro_action,
            cards::card_set,
            cards::card_update,
            pods::pods_get,
            pods::pods_show,
            pods::pods_hide,
            pods::pods_preview,
            quit
        ])
        .on_window_event(|window, event| {
            // A desktop card was dragged: remember where (saved once the drag settles).
            if let WindowEvent::Moved(pos) = event {
                if window.label().starts_with(cards::PREFIX) {
                    cards::moved(window, *pos);
                }
            }
            // Closed with its X, the report window was answered 「不用」.
            if matches!(event, WindowEvent::Destroyed) && window.label() == report::REPORT {
                report::closed();
            }
        })
        .setup(|app| {
            // macOS: a menu bar utility — no Dock icon, no app switcher entry.
            #[cfg(target_os = "macos")]
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);
            let handle = app.handle().clone();
            report::init(&handle);
            widgets::init(&handle);
            cloud::init(&handle);
            if let Err(e) = build_tray(&handle) {
                log::write("app", &format!("tray icon failed: {e}"));
            }
            create_capsule(&handle);
            create_tip(&handle);
            create_panel(&handle);
            cards::sync(&handle);
            start_watcher(&handle);
            dwbar_core::quota::rules::load_cached(env!("CARGO_PKG_VERSION"));
            start_quota_thread(&handle);
            start_battery_thread(&handle);
            pods::start(&handle);
            link::start(&handle);
            updates::start(&handle);
            let autostart = handle.state::<AppState>().inner.lock().unwrap().config.autostart;
            sync_autostart(&handle, autostart);
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("failed to build DW Bar");

    app.run(|app, event| {
        // macOS hands `dwbar://peek` (Info.plist) to the running app.
        #[cfg(target_os = "macos")]
        if let RunEvent::Opened { urls } = &event {
            if urls.iter().any(|u| u.as_str().starts_with(dwbar_core::link::PEEK_URL)) {
                let app = app.clone();
                off_ui_thread(move || link::peek(&app));
            }
        }
        // Opened again while it runs: show the settings, or it would look as if nothing happened.
        #[cfg(all(target_os = "macos", feature = "appstore"))]
        if let RunEvent::Reopen { .. } = &event {
            open_settings(app, None);
        }
        if let RunEvent::ExitRequested { code, api, .. } = event {
            // Closing the settings window, or Explorer taking the capsule down with it
            // on restart, must not quit the app. Only "結束 DW Bar" does.
            let quitting = app.state::<AppState>().inner.lock().unwrap().quitting;
            if code.is_none() && !quitting {
                api.prevent_exit();
            }
        }
    });
}
