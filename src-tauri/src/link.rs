//! DeskD on the same computer: keep `dwbar.json` current (see `dwbar_core::link`), and show the
//! usage panel for a moment when DeskD asks (`dwbar://peek`), without taking the keyboard.
//! Windows only for now.
use dwbar_core::{layout::Rect, link::{self, Peek, Status, Tracker}};
use std::{sync::Mutex, time::Duration};
use tauri::{AppHandle, Emitter, Manager};

use crate::{state::AppState, PANEL};

/// The panel was opened by DeskD and nobody has touched it yet.
static PEEKING: Mutex<bool> = Mutex::new(false);
static LAST: Mutex<Option<Peek>> = Mutex::new(None);
static TRACKER: Mutex<Option<Tracker>> = Mutex::new(None);

/// How long the panel stays when it is left alone.
const STAY: Duration = Duration::from_secs(15);

pub fn peeking() -> bool {
    *PEEKING.lock().unwrap()
}

/// The user took over (clicked a ring, closed the panel): from here on it is a normal panel.
pub fn end_peek() {
    *PEEKING.lock().unwrap() = false;
}

pub fn start(app: &AppHandle) {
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
    let at = crate::widgets::now_ms();
    // Where the panel is only matters just after it opened.
    let peek = LAST.lock().unwrap().filter(|p| at - p.at < 60_000);
    Status { v: 1, at, fullscreen: s.fullscreen, ai, peek }
}

fn save(status: &Status) {
    if let Err(e) = link::write(status) {
        dwbar_core::log::write("link", &format!("dwbar.json: {e}"));
    }
}

/// Tell DeskD where the panel is, so it can walk up to it.
fn tell(app: &AppHandle, at: Rect) {
    *LAST.lock().unwrap() = Some(Peek::new(crate::widgets::now_ms(), at));
    let app = app.clone();
    crate::off_ui_thread(move || save(&status(&app)));
}

/// `dwbar://peek`.
pub fn peek(app: &AppHandle) {
    if !link::wanted(crate::widgets::now_ms()) {
        return; // the link is switched off
    }
    let Some(win) = app.get_webview_window(PANEL) else { return };
    if win.is_visible().unwrap_or(false) {
        // Already open: leave it as it is.
        if let Some(r) = rect(app) {
            tell(app, r);
        }
        return;
    }
    *PEEKING.lock().unwrap() = true;
    let _ = app.emit_to(PANEL, "panel-open", None::<String>);
}

/// `platform::show_panel` put the panel on the screen for DeskD.
pub fn shown(app: &AppHandle, at: Rect, first: bool) {
    if !first {
        return; // only redrawn
    }
    tell(app, at);
    let app = app.clone();
    crate::off_ui_thread(move || watch(&app));
}

/// Put the panel away again, unless the user starts using it.
fn watch(app: &AppHandle) {
    const STEP: Duration = Duration::from_millis(250);
    let cursor = || app.cursor_position().ok().map(|p| (p.x as i32, p.y as i32));
    let start = cursor();
    let mut quiet = Duration::ZERO;
    while quiet < STAY {
        std::thread::sleep(STEP);
        quiet += STEP;
        let Some(win) = app.get_webview_window(PANEL) else { return };
        if !peeking() || !win.is_visible().unwrap_or(false) {
            end_peek();
            return;
        }
        if win.is_focused().unwrap_or(false) {
            end_peek(); // clicked: it now closes the way it always does
            return;
        }
        // The pointer moved onto the panel: someone is reading it.
        let at = cursor();
        if at != start && at.zip(rect(app)).is_some_and(|((x, y), r)| x >= r.left && x < r.right && y >= r.top && y < r.bottom) {
            quiet = quiet.min(STAY - Duration::from_secs(3));
        }
    }
    end_peek();
    let _ = app.emit_to(PANEL, "panel-close", ());
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || crate::platform::hide_panel(&app2));
}

fn rect(app: &AppHandle) -> Option<Rect> {
    let win = app.get_webview_window(PANEL)?;
    let (p, z) = (win.outer_position().ok()?, win.outer_size().ok()?);
    Some(Rect::new(p.x, p.y, p.x + z.width as i32, p.y + z.height as i32))
}
