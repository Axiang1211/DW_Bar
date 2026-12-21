//! Settings, saved as `%LOCALAPPDATA%\DWBar\config.json`.
//! Unknown or missing fields fall back to defaults, so old files keep loading.
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    fs,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU64, Ordering},
        Mutex,
    },
};

/// One save at a time, so two threads never race on the temp file or the rename.
static SAVE_LOCK: Mutex<()> = Mutex::new(());
/// Makes every temp file name unique within this process.
static TMP_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Where on the taskbar the capsule sits.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum Slot {
    /// Windows-widgets rule (recommended): centred taskbar → far left; left-aligned → next to the tray.
    #[default]
    Auto,
    /// Always the far left of the taskbar.
    Left,
    /// Always just left of the system tray.
    Tray,
}

/// The 9-grid position: the centre cell is the taskbar, the other eight make the
/// capsule a floating HUD at that edge or corner of the screen.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
pub enum Position {
    #[serde(rename = "tl")]
    TopLeft,
    #[serde(rename = "t")]
    Top,
    #[serde(rename = "tr")]
    TopRight,
    #[serde(rename = "l")]
    Left,
    #[default]
    #[serde(rename = "taskbar")]
    Taskbar,
    #[serde(rename = "r")]
    Right,
    #[serde(rename = "bl")]
    BottomLeft,
    #[serde(rename = "b")]
    Bottom,
    #[serde(rename = "br")]
    BottomRight,
}

impl Position {
    /// Left / right edges stack vertically; everything else is horizontal.
    pub fn vertical(self) -> bool {
        matches!(self, Position::Left | Position::Right)
    }
    /// Corners collapse to a single ring until clicked.
    pub fn corner(self) -> bool {
        matches!(self, Position::TopLeft | Position::TopRight | Position::BottomLeft | Position::BottomRight)
    }
}

/// How the capsule window is attached.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum Attach {
    /// Child window of `Shell_TrayWnd` (plan A). Moves and hides with the taskbar.
    #[default]
    Embed,
    /// Top-most tool window drawn over the taskbar. Fallback when embedding misbehaves.
    Overlay,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum Theme {
    #[default]
    Auto,
    Dark,
    Light,
}

/// Background of the panel, hover card and capsule (外觀 → 背景材質).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Material {
    /// default / frosted (毛玻璃) / liquid (液態玻璃) / color / gradient / metal.
    pub kind: String,
    /// `color`: the colour, `#rrggbb`.
    pub color: String,
    /// `color` and `gradient`: 20..=100 %. Below 95 the desktop behind is blurred.
    pub opacity: u8,
    /// `gradient`: preset id, or "custom" for `colors` + `angle`.
    pub gradient: String,
    pub colors: [String; 2],
    pub angle: u16,
    /// `metal`: silver / gold / rose / titanium / holo.
    pub metal: String,
    /// `frosted` / `liquid`: how strong the glass tint is, 0..=80 % (lower = clearer).
    pub tint: u8,
}

impl Default for Material {
    fn default() -> Self {
        Self {
            kind: "default".into(),
            color: "#3d8bff".into(),
            opacity: 85,
            gradient: "aurora".into(),
            colors: ["#5b8cff".into(), "#c86bff".into()],
            angle: 135,
            metal: "silver".into(),
            tint: 20,
        }
    }
}

/// What the OS should draw behind a material (the page draws the rest).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Backdrop {
    None,
    /// Plain blur, no grain.
    Blur,
    /// Acrylic: blur + grain, frosted glass.
    Acrylic,
}

impl Material {
    pub fn backdrop(&self) -> Backdrop {
        match self.kind.as_str() {
            // Plain blur keeps the desktop's colours; acrylic adds a grey haze and grain.
            "frosted" => Backdrop::Blur,
            // Liquid glass stays clear: the page draws the rim and refraction only.
            "color" | "gradient" if self.opacity < 95 => Backdrop::Blur,
            _ => Backdrop::None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct AgentConfig {
    pub enabled: bool,
    /// The user linked an account inside DW Bar (claude.ai / chatgpt.com).
    pub connected: bool,
    /// Full path to the CLI when it is not on PATH (`claude.exe`, `codex.cmd`, …).
    pub custom_path: Option<String>,
}

impl Default for AgentConfig {
    fn default() -> Self {
        Self { enabled: true, connected: false, custom_path: None }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Config {
    /// Settings format version, for one-time migrations. Missing (older files) = 0.
    #[serde(default)]
    pub version: u32,
    /// 9-grid position (taskbar or a floating edge / corner).
    pub position: Position,
    /// Where on the taskbar, when `position` is the taskbar.
    pub slot: Slot,
    pub attach: Attach,
    /// Extra horizontal offset in logical px (e.g. to clear the widgets button).
    pub offset_x: i32,
    pub theme: Theme,
    /// Show "%" next to rings. Off = icon only, as in the prototype.
    pub show_percent: bool,
    /// Show this computer's battery in the capsule (laptops only).
    pub show_battery: bool,
    /// Logo style inside the rings: mono / neon / acrylic / pixel / color.
    pub icon_style: String,
    /// How each AI's usage is drawn: "ring" (rings) or "battery" (iPhone / Mac battery).
    pub gauge_style: String,
    /// Background of the panel, hover card and capsule.
    pub material: Material,
    /// UI language: auto (follow the system) / zh-TW / zh-CN / en.
    pub language: String,
    /// Hide while a fullscreen app, game or presentation is in front.
    pub hide_fullscreen: bool,
    /// Windows (2.0.4): when AirPods or Beats connect, show the left / right / case batteries
    /// in a pop-up at the bottom of the screen, like a phone does.
    pub pods_popup: bool,
    /// Minutes between quota refreshes (clamped 2..=60).
    pub refresh_minutes: u32,
    pub autostart: bool,
    /// Download and install new versions automatically (installer / DMG versions).
    pub auto_update: bool,
    pub claude: AgentConfig,
    pub codex: AgentConfig,
    pub gemini: AgentConfig,
    pub cursor: AgentConfig,
    pub windsurf: AgentConfig,
    pub deepseek: AgentConfig,
    pub antigravity: AgentConfig,
    /// Upload error reports anonymously when the "要回報這個問題嗎？" prompt is not answered
    /// (or the same problem was already asked about twice today).
    pub auto_report: bool,
    /// 自訂工作列: which blocks the capsule shows, in what order, and how each looks.
    pub bar: BarLayout,
    /// 桌面浮動小卡 (2.0.3): widgets placed on this computer's desktop, one window each.
    pub cards: Vec<CardConfig>,
}

/// One desktop card (`card-<id>` window) — local to this computer, never synced.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct CardConfig {
    /// The widget's id.
    pub id: String,
    /// Top-left corner, logical px (screen coordinates).
    pub x: i32,
    pub y: i32,
    /// Size, logical px.
    pub w: u32,
    pub h: u32,
    /// Locked: can't be dragged.
    pub locked: bool,
    /// 30..=100 %.
    pub opacity: u8,
}

impl Default for CardConfig {
    fn default() -> Self {
        Self { id: String::new(), x: 0, y: 0, w: 300, h: 180, locked: false, opacity: 100 }
    }
}

/// Most desktop cards kept.
pub const CARDS_MAX: usize = 40;

/// The capsule's own layout. While `custom` is off the built-in one is used (this
/// computer's battery, then every detected AI), so nothing changes until the user edits it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct BarLayout {
    pub custom: bool,
    pub items: Vec<BarItem>,
}

/// One block of the capsule.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct BarItem {
    /// "device" (a battery), "ai" (an AI's usage), "logo" (a picture only),
    /// "split" (end this capsule and start another one next to it),
    /// "widget" (a saved 小工具: countdown, code, clock, pomodoro or progress — 2.0.3) or
    /// "divider" (a thin vertical line inside the capsule — 2.0.3).
    pub kind: String,
    /// device: "this" (this computer) or a [`crate::devices::Device`] id; ai: the agent id;
    /// widget: the widget id (see [`crate::widgets`]).
    pub id: String,
    /// The picture in the middle: "auto" (the device glyph / official icon / DW Bar logo),
    /// "letter", "custom" (`image`), "none", or a glyph ("monitor", "laptop", "phone",
    /// "headphones", "mouse", "keyboard", "gamepad").
    pub icon: String,
    /// `icon` = "custom": a small picture as a data: URL (the settings page shrinks it).
    pub image: String,
    /// The number beside it: "follow" (the 顯示百分比 switch), "on", "weekly" (AIs) or "off".
    pub number: String,
    /// The ring (or battery) around the picture.
    pub ring: bool,
    /// Devices: the charging badge.
    pub charging: bool,
    /// Text after the number; empty = none.
    pub label: String,
    /// Devices: the name last seen, shown while the device is not connected.
    pub name: String,
}

impl Default for BarItem {
    fn default() -> Self {
        Self {
            kind: "ai".into(),
            id: String::new(),
            icon: "auto".into(),
            image: String::new(),
            number: "follow".into(),
            ring: true,
            charging: true,
            label: String::new(),
            name: String::new(),
        }
    }
}

impl BarLayout {
    /// A block shows a Bluetooth device, so its battery has to be read.
    pub fn uses_devices(&self) -> bool {
        self.custom && self.items.iter().any(|i| i.kind == "device" && i.id != "this")
    }
}

/// Most blocks one capsule row may hold, and the largest custom picture kept.
pub const BAR_MAX_ITEMS: usize = 40;
pub const BAR_MAX_IMAGE: usize = 256 * 1024;

/// Current settings format (bumped when a one-time migration is needed).
/// 2 (DW Bar 2.0.1): the iPhone QR pairing (`phone`) is gone; the DW Bar account replaces it.
pub const CONFIG_VERSION: u32 = 2;

/// Every AI DW Bar knows, in display order.
pub const AGENTS: [&str; 7] = ["claude", "codex", "gemini", "antigravity", "cursor", "windsurf", "deepseek"];

impl Default for Config {
    fn default() -> Self {
        Self {
            version: CONFIG_VERSION,
            position: Position::Taskbar,
            slot: Slot::Auto,
            attach: Attach::Embed,
            offset_x: 0,
            theme: Theme::Auto,
            show_percent: false,
            show_battery: true,
            icon_style: "mono".into(),
            gauge_style: "ring".into(),
            material: Material::default(),
            language: "auto".into(),
            hide_fullscreen: true,
            pods_popup: true,
            refresh_minutes: 5,
            autostart: false,
            auto_update: true,
            claude: AgentConfig::default(),
            codex: AgentConfig::default(),
            gemini: AgentConfig::default(),
            cursor: AgentConfig::default(),
            windsurf: AgentConfig::default(),
            deepseek: AgentConfig::default(),
            antigravity: AgentConfig::default(),
            auto_report: true,
            bar: BarLayout::default(),
            cards: Vec::new(),
        }
    }
}

impl Config {
    pub fn path() -> PathBuf {
        crate::data_dir().join("config.json")
    }

    pub fn load() -> Self {
        Self::load_from(&Self::path())
    }

    /// Read `path`. A file that no longer parses as a whole (one bad field, say) is copied to
    /// `config.bad.json`, then every field that still parses is kept on top of the defaults,
    /// so the linked accounts and the capsule layout survive the next save.
    pub fn load_from(path: &Path) -> Self {
        let mut config = match fs::read_to_string(path) {
            Ok(text) => match serde_json::from_str::<Config>(&text) {
                Ok(c) => c,
                Err(e) => {
                    let backup = path.with_file_name("config.bad.json");
                    let _ = fs::write(&backup, &text);
                    crate::log::write("config", &format!("config.json did not parse ({e}); kept a copy as config.bad.json"));
                    serde_json::from_str::<Value>(&text).map(|v| Self::salvage(&v)).unwrap_or_default()
                }
            },
            Err(_) => Config::default(),
        };
        config.migrate();
        config.clamp();
        config
    }

    /// Defaults, overlaid field by field (recursively) with every value of `file` that
    /// still makes a valid config.
    fn salvage(file: &Value) -> Self {
        let Ok(mut root) = serde_json::to_value(Config::default()) else {
            return Config::default();
        };
        if file.is_object() {
            salvage_into(&mut root, &mut Vec::new(), file);
        }
        serde_json::from_value(root).unwrap_or_default()
    }

    /// One-time upgrades of files written by older versions. (Version 1's `phone` pairing is
    /// simply not read any more: unknown keys are ignored, and the next save drops it.)
    pub fn migrate(&mut self) {
        self.version = CONFIG_VERSION;
    }

    pub fn save(&self) -> std::io::Result<()> {
        self.save_to(&Self::path())
    }

    pub fn save_to(&self, path: &Path) -> std::io::Result<()> {
        let body = serde_json::to_vec_pretty(self).map_err(std::io::Error::other)?;
        write_atomic(path, &body)
    }

    pub fn agent(&self, id: &str) -> &AgentConfig {
        match id {
            "claude" => &self.claude,
            "codex" => &self.codex,
            "gemini" => &self.gemini,
            "cursor" => &self.cursor,
            "windsurf" => &self.windsurf,
            "antigravity" => &self.antigravity,
            _ => &self.deepseek,
        }
    }

    pub fn agent_mut(&mut self, id: &str) -> &mut AgentConfig {
        match id {
            "claude" => &mut self.claude,
            "codex" => &mut self.codex,
            "gemini" => &mut self.gemini,
            "cursor" => &mut self.cursor,
            "windsurf" => &mut self.windsurf,
            "antigravity" => &mut self.antigravity,
            _ => &mut self.deepseek,
        }
    }

    pub fn clamp(&mut self) {
        self.refresh_minutes = self.refresh_minutes.clamp(2, 60);
        self.offset_x = self.offset_x.clamp(-2000, 2000);
        self.material.opacity = self.material.opacity.clamp(20, 100);
        self.material.angle %= 360;
        self.material.tint = self.material.tint.min(80);
        self.bar.items.truncate(BAR_MAX_ITEMS);
        for item in &mut self.bar.items {
            if !matches!(item.kind.as_str(), "device" | "ai" | "logo" | "split" | "widget" | "divider") {
                item.kind = "logo".into();
            }
            if item.image.len() > BAR_MAX_IMAGE || !item.image.starts_with("data:image/") {
                item.image.clear();
            }
            if item.label.chars().count() > 24 {
                item.label = item.label.chars().take(24).collect();
            }
            if item.name.chars().count() > 64 {
                item.name = item.name.chars().take(64).collect();
            }
        }
        let mut seen = std::collections::HashSet::new();
        self.cards.retain(|c| crate::widgets::valid_id(&c.id) && seen.insert(c.id.clone()));
        self.cards.truncate(CARDS_MAX);
        for c in &mut self.cards {
            c.opacity = c.opacity.clamp(30, 100);
            c.w = c.w.clamp(140, 900);
            c.h = c.h.clamp(90, 900);
            c.x = c.x.clamp(-20_000, 20_000);
            c.y = c.y.clamp(-20_000, 20_000);
        }
    }
}

/// Write `body` to `path` all at once (also used for `widgets.json`).
pub fn write_atomic(path: &Path, body: &[u8]) -> std::io::Result<()> {
    let _guard = SAVE_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir)?;
    }
    // Write-then-rename so a crash never leaves half a file; a unique temp name so
    // two writers (or two DW Bar processes) never clobber each other's temp file.
    let n = TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    let name = path.file_name().and_then(|s| s.to_str()).unwrap_or("config.json");
    let tmp = path.with_file_name(format!("{name}.{}.{n}.tmp", std::process::id()));
    if let Err(e) = fs::write(&tmp, body) {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    fs::rename(&tmp, path).inspect_err(|_| {
        let _ = fs::remove_file(&tmp);
    })
}

/// The object at `path` inside `root` (created as needed).
fn object_at<'a>(root: &'a mut Value, path: &[String]) -> Option<&'a mut serde_json::Map<String, Value>> {
    let mut cur = root;
    for key in path {
        cur = cur.as_object_mut()?.entry(key.clone()).or_insert_with(|| Value::Object(Default::default()));
    }
    cur.as_object_mut()
}

/// Copy each field of `file` into `root` at `path`, keeping it only while the whole of
/// `root` still deserialises as a [`Config`]. Objects are merged one field at a time.
fn salvage_into(root: &mut Value, path: &mut Vec<String>, file: &Value) {
    let Some(map) = file.as_object() else { return };
    for (key, value) in map {
        let old = object_at(root, path).and_then(|o| o.get(key).cloned());
        if value.is_object() && old.as_ref().is_some_and(Value::is_object) {
            path.push(key.clone());
            salvage_into(root, path, value);
            path.pop();
            continue;
        }
        if let Some(o) = object_at(root, path) {
            o.insert(key.clone(), value.clone());
        }
        if serde_json::from_value::<Config>(root.clone()).is_err() {
            if let Some(o) = object_at(root, path) {
                match old {
                    Some(v) => o.insert(key.clone(), v),
                    None => o.remove(key),
                };
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("dwbar-config-{tag}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn one_bad_field_keeps_the_rest() {
        let dir = temp_dir("bad");
        let path = dir.join("config.json");
        let text = r#"{"slot":"tray","theme":"purple","refresh_minutes":"ten","auto_report":false,
            "bar":{"custom":true,"items":[{"kind":"ai","id":"claude"}],"extra":1},
            "claude":{"enabled":false,"connected":true},"codex":{"connected":"yes"}}"#;
        fs::write(&path, text).unwrap();
        let c = Config::load_from(&path);
        assert_eq!(c.slot, Slot::Tray);
        assert_eq!(c.theme, Theme::Auto);
        assert_eq!(c.refresh_minutes, 5);
        assert!(!c.auto_report);
        assert!(c.bar.custom);
        assert_eq!(c.bar.items[0].id, "claude");
        assert!(!c.claude.enabled && c.claude.connected);
        assert!(!c.codex.connected);
        assert_eq!(fs::read_to_string(dir.join("config.bad.json")).unwrap(), text);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn unreadable_json_falls_back_and_is_kept() {
        let dir = temp_dir("garbage");
        let path = dir.join("config.json");
        fs::write(&path, "{not json").unwrap();
        assert_eq!(Config::load_from(&path).slot, Slot::Auto);
        assert!(dir.join("config.bad.json").is_file());
        // A missing file is not "bad": no backup.
        let other = temp_dir("missing");
        Config::load_from(&other.join("config.json"));
        assert!(!other.join("config.bad.json").exists());
        let _ = fs::remove_dir_all(&dir);
        let _ = fs::remove_dir_all(&other);
    }

    #[test]
    fn concurrent_saves_round_trip() {
        let dir = temp_dir("save");
        let path = dir.join("config.json");
        let threads: Vec<_> = (0..8)
            .map(|i| {
                let path = path.clone();
                std::thread::spawn(move || {
                    let c = Config { offset_x: i, ..Config::default() };
                    for _ in 0..10 {
                        c.save_to(&path).unwrap();
                    }
                })
            })
            .collect();
        for t in threads {
            t.join().unwrap();
        }
        let c = Config::load_from(&path);
        assert!((0..8).contains(&c.offset_x));
        let leftovers = fs::read_dir(&dir).unwrap().filter_map(Result::ok).filter(|e| e.path() != path).count();
        assert_eq!(leftovers, 0);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn partial_files_fill_in_defaults() {
        let c: Config = serde_json::from_str(r#"{"slot":"left","claude":{"enabled":false}}"#).unwrap();
        assert_eq!(c.slot, Slot::Left);
        assert!(!c.claude.enabled);
        assert!(c.codex.enabled);
        assert_eq!(c.refresh_minutes, 5);
        assert!(c.hide_fullscreen);
        assert!(c.pods_popup);
    }

    #[test]
    fn positions_round_trip() {
        let c: Config = serde_json::from_str(r#"{"position":"br"}"#).unwrap();
        assert_eq!(c.position, Position::BottomRight);
        assert!(c.position.corner());
        assert_eq!(Config::default().position, Position::Taskbar);
        assert_eq!(Config::default().slot, Slot::Auto);
        assert_eq!(serde_json::to_value(Position::Left).unwrap(), "l");
    }

    #[test]
    fn material_backdrop() {
        let m = |kind: &str, opacity: u8| Material { kind: kind.into(), opacity, ..Material::default() };
        assert_eq!(m("default", 85).backdrop(), Backdrop::None);
        assert_eq!(m("frosted", 85).backdrop(), Backdrop::Blur);
        assert_eq!(m("liquid", 100).backdrop(), Backdrop::None);
        assert_eq!(m("color", 60).backdrop(), Backdrop::Blur);
        assert_eq!(m("gradient", 100).backdrop(), Backdrop::None);
        assert_eq!(m("metal", 50).backdrop(), Backdrop::None);
        let old: Config = serde_json::from_str("{}").unwrap();
        assert_eq!(old.material.kind, "default");
    }

    #[test]
    fn bar_layout_defaults_and_clamp() {
        let old: Config = serde_json::from_str("{}").unwrap();
        assert!(!old.bar.custom && old.bar.items.is_empty());
        let mut c: Config = serde_json::from_str(
            r#"{"bar":{"custom":true,"items":[{"kind":"device","id":"this"},{"kind":"weird","image":"javascript:x","label":"一二三四五六七八九十一二三四五六七八九十一二三四五六"}]}}"#,
        )
        .unwrap();
        c.clamp();
        assert_eq!(c.bar.items[0].icon, "auto");
        assert!(c.bar.items[0].ring && c.bar.items[0].charging);
        assert_eq!(c.bar.items[1].kind, "logo");
        assert!(c.bar.items[1].image.is_empty());
        assert_eq!(c.bar.items[1].label.chars().count(), 24);
    }

    #[test]
    fn cards_and_new_block_kinds() {
        let old: Config = serde_json::from_str(r#"{"slot":"left"}"#).unwrap();
        assert!(old.cards.is_empty());
        let mut c: Config = serde_json::from_str(
            r#"{"bar":{"custom":true,"items":[{"kind":"widget","id":"w_1"},{"kind":"divider"}]},
               "cards":[{"id":"w_1","x":10,"y":20,"opacity":5},{"id":"w_1"},{"id":"bad id"},{"id":"w_2","w":5000}]}"#,
        )
        .unwrap();
        c.clamp();
        assert_eq!(c.bar.items[0].kind, "widget");
        assert_eq!(c.bar.items[1].kind, "divider");
        assert_eq!(c.cards.len(), 2);
        assert_eq!((c.cards[0].x, c.cards[0].y, c.cards[0].opacity, c.cards[0].w), (10, 20, 30, 300));
        assert_eq!(c.cards[1].w, 900);
    }

    #[test]
    fn old_style_key_is_ignored() {
        // Files from versions with the removed 視窗美化 feature still load in full.
        let c: Config = serde_json::from_str(
            r#"{"slot":"left","style":{"enabled":true,"target":"all","backdrop":"acrylic"},"auto_report":false}"#,
        )
        .unwrap();
        assert_eq!(c.slot, Slot::Left);
        assert!(!c.auto_report);
        let dir = std::env::temp_dir().join(format!("dwbar-style-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("config.json");
        std::fs::write(&path, r#"{"style":{"enabled":true},"show_percent":true}"#).unwrap();
        let loaded = Config::load_from(&path);
        assert!(loaded.show_percent);
        assert!(!dir.join("config.bad.json").exists());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn version_1_files_with_a_phone_pairing_still_load() {
        let dir = temp_dir("v1");
        let path = dir.join("config.json");
        std::fs::write(
            &path,
            r#"{"version":1,"slot":"tray","show_percent":true,"phone":{"enabled":true,"id":"box","key":"k","write":"w"},
               "claude":{"enabled":true,"connected":true}}"#,
        )
        .unwrap();
        let c = Config::load_from(&path);
        assert_eq!(c.version, CONFIG_VERSION);
        assert_eq!(c.slot, Slot::Tray);
        assert!(c.show_percent && c.claude.connected);
        assert!(c.auto_report, "new setting starts on");
        assert!(!dir.join("config.bad.json").exists(), "an old file is not a bad file");
        c.save_to(&path).unwrap();
        assert!(!std::fs::read_to_string(&path).unwrap().contains("\"phone\""), "the pairing is dropped on save");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn clamp_keeps_refresh_sane() {
        let mut c = Config { refresh_minutes: 0, ..Config::default() };
        c.clamp();
        assert_eq!(c.refresh_minutes, 2);
    }
}
