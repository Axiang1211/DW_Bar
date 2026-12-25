//! Error reports (the desktop flow of CopyC, shared parts in `dwbar_core::report`):
//! - The log is `logs/dwbar.log` (no emails, no user name in a path, no usage numbers of other people).
//! - When something goes wrong, a small window asks 「要回報這個問題嗎？」; 回報 sends it with an
//!   optional description (and the account email only when the user ticks it).
//! - 不用, or closing the window: nothing is sent, and the same problem isn't sent by itself for
//!   the rest of the day either.
//! - No answer in 10 minutes, or the same problem asked about twice today: when
//!   「自動上傳錯誤報告」 is on it is sent without the email, otherwise not at all.
//! - A panic is saved to `logs/crash.json` and asked about on the next launch.
use crate::state::AppState;
use dwbar_core::log;
use dwbar_core::report::{self as core, Limiter, Problem, Refused, REPORT_LINES};
use serde::Serialize;
use std::collections::HashMap;
use std::sync::{
    atomic::{AtomicU64, Ordering},
    LazyLock, Mutex, OnceLock,
};
use tauri::{AppHandle, Emitter, Manager, WebviewUrl, WebviewWindowBuilder};

pub const REPORT: &str = "report";

static ASK: LazyLock<Limiter> = LazyLock::new(|| Limiter::new(core::PROMPTS_PER_DAY));
static UPLOADS: LazyLock<Limiter> = LazyLock::new(|| Limiter::new(core::UPLOADS_PER_DAY));
static REFUSED: LazyLock<Refused> = LazyLock::new(Refused::default);
static PENDING: LazyLock<Mutex<HashMap<u64, Problem>>> = LazyLock::new(|| Mutex::new(HashMap::new()));
static NEXT: AtomicU64 = AtomicU64::new(1);
/// The problem the report window shows (0 = by hand, or no window).
static SHOWN: AtomicU64 = AtomicU64::new(0);
static APP: OnceLock<AppHandle> = OnceLock::new();

/// First thing in `main`: a panic leaves `crash.json` for the next launch.
pub fn install_panic_hook() {
    let crash = core::crash_path();
    let previous = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let (message, location) = core::panic_parts(info);
        core::write_crash(&crash, &message, &location);
        previous(info);
    }));
}

/// In `setup`: from now on problems can be asked about. A crash of the last run is asked
/// about once the capsule and tray are up.
pub fn init(app: &AppHandle) {
    let _ = APP.set(app.clone());
    log::write("app", &format!("DW Bar {} on {}", env!("CARGO_PKG_VERSION"), core::os_version()));
    if let Some(problem) = core::take_crash(&core::crash_path()) {
        std::thread::spawn(move || {
            std::thread::sleep(std::time::Duration::from_secs(8));
            handle(problem);
        });
    }
}

/// Something went wrong: log it and maybe ask whether to report it.
pub fn error(kind: &str, code: &str, message: &str) {
    log::write(kind, message);
    handle(Problem::new(kind, code, message, log::tail(REPORT_LINES).join("\n")));
}

fn handle(problem: Problem) {
    let Some(app) = APP.get() else { return };
    if !ASK.allow(&problem.sig(), core::now_ms()) {
        unanswered(app, problem);
        return;
    }
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    PENDING.lock().unwrap().insert(id, problem);
    open_window(app, id);
    let app = app.clone();
    std::thread::spawn(move || {
        std::thread::sleep(core::ANSWER_WAIT);
        let left = PENDING.lock().unwrap().remove(&id);
        if let Some(problem) = left {
            unanswered(&app, problem);
        }
    });
}

/// Nobody said yes or no: send it without the email when the setting is on, unless the same
/// problem was answered 「不用」 today.
fn unanswered(app: &AppHandle, problem: Problem) {
    let auto = app.state::<AppState>().inner.lock().unwrap().config.auto_report;
    if !auto || REFUSED.has(&problem.sig(), core::now_ms()) || !UPLOADS.allow(&problem.sig(), core::now_ms()) {
        return;
    }
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        if let Err(e) = upload(&app, &problem, "", "").await {
            log::write("report", &format!("anonymous report failed: {e}"));
        }
    });
}

async fn upload(app: &AppHandle, problem: &Problem, description: &str, email: &str) -> Result<(), String> {
    let lang = app.state::<AppState>().inner.lock().unwrap().ui_lang.clone();
    let device = crate::cloud::identity().report_id();
    let os = core::os_version();
    let ctx = core::Context { platform: dwbar_core::cloud::os(), device: &device, version: env!("CARGO_PKG_VERSION"), os: &os, lang: &lang };
    let body = core::payload(&ctx, problem, description, email);
    let result = crate::cloud::post_report(body).await;
    log::write("report", if result.is_ok() { "report sent" } else { "report failed" });
    result
}

// ───────────────────────── the report window ─────────────────────────

/// Open (or bring up) the report window for problem `id` (0 = reported by hand).
pub fn open_window(app: &AppHandle, id: u64) {
    if let Some(win) = app.get_webview_window(REPORT) {
        let _ = win.emit("report-open", id);
        let _ = win.unminimize();
        let _ = win.show();
        let _ = win.set_focus();
        return;
    }
    let app = app.clone();
    crate::off_ui_thread(move || {
        let title = crate::i18n::tr(&app.state::<AppState>().inner.lock().unwrap().ui_lang, "回報問題");
        let built = WebviewWindowBuilder::new(&app, REPORT, WebviewUrl::App(format!("report.html#{id}").into()))
            .title(title)
            .inner_size(460.0, 460.0)
            .min_inner_size(400.0, 380.0)
            .resizable(true)
            .always_on_top(true)
            .center()
            .build();
        if let Err(e) = built {
            log::write("report", &format!("report window failed: {e}"));
        }
    });
}

#[derive(Serialize)]
pub struct Pending {
    /// 0 = reported by hand (or the question ran out).
    pub id: u64,
    pub kind: String,
    pub message: String,
    /// The signed-in account's email, offered as an opt-in.
    pub email: Option<String>,
}

/// What the report window shows for `id`.
pub fn pending(id: u64) -> Pending {
    SHOWN.store(id, Ordering::Relaxed);
    let email = crate::cloud::account_email();
    match PENDING.lock().unwrap().get(&id) {
        Some(p) => Pending { id, kind: p.kind.clone(), message: p.message.clone(), email },
        None => Pending { id: 0, kind: "manual".into(), message: String::new(), email },
    }
}

/// 回報 / 送出. `with_email`: the user ticked "附上我的帳號 email".
pub async fn send(app: &AppHandle, id: u64, description: String, with_email: bool) -> Result<(), String> {
    let problem = PENDING
        .lock()
        .unwrap()
        .remove(&id)
        .unwrap_or_else(|| Problem::new("manual", "user", "", log::tail(REPORT_LINES).join("\n")));
    let email = if with_email { crate::cloud::account_email().unwrap_or_default() } else { String::new() };
    upload(app, &problem, &description, &email).await
}

/// 不用: nothing is sent.
pub fn dismiss(id: u64) {
    if let Some(problem) = PENDING.lock().unwrap().remove(&id) {
        REFUSED.add(&problem.sig(), core::now_ms());
    }
}

/// The report window is gone. Closed without an answer, it counts as 不用.
pub fn closed() {
    dismiss(SHOWN.swap(0, Ordering::Relaxed));
}
