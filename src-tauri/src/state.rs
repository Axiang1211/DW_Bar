use dwbar_core::{config::Config, layout::Rect, quota::Reading};
use serde::Serialize;
use std::sync::{mpsc::Sender, Mutex};

/// What the last placement did – shown on the diagnostics page.
#[derive(Clone, Debug, Default, Serialize)]
pub struct Placement {
    pub found_taskbar: bool,
    pub embedded: bool,
    /// Embedding was asked for but refused, so the overlay is in use.
    pub fallback: bool,
    pub visible: bool,
    pub scale: f64,
    pub centered: bool,
    pub widgets: bool,
    pub taskbar: Option<Rect>,
    pub capsule: Option<Rect>,
    /// Work area the floating HUD is placed in.
    pub work: Option<Rect>,
    /// Floating HUD (not on the taskbar).
    pub floating: bool,
}

pub struct Inner {
    pub config: Config,
    pub quotas: Vec<Reading>,
    pub refreshing: bool,
    /// Capsule size the page asked for, in logical px.
    pub capsule_width: f64,
    pub capsule_height: f64,
    pub fullscreen: bool,
    pub placement: Placement,
    pub quitting: bool,
    /// Hovered ring, in screen px, while the usage card is up.
    pub tip_anchor: Option<Rect>,
    /// Start-at-login is on, but switched off in Task Manager → Startup apps.
    pub autostart_blocked: bool,
    /// Language the pages resolved ("zh-TW" / "zh-CN" / "en"), for native text.
    pub ui_lang: String,
    pub update: crate::updates::Status,
    /// This computer's battery (laptops), read with each refresh.
    pub battery: Option<dwbar_core::battery::Battery>,
    /// Bluetooth devices that report a battery (read while a block, the settings page or the
    /// DW Bar account uses them).
    pub devices: Vec<dwbar_core::devices::Device>,
    /// DW Bar account (sign-in, uploads).
    pub cloud: crate::cloud::Status,
    /// The last `/api/state` and when it was read (local Unix seconds).
    pub remote: Option<(dwbar_core::cloud::api::StateResponse, i64)>,
    /// 小工具 (2.0.3): the widget list, as saved in `widgets.json`.
    pub widgets: dwbar_core::widgets::Doc,
    /// 番茄鐘 timers on this computer, by widget id.
    pub pomodoro: std::collections::HashMap<String, crate::widgets::PomoRun>,
}

pub struct AppState {
    pub inner: Mutex<Inner>,
    /// Wakes the quota thread for an immediate refresh.
    pub refresh_now: Mutex<Option<Sender<()>>>,
}

impl AppState {
    pub fn new(config: Config) -> Self {
        let ui_lang = crate::i18n::initial(&config.language);
        Self {
            inner: Mutex::new(Inner {
                ui_lang,
                update: Default::default(),
                battery: None,
                devices: Vec::new(),
                cloud: Default::default(),
                remote: None,
                widgets: Default::default(),
                pomodoro: Default::default(),
                config,
                quotas: Vec::new(),
                refreshing: false,
                capsule_width: 96.0,
                capsule_height: 96.0,
                fullscreen: false,
                placement: Placement::default(),
                quitting: false,
                tip_anchor: None,
                autostart_blocked: false,
            }),
            refresh_now: Mutex::new(None),
        }
    }
}

/// Everything the windows need in one payload.
#[derive(Serialize)]
pub struct Snapshot {
    pub config: Config,
    pub quotas: Vec<Reading>,
    pub refreshing: bool,
    pub fullscreen: bool,
    pub placement: Placement,
    pub version: &'static str,
    /// "windows" / "macos" / "linux": the pages hide options that don't apply.
    pub platform: &'static str,
    /// The Mac App Store version: the App Store updates it, and it can't reach other apps' tools.
    pub appstore: bool,
    /// It still needs the user's OK to read Antigravity's folder.
    pub antigravity_locked: bool,
    pub log_path: String,
    pub config_path: String,
    pub autostart_blocked: bool,
    /// Windows 11 rounds the blurred popups (8 px); Windows 10 keeps them square.
    pub round_corners: bool,
    /// App updates: this build can update itself, and where that stands.
    pub updater: bool,
    pub update: crate::updates::Status,
    /// Online reading rules in use (version), if any.
    pub rules_version: Option<u32>,
    pub battery: Option<dwbar_core::battery::Battery>,
    pub devices: Vec<dwbar_core::devices::Device>,
    /// DW Bar account.
    pub cloud: crate::cloud::Status,
    /// The account's devices and the AIs only other devices report.
    pub remote: dwbar_core::cloud::merge::RemoteView,
    pub device_name: String,
    /// 小工具 (2.0.3), and the 番茄鐘 timers running on this computer.
    pub widgets: dwbar_core::widgets::Doc,
    pub pomodoro: std::collections::HashMap<String, crate::widgets::PomoRun>,
    /// Unix ms when this snapshot was made (the pages count timers from it).
    pub now_ms: i64,
}

impl Inner {
    pub fn snapshot(&self) -> Snapshot {
        use dwbar_core::cloud::merge;
        let (id, account) = (&self.cloud.device_id, &self.cloud.account_id);
        let mut remote = match (&self.remote, self.cloud.signed_in) {
            (Some((state, at)), true) => merge::view(Some(state), *at, id, account, &self.quotas, dwbar_core::now()),
            _ => Default::default(),
        };
        let quotas = merge::stand_in(&self.quotas, &mut remote, account);
        Snapshot {
            config: self.config.clone(),
            quotas,
            refreshing: self.refreshing,
            fullscreen: self.fullscreen,
            placement: self.placement.clone(),
            version: env!("CARGO_PKG_VERSION"),
            platform: std::env::consts::OS,
            appstore: cfg!(feature = "appstore"),
            antigravity_locked: dwbar_core::quota::antigravity::needs_permission(),
            log_path: dwbar_core::log::path().display().to_string(),
            config_path: Config::path().display().to_string(),
            autostart_blocked: self.autostart_blocked && self.config.autostart,
            round_corners: round_corners(),
            updater: crate::updates::supported(),
            update: self.update.clone(),
            rules_version: dwbar_core::quota::rules::version(),
            battery: self.battery,
            devices: self.devices.clone(),
            cloud: self.cloud.clone(),
            remote,
            device_name: dwbar_core::cloud::device_name(),
            widgets: self.widgets.clone(),
            pomodoro: self.pomodoro.clone(),
            now_ms: crate::widgets::now_ms(),
        }
    }
}

fn round_corners() -> bool {
    #[cfg(windows)]
    {
        static WIN11: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
        *WIN11.get_or_init(dwbar_core::win::taskbar::is_windows_11)
    }
    #[cfg(not(windows))]
    true
}
