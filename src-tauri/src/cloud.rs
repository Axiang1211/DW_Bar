//! DW Bar account (2.0.1): sign in with Google / Apple in the browser, upload this computer's
//! usage + battery + Bluetooth batteries after every refresh (on change, plus a heartbeat
//! every 30 minutes), and read the other devices of the account (`/api/state`) when the
//! usage panel opens and every 5 minutes. The logic lives in `dwbar_core::cloud`; this file
//! only does the HTTP calls and keeps the state the pages see.
use crate::state::AppState;
use dwbar_core::cloud::{
    api::{self, AccountInfo, ApiError, StateResponse},
    auth::{self, Session},
    snapshot::{self, UploadClock},
    Identity, BASE,
};
use dwbar_core::log;
use reqwest::Method;
use serde::Serialize;
use std::sync::{
    atomic::{AtomicBool, AtomicI64, AtomicU32, Ordering},
    LazyLock, Mutex,
};
use std::time::Duration;
use tauri::{AppHandle, Manager};

/// `/api/state` at least this often while signed in.
const STATE_EVERY_SECS: i64 = 5 * 60;
/// Opening the panel reads `/api/state` again only when the last read is older than this.
const STATE_ON_OPEN_SECS: i64 = 15;

/// What the settings page shows. No tokens.
#[derive(Clone, Debug, Default, Serialize)]
pub struct Status {
    pub signed_in: bool,
    pub email: Option<String>,
    /// How this computer signed in: "google" / "apple".
    pub method: Option<String>,
    /// Every sign-in the account has used.
    pub providers: Vec<String>,
    pub device_id: String,
    pub device_name: String,
    /// "google" / "apple" while the browser sign-in is under way.
    pub signing_in: Option<String>,
    /// Code of the last sign-in / account problem (the page translates it).
    pub error: Option<String>,
    /// Unix seconds of the last successful upload.
    pub uploaded: Option<i64>,
    pub sync_error: Option<String>,
    /// For the salted AI-account hashes; not shown.
    #[serde(skip)]
    pub account_id: String,
}

static SESSION: Mutex<Option<Session>> = Mutex::new(None);
static IDENTITY: LazyLock<Identity> = LazyLock::new(Identity::load);
/// One token refresh at a time: the refresh token rotates, and reusing an old one ends the session.
static REFRESH: LazyLock<tauri::async_runtime::Mutex<()>> = LazyLock::new(|| tauri::async_runtime::Mutex::new(()));
static CLOCK: Mutex<UploadClock> = Mutex::new(UploadClock::new());
static CANCEL: AtomicBool = AtomicBool::new(false);
static SIGNING_IN: AtomicBool = AtomicBool::new(false);
/// A quota refresh has finished at least once since start (nothing to upload before that).
static REFRESHED: AtomicBool = AtomicBool::new(false);
/// Unix seconds of the last `/api/state` attempt.
static LAST_STATE: AtomicI64 = AtomicI64::new(0);
/// Upload failures in a row that look like the server's fault (reported at 3).
static FAILS: AtomicU32 = AtomicU32::new(0);

fn now() -> i64 {
    dwbar_core::now()
}

/// This computer as the account knows it.
pub fn identity() -> &'static Identity {
    &IDENTITY
}

pub fn signed_in() -> bool {
    SESSION.lock().unwrap().is_some()
}

/// The account email, for an error report the user chose to sign.
pub fn account_email() -> Option<String> {
    SESSION.lock().unwrap().as_ref().map(|s| s.account.email.clone()).filter(|e| !e.is_empty())
}

fn current() -> Option<Session> {
    SESSION.lock().unwrap().clone()
}

fn base_status() -> Status {
    Status { device_id: IDENTITY.id.clone(), device_name: IDENTITY.name.clone(), ..Default::default() }
}

fn signed_in_status(s: &Session) -> Status {
    Status {
        signed_in: true,
        email: Some(s.account.email.clone()).filter(|e| !e.is_empty()),
        method: Some(s.method.clone()).filter(|m| !m.is_empty()),
        providers: s.account.providers.clone(),
        account_id: s.account.id.clone(),
        ..base_status()
    }
}

fn update_status(app: &AppHandle, f: impl FnOnce(&mut Status)) {
    {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        f(&mut s.cloud);
    }
    crate::broadcast(app);
}

// ───────────────────────── HTTP ─────────────────────────

fn client(timeout: Duration) -> Result<reqwest::Client, ApiError> {
    if rustls::crypto::CryptoProvider::get_default().is_none() {
        let _ = rustls::crypto::ring::default_provider().install_default();
    }
    reqwest::Client::builder()
        .user_agent(concat!("DWBar/", env!("CARGO_PKG_VERSION")))
        .timeout(timeout)
        .build()
        .map_err(|e| ApiError::Network(e.to_string()))
}

struct Answer {
    status: u16,
    body: String,
}

async fn send(method: Method, path: &str, token: Option<&str>, body: Option<Vec<u8>>) -> Result<Answer, ApiError> {
    let mut req = client(Duration::from_secs(20))?.request(method, format!("{BASE}{path}"));
    if let Some(token) = token {
        req = req.bearer_auth(token);
    }
    if let Some(body) = body {
        req = req.header("Content-Type", "application/json").body(body);
    }
    let r = req.send().await.map_err(|e| ApiError::Network(e.without_url().to_string()))?;
    let status = r.status().as_u16();
    let body = r.text().await.unwrap_or_default();
    Ok(Answer { status, body })
}

/// Keep new tokens, unless the session changed meanwhile (signed out / in again).
fn store_refreshed(old_refresh: &str, new: &Session) -> bool {
    let mut cur = SESSION.lock().unwrap();
    if cur.as_ref().map(|s| s.refresh.as_str()) != Some(old_refresh) {
        return false;
    }
    if let Err(e) = new.save_to(&Session::path()) {
        log::write("cloud", &format!("could not save the sign-in: {e}"));
    }
    *cur = Some(new.clone());
    true
}

/// A usable access token. `stale`: the token the server just called expired.
async fn access(app: &AppHandle, stale: Option<&str>) -> Result<String, ApiError> {
    let _one_at_a_time = REFRESH.lock().await;
    let s = current().ok_or(ApiError::SignedOut)?;
    let usable = match stale {
        // Someone else refreshed while this call waited.
        Some(old) => s.access != old,
        None => s.access_valid(now()),
    };
    if usable {
        return Ok(s.access);
    }
    let a = send(Method::POST, "/api/auth/refresh", None, Some(s.refresh_body())).await?;
    match api::classify_token(a.status, &a.body) {
        Ok(()) => {
            let new = s.refreshed(&a.body)?;
            if !store_refreshed(&s.refresh, &new) {
                return Err(ApiError::SignedOut);
            }
            Ok(new.access)
        }
        Err(ApiError::SignedOut) => {
            log::write("cloud", "the session ended on the server");
            signed_out_locally(app, Some("signed_out"));
            Err(ApiError::SignedOut)
        }
        Err(e) => Err(e),
    }
}

/// An authenticated call; refreshes once on `expired`, signs out on `signed_out`.
pub(crate) async fn authed(app: &AppHandle, method: Method, path: &str, body: Option<Vec<u8>>) -> Result<String, ApiError> {
    let token = access(app, None).await?;
    let a = send(method.clone(), path, Some(&token), body.clone()).await?;
    let result = match api::classify(a.status, &a.body) {
        Ok(()) => Ok(a.body),
        Err(ApiError::Expired) => {
            let token = access(app, Some(&token)).await?;
            let a = send(method, path, Some(&token), body).await?;
            api::classify(a.status, &a.body).map(|_| a.body)
        }
        Err(e) => Err(e),
    };
    if matches!(result, Err(ApiError::SignedOut)) && current().is_some() {
        signed_out_locally(app, Some("signed_out"));
    }
    result
}

/// Send an error report (no account needed). The body comes from `dwbar_core::report::payload`.
pub async fn post_report(body: Vec<u8>) -> Result<(), String> {
    let c = client(Duration::from_secs(30)).map_err(|e| e.to_string())?;
    let r = c
        .post(format!("{BASE}/api/report"))
        .header("Content-Type", "application/json")
        .body(body)
        .send()
        .await
        .map_err(|e| format!("network: {}", e.without_url()))?;
    if r.status().is_success() {
        Ok(())
    } else {
        Err(format!("http {}", r.status().as_u16()))
    }
}

// ───────────────────────── start / sign-in / sign-out ─────────────────────────

/// At start: load the saved sign-in and start the upload / read loop.
pub fn init(app: &AppHandle) {
    let session = Session::load_from(&Session::path());
    let status = session.as_ref().map(signed_in_status).unwrap_or_else(base_status);
    let was_signed_in = session.is_some();
    *SESSION.lock().unwrap() = session;
    app.state::<AppState>().inner.lock().unwrap().cloud = status;
    start_thread(app);
    if was_signed_in {
        let app = app.clone();
        tauri::async_runtime::spawn(async move {
            fetch_account(&app).await;
            fetch_state(&app).await;
            crate::widgets::pull(&app).await;
        });
    }
}

/// Open the browser to sign in with `provider` and wait for it to come back.
pub async fn sign_in(app: &AppHandle, provider: &str) -> Result<(), String> {
    if !auth::PROVIDERS.contains(&provider) {
        return Err("bad_provider".into());
    }
    if SIGNING_IN.swap(true, Ordering::SeqCst) {
        return Err("busy".into());
    }
    CANCEL.store(false, Ordering::SeqCst);
    update_status(app, |s| {
        s.signing_in = Some(provider.to_string());
        s.error = None;
    });
    let result = run_sign_in(app, provider).await;
    SIGNING_IN.store(false, Ordering::SeqCst);
    match result {
        Ok(session) => {
            log::write("cloud", &format!("signed in with {provider}"));
            *SESSION.lock().unwrap() = Some(session.clone());
            CLOCK.lock().unwrap().reset();
            FAILS.store(0, Ordering::SeqCst);
            {
                let state = app.state::<AppState>();
                let mut s = state.inner.lock().unwrap();
                s.cloud = signed_in_status(&session);
                s.remote = None;
            }
            crate::broadcast(app);
            if let Some(win) = app.get_webview_window(crate::SETTINGS) {
                let _ = win.set_focus();
            }
            if REFRESHED.load(Ordering::SeqCst) {
                sync(app, true);
            }
            let app = app.clone();
            tauri::async_runtime::spawn(async move {
                fetch_state(&app).await;
                // The widget list: the account's, merged with what this computer made signed out.
                crate::widgets::pull(&app).await;
            });
            Ok(())
        }
        Err(code) => {
            log::write("cloud", &format!("sign-in with {provider} did not finish: {code}"));
            update_status(app, |s| {
                s.signing_in = None;
                s.error = (code != "cancelled").then(|| code.clone());
            });
            let expected = ["cancelled", "timeout", "network", "not_configured", "access_denied", "busy", "browser"];
            if !expected.contains(&code.as_str()) {
                crate::report::error("signin", &format!("signin.{code}"), &format!("{provider} sign-in failed: {code}"));
            }
            Err(code)
        }
    }
}

async fn run_sign_in(app: &AppHandle, provider: &str) -> Result<Session, String> {
    let lb = auth::Loopback::bind().map_err(|e| {
        log::write("cloud", &format!("loopback listener: {e}"));
        "network".to_string()
    })?;
    let state = auth::new_state();
    let url = auth::start_url(BASE, provider, lb.port(), &state);
    if !dwbar_core::cloud::open_url(&url) {
        return Err("browser".into());
    }
    let lang = app.state::<AppState>().inner.lock().unwrap().ui_lang.clone();
    let ok_page = crate::i18n::tr(&lang, "可以回到 DW Bar 了");
    let fail_page = crate::i18n::tr(&lang, "登入沒有完成，可以關閉這個分頁，回到 DW Bar 再試一次。");
    let code = tauri::async_runtime::spawn_blocking(move || lb.wait(&state, ok_page, fail_page, auth::SIGN_IN_TIMEOUT, &CANCEL))
        .await
        .map_err(|_| "network".to_string())??;
    let a = send(Method::POST, "/api/auth/exchange", None, Some(auth::exchange_body(&code, &IDENTITY)))
        .await
        .map_err(|e| e.code())?;
    api::classify_token(a.status, &a.body).map_err(|e| e.code())?;
    let session = Session::from_body(&a.body, provider).map_err(|e| e.code())?;
    session.save_to(&Session::path()).map_err(|e| {
        log::write("cloud", &format!("could not save the sign-in: {e}"));
        "save".to_string()
    })?;
    Ok(session)
}

/// The 取消 button while the browser sign-in runs.
pub fn cancel_sign_in() {
    CANCEL.store(true, Ordering::SeqCst);
}

/// Forget the sign-in on this computer (the server side is done by the caller).
fn signed_out_locally(app: &AppHandle, reason: Option<&str>) {
    *SESSION.lock().unwrap() = None;
    Session::delete_at(&Session::path());
    CLOCK.lock().unwrap().reset();
    {
        let state = app.state::<AppState>();
        let mut s = state.inner.lock().unwrap();
        s.cloud = Status { error: reason.map(str::to_owned), ..base_status() };
        s.remote = None;
    }
    crate::broadcast(app);
    log::write("cloud", "signed out on this computer");
}

/// 登出: end this session on the server (deletes this computer's data there) and here.
pub async fn sign_out(app: &AppHandle) {
    if current().is_some() {
        if let Ok(token) = access(app, None).await {
            if let Err(e) = send(Method::POST, "/api/auth/signout", Some(&token), None).await {
                log::write("cloud", &format!("sign-out on the server failed: {e}"));
            }
        }
    }
    signed_out_locally(app, None);
}

/// 刪除帳號: everything on the server, at once.
pub async fn delete_account(app: &AppHandle) -> Result<(), String> {
    authed(app, Method::DELETE, "/api/account", None).await.map_err(|e| e.code())?;
    log::write("cloud", "account deleted");
    signed_out_locally(app, None);
    Ok(())
}

/// Remove another device of the account (ends its session too).
pub async fn remove_device(app: &AppHandle, id: &str) -> Result<(), String> {
    let valid = !id.is_empty() && id.len() <= 64 && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_');
    if !valid || id == IDENTITY.id {
        return Err("bad_device".into());
    }
    authed(app, Method::DELETE, &format!("/api/devices/{id}"), None).await.map_err(|e| e.code())?;
    fetch_state(app).await;
    Ok(())
}

/// `GET /api/account`: keep the email and sign-in methods current.
pub async fn fetch_account(app: &AppHandle) {
    match authed(app, Method::GET, "/api/account", None).await {
        Ok(body) => {
            let Some(info) = AccountInfo::parse(&body) else { return };
            let updated = {
                let mut cur = SESSION.lock().unwrap();
                match cur.as_mut() {
                    Some(s) if s.account.id == info.id => {
                        s.account.email = info.email.clone();
                        s.account.providers = info.providers.clone();
                        Some(s.clone())
                    }
                    _ => None,
                }
            };
            if let Some(s) = updated {
                let _ = s.save_to(&Session::path());
                update_status(app, |st| {
                    st.email = Some(info.email).filter(|e| !e.is_empty());
                    st.providers = info.providers;
                });
            }
        }
        Err(e) => log::write("cloud", &format!("account read failed: {e}")),
    }
}

/// `GET /api/state`: the other devices.
pub async fn fetch_state(app: &AppHandle) {
    LAST_STATE.store(now(), Ordering::SeqCst);
    if current().is_none() {
        return;
    }
    match authed(app, Method::GET, "/api/state", None).await {
        Ok(body) => match StateResponse::parse(&body) {
            Some(st) => {
                app.state::<AppState>().inner.lock().unwrap().remote = Some((st, now()));
                crate::broadcast(app);
            }
            None => log::write("cloud", "state answer did not parse"),
        },
        Err(e) => log::write("cloud", &format!("state read failed: {e}")),
    }
}

/// The usage panel opened, or 立即更新: show the other devices as they are now.
pub fn panel_opened(app: &AppHandle) {
    if signed_in() && now() - LAST_STATE.load(Ordering::SeqCst) >= STATE_ON_OPEN_SECS {
        let app = app.clone();
        tauri::async_runtime::spawn(async move { fetch_state(&app).await });
    }
}

// ───────────────────────── upload ─────────────────────────

/// Called by the quota thread after every refresh.
pub fn after_refresh(app: &AppHandle) {
    REFRESHED.store(true, Ordering::SeqCst);
    sync(app, true);
}

/// The heartbeat must not depend on the refresh interval (which can be longer than the
/// 50-minute "online" mark): check once a minute. The same loop reads `/api/state`.
fn start_thread(app: &AppHandle) {
    let app = app.clone();
    std::thread::Builder::new()
        .name("dwbar-cloud".into())
        .spawn(move || loop {
            std::thread::sleep(Duration::from_secs(60));
            if app.state::<AppState>().inner.lock().unwrap().quitting {
                break;
            }
            if !signed_in() {
                continue;
            }
            if REFRESHED.load(Ordering::SeqCst) {
                sync(&app, false);
            }
            if now() - LAST_STATE.load(Ordering::SeqCst) >= STATE_EVERY_SECS {
                let app = app.clone();
                tauri::async_runtime::spawn(async move {
                    fetch_state(&app).await;
                    crate::widgets::pull(&app).await;
                });
            }
        })
        .ok();
}

/// Upload when the numbers changed (`changed_only`, after a refresh) or the heartbeat is due.
fn sync(app: &AppHandle, changed_only: bool) {
    let Some(session) = current() else { return };
    let t = now();
    let snap = {
        let state = app.state::<AppState>();
        let s = state.inner.lock().unwrap();
        snapshot::snapshot(&s.quotas, s.battery, &s.devices, &session.account.id, t)
    };
    let print = snapshot::fingerprint(&snap);
    {
        let mut clock = CLOCK.lock().unwrap();
        if !clock.due(&print, t, changed_only) {
            return;
        }
        clock.tried(t);
    }
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        let body = snapshot::device_body(&IDENTITY, env!("CARGO_PKG_VERSION"), &snap);
        if body.len() > 60 * 1024 {
            log::write("cloud", &format!("snapshot too large ({} bytes), not sent", body.len()));
            return;
        }
        let path = format!("/api/devices/{}", IDENTITY.id);
        match authed(&app, Method::PUT, &path, Some(body)).await {
            Ok(_) => {
                CLOCK.lock().unwrap().done(print, t);
                FAILS.store(0, Ordering::SeqCst);
                update_status(&app, |s| {
                    s.uploaded = Some(t);
                    s.sync_error = None;
                });
            }
            // Too soon after another upload, or signed out (already handled): the next tick decides.
            Err(ApiError::RateLimited) | Err(ApiError::SignedOut) => {}
            Err(e) => {
                log::write("cloud", &format!("upload failed: {e}"));
                update_status(&app, |s| s.sync_error = Some(e.code()));
                if e.reportable() && FAILS.fetch_add(1, Ordering::SeqCst) + 1 == 3 {
                    crate::report::error("sync", "sync.upload", &format!("upload: {e}"));
                }
            }
        }
    });
}
