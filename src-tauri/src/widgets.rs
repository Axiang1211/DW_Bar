//! 小工具 (2.0.3): the widget list (`widgets.json`), synced with the DW Bar account through
//! `GET` / `PUT /api/widgets`, and the 番茄鐘 timers (per computer, never synced).
//! The document logic (validation, merge, date math) is `dwbar_core::widgets`.
use crate::state::AppState;
use dwbar_core::{
    cloud::api::ApiError,
    log,
    widgets::{self, Doc},
};
use reqwest::Method;
use serde::Serialize;
use serde_json::Value;
use std::{
    sync::atomic::{AtomicU64, Ordering},
    time::Duration,
};
use tauri::{AppHandle, Emitter, Manager};

/// An edit is uploaded this long after the last change (edits in a row go up once).
const PUSH_DELAY: Duration = Duration::from_secs(3);
/// The newest scheduled upload; an older one that wakes up does nothing.
static PUSH_GEN: AtomicU64 = AtomicU64::new(0);

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// At start: the copy on this computer.
pub fn init(app: &AppHandle) {
    let doc = Doc::load();
    app.state::<AppState>().inner.lock().unwrap().widgets = doc;
}

/// After a change: save the file, update every window, open / close desktop cards.
fn changed(app: &AppHandle) {
    let doc = app.state::<AppState>().inner.lock().unwrap().widgets.clone();
    if let Err(e) = doc.save() {
        log::write("widgets", &format!("could not save widgets.json: {e}"));
    }
    crate::broadcast(app);
    crate::cards::sync(app);
}

#[tauri::command]
pub fn widgets_get(app: AppHandle) -> Doc {
    app.state::<AppState>().inner.lock().unwrap().widgets.clone()
}

/// The settings page saves its copy. It is merged over the current one (the page's edits carry a
/// newer `updated`), so anything that came from the server meanwhile is kept.
#[tauri::command]
pub fn widgets_save(app: AppHandle, doc: Value) -> Result<Doc, String> {
    let page = Doc::from_value(&doc);
    if page.size() > widgets::MAX_BYTES {
        return Err("too_large".into());
    }
    let merged = {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        let m = widgets::merge(&page, &s.widgets, now_ms());
        s.widgets = m.clone();
        // Timers of widgets that are gone stop.
        s.pomodoro.retain(|id, _| m.widget(id).is_some());
        m
    };
    changed(&app);
    schedule_push(&app);
    Ok(merged)
}

// ───────────────────────── sync ─────────────────────────

/// Upload in a few seconds (when signed in); a newer edit pushes it back.
pub fn schedule_push(app: &AppHandle) {
    if !crate::cloud::signed_in() {
        return;
    }
    let ticket = PUSH_GEN.fetch_add(1, Ordering::SeqCst) + 1;
    let app = app.clone();
    std::thread::spawn(move || {
        std::thread::sleep(PUSH_DELAY);
        if PUSH_GEN.load(Ordering::SeqCst) == ticket {
            tauri::async_runtime::spawn(async move { push(&app).await });
        }
    });
}

/// `PUT /api/widgets` with the copy minus `local: true` items; the merged answer is folded in.
async fn push(app: &AppHandle) {
    let doc = app.state::<AppState>().inner.lock().unwrap().widgets.for_upload();
    let Ok(body) = serde_json::to_vec(&serde_json::json!({ "doc": doc })) else { return };
    if body.len() > widgets::MAX_BYTES + 64 {
        log::write("widgets", &format!("widget list too large to upload ({} bytes)", body.len()));
        return;
    }
    match crate::cloud::authed(app, Method::PUT, "/api/widgets", Some(body)).await {
        Ok(answer) => absorb(app, &answer, false),
        // The server wants two seconds between uploads: try again shortly.
        Err(ApiError::RateLimited) => schedule_push(app),
        Err(ApiError::SignedOut) => {}
        Err(e) => log::write("widgets", &format!("upload failed: {e}")),
    }
}

/// `GET /api/widgets`: at start, after signing in, and with the regular cloud refresh.
pub async fn pull(app: &AppHandle) {
    if !crate::cloud::signed_in() {
        return;
    }
    match crate::cloud::authed(app, Method::GET, "/api/widgets", None).await {
        Ok(answer) => absorb(app, &answer, true),
        Err(e) => log::write("widgets", &format!("read failed: {e}")),
    }
}

/// Fold the server's `{ doc }` into the local copy. `push_if_behind`: upload when this computer
/// has something the server doesn't (first sign-in, edits made while offline).
fn absorb(app: &AppHandle, answer: &str, push_if_behind: bool) {
    let Ok(v) = serde_json::from_str::<Value>(answer) else {
        log::write("widgets", "server answer did not parse");
        return;
    };
    let remote = Doc::from_value(&v["doc"]);
    let now = now_ms();
    let (merged, differs) = {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        let m = widgets::merge(&s.widgets, &remote, now);
        let differs = m != s.widgets;
        if differs {
            s.widgets = m.clone();
            s.pomodoro.retain(|id, _| m.widget(id).is_some());
        }
        (m, differs)
    };
    if differs {
        changed(app);
    }
    if push_if_behind && !widgets::same(&merged.for_upload(), &remote, now) {
        schedule_push(app);
    }
}

// ───────────────────────── 番茄鐘 ─────────────────────────

/// One pomodoro's timer on this computer.
#[derive(Clone, Debug, Default, Serialize)]
pub struct PomoRun {
    /// "work" | "short" | "long".
    pub phase: String,
    /// Work sessions finished in this cycle.
    pub round: u32,
    pub running: bool,
    /// Running: when the phase ends (Unix ms).
    pub ends_at: i64,
    /// Paused: what is left of the phase (ms).
    pub left: i64,
    /// The last phase just ended: the blocks flash until the next click.
    pub done: bool,
    #[serde(skip)]
    token: u64,
}

static POMO_TOKEN: AtomicU64 = AtomicU64::new(0);

/// Minutes of a phase, from the widget's settings (contract defaults 25 / 5 / 15, 4 rounds).
fn minutes(w: Option<&widgets::Widget>, key: &str) -> i64 {
    let default = match key {
        "short" => 5,
        "long" => 15,
        "rounds" => 4,
        _ => 25,
    };
    let (lo, hi) = if key == "rounds" { (1, 12) } else { (1, 180) };
    w.and_then(|w| w.extra.get(key)).and_then(Value::as_f64).map(|f| f.round() as i64).unwrap_or(default).clamp(lo, hi)
}

/// 開始／暫停 (`toggle`), 重來 (`reset`) or 跳過 (`skip`, to the next phase, paused).
#[tauri::command]
pub fn pomodoro_action(app: AppHandle, id: String, action: String) {
    let now = now_ms();
    let wake = {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        let Some(w) = s.widgets.widget(&id).filter(|w| w.kind == "pomodoro").cloned() else { return };
        let work = minutes(Some(&w), "work") * 60_000;
        match action.as_str() {
            "reset" => {
                s.pomodoro.remove(&id);
                None
            }
            "skip" => {
                let run = s.pomodoro.entry(id.clone()).or_insert_with(|| PomoRun { phase: "work".into(), left: work, ..Default::default() });
                advance(run, &w);
                None
            }
            _ => {
                let run = s.pomodoro.entry(id.clone()).or_insert_with(|| PomoRun { phase: "work".into(), left: work, ..Default::default() });
                run.done = false;
                if run.running {
                    run.left = (run.ends_at - now).max(0);
                    run.running = false;
                    run.token = 0;
                    None
                } else {
                    let left = if run.left > 0 { run.left } else { work };
                    run.running = true;
                    run.ends_at = now + left;
                    run.token = POMO_TOKEN.fetch_add(1, Ordering::SeqCst) + 1;
                    Some((run.token, left))
                }
            }
        }
    };
    if let Some((token, left)) = wake {
        let app2 = app.clone();
        let id2 = id.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(left.max(0) as u64));
            phase_ended(&app2, &id2, token);
        });
    }
    crate::broadcast(&app);
}

/// The next phase, paused at its full length: work → short break (long after `rounds`) → work.
fn advance(run: &mut PomoRun, w: &widgets::Widget) {
    let rounds = minutes(Some(w), "rounds") as u32;
    let (phase, mins) = if run.phase == "work" {
        run.round += 1;
        if run.round >= rounds {
            ("long", minutes(Some(w), "long"))
        } else {
            ("short", minutes(Some(w), "short"))
        }
    } else {
        if run.phase == "long" {
            run.round = 0;
        }
        ("work", minutes(Some(w), "work"))
    };
    run.phase = phase.into();
    run.left = mins * 60_000;
    run.running = false;
    run.ends_at = 0;
    run.token = 0;
}

fn phase_ended(app: &AppHandle, id: &str, token: u64) {
    let ended = {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        let w = s.widgets.widget(id).cloned();
        match (s.pomodoro.get_mut(id), w) {
            (Some(run), Some(w)) if run.running && run.token == token => {
                let phase = run.phase.clone();
                advance(run, &w);
                run.done = true;
                Some(phase)
            }
            _ => None,
        }
    };
    if let Some(phase) = ended {
        log::write("widgets", &format!("pomodoro {phase} ended"));
        let _ = app.emit("pomodoro-done", serde_json::json!({ "id": id, "phase": phase }));
        crate::broadcast(app);
    }
}
