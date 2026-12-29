//! DeskD on the same computer: keep `dwbar.json` current (see `dwbar_core::link`), and show the
//! usage panel for a moment when DeskD asks (`dwbar://peek`), without taking the keyboard, and
//! press its close button when DeskD's character does. Windows and macOS.
use dwbar_core::{layout::Rect, link::{self, Peek, Status, Tracker}};
use std::{sync::Mutex, time::Duration};
use tauri::{AppHandle, Emitter, Manager};

use crate::{state::AppState, PANEL};

/// The panel was opened by DeskD and nobody has touched it yet.
static PEEKING: Mutex<bool> = Mutex::new(false);
static LAST: Mutex<Option<Peek>> = Mutex::new(None);
static TRACKER: Mutex<Option<Tracker>> = Mutex::new(None);

/// The panel's close button inside its window (logical px), as the page last said.
static CLOSE: Mutex<Option<[f64; 4]>> = Mutex::new(None);

pub fn set_close(button: Option<[f64; 4]>) {
    *CLOSE.lock().unwrap() = button;
}

pub fn peeking() -> bool {
    *PEEKING.lock().unwrap()
}

/// The user took over (clicked a ring, closed the panel): from here on it is a normal panel.
pub fn end_peek() {
    *PEEKING.lock().unwrap() = false;
}

pub fn start(app: &AppHandle) {
    #[cfg(target_os = "macos")]
    if !crate::mac::make_shared_folder() {
        dwbar_core::log::write("link", "no shared folder");
    }
    // On a Mac `dwbar://` is in Info.plist.
    #[cfg(any(windows, feature = "lint-win"))]
    if let Err(e) = dwbar_core::win::protocol::register(link::SCHEME, "DW Bar") {
        dwbar_core::log::write("link", &e);
    }
    let app = app.clone();
    std::thread::Builder::new()
        .name("dwbar-link".into())
        .spawn(move || {
            let mut written: Option<Status> = None;
            loop {
                if app.state::<AppState>().inner.lock().unwrap().quitting {
                    break;
                }
                if link::wanted(crate::widgets::now_ms()) {
                    let now = status(&app);
                    // A minute without news still gets a write: the time in it says DW Bar is running.
                    if !written.as_ref().is_some_and(|w| w.same(&now) && now.at - w.at < 60_000) {
                        save(&now);
                        written = Some(now);
                    }
                } else {
                    link::remove(); // also what an earlier run left behind
                    written = None;
                }
                std::thread::sleep(Duration::from_secs(5));
            }
        })
        .ok();
}

fn status(app: &AppHandle) -> Status {
    let state = app.state::<AppState>();
    let s = state.inner.lock().unwrap();
    let now = dwbar_core::now();
    // As long as the panel itself keeps a number after failed reads (keep_good_readings).
    let max_age = (3 * s.config.refresh_minutes as i64 * 60).max(900);
    let ai = TRACKER.lock().unwrap().get_or_insert_with(Tracker::default).read(&s.quotas, max_age, now);
    let door = s.placement.capsule.map(|r| units(r, s.placement.scale).into());
    #[cfg(target_os = "macos")]
    let fullscreen = crate::mac::fullscreen();
    #[cfg(not(target_os = "macos"))]
    let fullscreen = s.fullscreen;
    let at = crate::widgets::now_ms();
    // Where the panel is only matters just after it opened.
    let peek = LAST.lock().unwrap().filter(|p| at - p.at < 60_000);
    Status { v: 1, at, fullscreen, ai, door, peek }
}

fn save(status: &Status) {
    if let Err(e) = link::write(status) {
        dwbar_core::log::write("link", &format!("dwbar.json: {e}"));
    }
}

/// Tell DeskD where the panel and its close button are, so it can walk up to them.
fn tell(app: &AppHandle, peek: Peek) {
    if LAST.lock().unwrap().replace(peek) != Some(peek) {
        save(&status(app));
    }
}

/// The panel as it is on the screen now.
fn look(app: &AppHandle, at: i64, hands: bool) -> Option<Peek> {
    let win = app.get_webview_window(PANEL)?;
    let r = rect(app)?;
    let scale = if POINTS { 1.0 } else { win.scale_factor().ok()? };
    let close = (*CLOSE.lock().unwrap()).map(|b| link::on_screen(b, (r.left, r.top), scale));
    Some(Peek { at, panel: r.into(), close, open: true, hands })
}

/// `dwbar://peek`.
pub fn peek(app: &AppHandle) {
    if !link::wanted(crate::widgets::now_ms()) {
        return; // the link is switched off
    }
    let Some(win) = app.get_webview_window(PANEL) else { return };
    if win.is_visible().unwrap_or(false) {
        // Already open: it is the user's, leave it as it is.
        let app = app.clone();
        crate::off_ui_thread(move || {
            if let Some(p) = look(&app, crate::widgets::now_ms(), true) {
                tell(&app, p);
            }
        });
        return;
    }
    *PEEKING.lock().unwrap() = true;
    let _ = app.emit_to(PANEL, "panel-open", None::<String>);
}

/// `platform::show_panel` put the panel on the screen for DeskD.
pub fn shown(app: &AppHandle, first: bool) {
    if !first {
        return; // only redrawn
    }
    let app = app.clone();
    crate::off_ui_thread(move || watch(&app));
}

/// Keep DeskD up to date, press the button for it, and put the panel away by itself if nobody
/// comes, unless the user starts using it.
fn watch(app: &AppHandle) {
    const STEP: Duration = Duration::from_millis(100);
    let now = crate::widgets::now_ms;
    let at = now();
    let stay = Duration::from_millis(link::stay(at));
    // Given in px of the primary screen.
    let primary = if POINTS { app.primary_monitor().ok().flatten().map_or(1.0, |m| m.scale_factor()) } else { 1.0 };
    let cursor = || app.cursor_position().ok().map(|p| ((p.x / primary) as i32, (p.y / primary) as i32));
    let start = cursor();
    let mut quiet = Duration::ZERO;
    let mut asked = false;
    let mut turned = 0;
    let over = |app: &AppHandle| {
        // The panel is gone, or the user's now.
        end_peek();
        let last = *LAST.lock().unwrap();
        if let Some(p) = last {
            let open = app.get_webview_window(PANEL).is_some_and(|w| w.is_visible().unwrap_or(false));
            tell(app, Peek { open, hands: open, ..p });
        }
    };
    while quiet < stay {
        std::thread::sleep(STEP);
        quiet += STEP;
        let Some(win) = app.get_webview_window(PANEL) else { return };
        if !peeking() || !win.is_visible().unwrap_or(false) || win.is_focused().unwrap_or(false) {
            return over(app); // closed, or clicked: it now closes the way it always does
        }
        // The pointer moved onto the panel: someone is reading it.
        let at_now = cursor();
        let hands = at_now != start && at_now.zip(rect(app)).is_some_and(|((x, y), r)| x >= r.left && x < r.right && y >= r.top && y < r.bottom);
        if hands {
            quiet = quiet.min(stay - Duration::from_secs(3));
        }
        if let Some(p) = look(app, at, hands) {
            tell(app, p);
        }
        if let Some(by) = link::turned(now(), at).filter(|&by| !hands && by != turned) {
            let _ = app.emit_to(PANEL, "panel-turn", by - turned);
            turned = by;
        }
        if !asked && !hands && link::pressed(now(), at) {
            asked = true;
            let _ = app.emit_to(PANEL, "panel-press-close", ());
        }
    }
    end_peek();
    let _ = app.emit_to(PANEL, "panel-close", ());
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || crate::platform::hide_panel(&app2));
    let last = *LAST.lock().unwrap();
    if let Some(p) = last {
        tell(app, Peek { open: false, ..p });
    }
}

/// DeskD reads physical px on Windows and points on a Mac, where every screen has a scale of its
/// own and px of two screens don't line up.
const POINTS: bool = cfg!(target_os = "macos");

/// A box in physical px of a screen with this scale, as DeskD reads it.
fn units(r: Rect, scale: f64) -> Rect {
    if !POINTS || scale <= 0.0 {
        return r;
    }
    let pt = |v: i32| (v as f64 / scale).round() as i32;
    Rect::new(pt(r.left), pt(r.top), pt(r.right), pt(r.bottom))
}

fn rect(app: &AppHandle) -> Option<Rect> {
    let win = app.get_webview_window(PANEL)?;
    let (p, z) = (win.outer_position().ok()?, win.outer_size().ok()?);
    Some(units(Rect::new(p.x, p.y, p.x + z.width as i32, p.y + z.height as i32), win.scale_factor().ok()?))
}
