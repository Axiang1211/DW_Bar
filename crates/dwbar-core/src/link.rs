//! What DW Bar tells DeskD (the desktop pet) on the same computer: only how much each AI has left.
//!
//! While its 「App 之間的聯動」 switch is on, DeskD renews a permit every minute: `deskd.json` in
//! `.dreamsworld` in the user's home. With a permit DW Bar writes `dwbar.json` beside it. When the
//! switch is off, or the permit is missing or old (DeskD quit or was removed), DW Bar stops and
//! deletes its own file; it does not matter whether the folder itself is gone. The
//! file holds AI names, remaining percentages and reset times: no plan, account or balance.
//!
//! While the panel is up for DeskD, `peek` keeps saying where it and its close button really are.
//! DeskD's character walks there and writes `press` into `deskd.json`; DW Bar then presses that
//! very button. Not while the user is on the panel, and not when the panel was theirs already.
//! (Not `%LOCALAPPDATA%`: Windows gives every Store app a private copy of it.)
//!
//! On a Mac the files are in the folder the three apps share as an App Group (`GROUP`): DeskD
//! runs in the App Store sandbox and can't reach the home folder. DeskD can't scroll another
//! app's window from there either, so it writes `turn` and DW Bar moves its own list.
use crate::{
    layout::Rect,
    quota::{Period, Reading, Window},
};
use serde::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
};

/// DeskD opens this address to have the usage panel shown for a moment.
pub const SCHEME: &str = "dwbar";
pub const PEEK_URL: &str = "dwbar://peek";

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Week {
    pub left: u32,
    pub resets_at: Option<i64>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Ai {
    pub name: String,
    /// Whole percent left, the same number the panel shows (0 when the weekly limit is spent).
    pub left: u32,
    /// Unix seconds when `left` starts over.
    pub resets_at: Option<i64>,
    pub week: Option<Week>,
    /// Unix seconds: went from under 20 % back up at this moment.
    pub refilled_at: Option<i64>,
}

/// The App Group of DeskD, CopyC and DW Bar on a Mac, as in src-tauri/macos/DWBar.entitlements.
pub const GROUP: &str = "F3GFHJP3CN.top.dreamsworld.link";

/// A box on the screen: physical px on Windows, points on a Mac.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
pub struct Spot {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

impl From<Rect> for Spot {
    fn from(r: Rect) -> Self {
        Self { x: r.left, y: r.top, w: r.width(), h: r.height() }
    }
}

/// The usage panel, opened for DeskD at `at` (Unix ms), as it is now.
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
pub struct Peek {
    pub at: i64,
    #[serde(flatten)]
    pub panel: Spot,
    /// Its close button.
    pub close: Option<Spot>,
    pub open: bool,
    /// The user is using it, or had it open before: DeskD leaves it alone.
    pub hands: bool,
}

/// A box inside a window at `origin` (logical px) → on the screen.
pub fn on_screen([x, y, w, h]: [f64; 4], origin: (i32, i32), scale: f64) -> Spot {
    let px = |v: f64| (v * scale).round() as i32;
    Spot { x: origin.0 + px(x), y: origin.1 + px(y), w: px(w), h: px(h) }
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Status {
    pub v: u32,
    /// Unix ms of this write; an old one means DW Bar is not running.
    pub at: i64,
    /// A game, a film or a presentation covers the screen.
    pub fullscreen: bool,
    pub ai: Vec<Ai>,
    /// The capsule: a click on it opens the panel, so that is where DeskD's character goes.
    pub door: Option<Spot>,
    pub peek: Option<Peek>,
}

impl Status {
    /// The same news as `other`, whenever it was written.
    pub fn same(&self, other: &Status) -> bool {
        Status { at: 0, ..self.clone() } == Status { at: 0, ..other.clone() }
    }
}

/// Remaining percent, as `left()` in src/common.js: a window whose reset has passed is full.
fn left(w: &Window, now: i64) -> f64 {
    if w.resets_at.is_some_and(|t| t <= now) {
        return 100.0;
    }
    (100.0 - w.used_percent).clamp(0.0, 100.0)
}

/// Remembers the last number of each AI, to notice a refill.
#[derive(Default)]
pub struct Tracker {
    last: HashMap<String, u32>,
    refilled: HashMap<String, i64>,
}

impl Tracker {
    /// Readings older than `max_age` seconds are left out rather than repeated as news.
    pub fn read(&mut self, quotas: &[Reading], max_age: i64, now: i64) -> Vec<Ai> {
        quotas
            .iter()
            .filter(|q| q.ok && q.installed && now - q.updated <= max_age)
            .filter_map(|q| {
                let mut ai = summary(q, now)?;
                let before = self.last.insert(q.agent.clone(), ai.left);
                if before.is_some_and(|b| b < 20) && ai.left >= 80 {
                    self.refilled.insert(q.agent.clone(), now);
                }
                // Nothing older than yesterday leaves DW Bar.
                self.refilled.retain(|_, t| now - *t < 86_400);
                ai.refilled_at = self.refilled.get(&q.agent).copied();
                Some(ai)
            })
            .collect()
    }
}

/// The number the panel shows large for this AI. `None` for an AI with only a balance.
fn summary(q: &Reading, now: i64) -> Option<Ai> {
    let short = q.window(Period::FiveHour).or_else(|| q.window(Period::Day));
    let long = q.window(Period::Week).or_else(|| q.window(Period::Month));
    let mut main = short.or(long).or_else(|| q.windows.first())?;
    // The weekly limit is spent: the 5-hour number cannot be used, and the week decides.
    if let (Some(_), Some(l)) = (short, long) {
        if left(l, now) < 0.5 {
            main = l;
        }
    }
    let ahead = |w: &Window| w.resets_at.filter(|&t| t > now);
    Some(Ai {
        name: q.name.clone(),
        left: left(main, now).round() as u32,
        resets_at: ahead(main),
        week: q.window(Period::Week).map(|w| Week { left: left(w, now).round() as u32, resets_at: ahead(w) }),
        refilled_at: None,
    })
}

fn dir() -> Option<PathBuf> {
    let home = if cfg!(windows) { PathBuf::from(std::env::var_os("USERPROFILE")?) } else { crate::real_home()? };
    Some(if cfg!(target_os = "macos") {
        home.join("Library/Group Containers").join(GROUP).join("apps")
    } else {
        home.join(".dreamsworld")
    })
}

/// DeskD renews its permit every minute; one older than this (ms) no longer counts.
const PERMIT_LASTS: u64 = 150_000;

#[derive(Deserialize)]
struct Permit {
    at: i64,
    share: bool,
    /// This DeskD comes back to press the close button.
    #[serde(default)]
    closes: bool,
    #[serde(default)]
    press: Option<Press>,
    #[serde(default)]
    turn: Option<Turn>,
}

/// Whose close button DeskD pressed, and when.
#[derive(Deserialize)]
struct Press {
    app: String,
    at: i64,
}

/// DeskD's character flips through the list (Mac): how far down it is from where this panel
/// opened, in notches of a mouse wheel. A total, so nothing is lost when a write is missed.
#[derive(Deserialize)]
struct Turn {
    app: String,
    at: i64,
    by: i32,
}

/// Unreadable, old or switched off: none.
fn permit(dir: &Path, now: i64) -> Option<Permit> {
    std::fs::read(dir.join("deskd.json"))
        .ok()
        .and_then(|text| serde_json::from_slice::<Permit>(&text).ok())
        .filter(|p| p.share && now.abs_diff(p.at) <= PERMIT_LASTS)
}

fn permitted(dir: &Path, now: i64) -> bool {
    permit(dir, now).is_some()
}

/// How long the panel stays by itself (ms): longer when DeskD comes to close it, so it gets there.
pub fn stay(now: i64) -> u64 {
    dir().map_or(0, |d| stay_in(&d, now))
}
fn stay_in(dir: &Path, now: i64) -> u64 {
    if permit(dir, now).is_some_and(|p| p.closes) { 32_000 } else { 15_000 }
}

/// DeskD pressed the close button of the panel opened at `since`.
pub fn pressed(now: i64, since: i64) -> bool {
    dir().is_some_and(|d| pressed_in(&d, now, since))
}
fn pressed_in(dir: &Path, now: i64, since: i64) -> bool {
    permit(dir, now).and_then(|p| p.press).is_some_and(|p| p.app == "dwbar" && p.at >= since)
}

/// How far DeskD has turned the list of the panel opened at `since`.
pub fn turned(now: i64, since: i64) -> Option<i32> {
    dir().and_then(|d| turned_in(&d, now, since))
}
fn turned_in(dir: &Path, now: i64, since: i64) -> Option<i32> {
    permit(dir, now).and_then(|p| p.turn).filter(|t| t.app == "dwbar" && t.at >= since).map(|t| t.by.clamp(-50, 50))
}

/// DeskD is running and its link is switched on (`now` in Unix ms).
pub fn wanted(now: i64) -> bool {
    dir().is_some_and(|d| permitted(&d, now))
}

/// Writes with a permit, clears without one.
pub fn write(status: &Status) -> std::io::Result<()> {
    dir().map_or(Ok(()), |d| write_in(&d, status))
}

/// Written beside the file and renamed, so DeskD never reads half of it.
fn write_in(dir: &Path, status: &Status) -> std::io::Result<()> {
    if !permitted(dir, status.at) {
        clear(dir);
        return Ok(());
    }
    let tmp = dir.join("dwbar.json.tmp");
    std::fs::write(&tmp, serde_json::to_vec(status)?)?;
    std::fs::rename(tmp, dir.join("dwbar.json"))
}

pub fn remove() {
    if let Some(dir) = dir() {
        clear(&dir);
    }
}

/// Only DW Bar's own files.
fn clear(dir: &Path) {
    for name in ["dwbar.json", "dwbar.json.tmp"] {
        let _ = std::fs::remove_file(dir.join(name));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const NOW: i64 = 1_800_000_000;

    fn window(period: Period, used: f64, resets_at: Option<i64>) -> Window {
        Window { period, label: String::new(), used_percent: used, resets_at, group: None }
    }
    fn reading(windows: Vec<Window>) -> Reading {
        let mut r = Reading::failed("gemini", "Gemini", "");
        r.notice = None;
        r.ok = true;
        r.plan = Some("Pro".into());
        r.account = Some("someone@example.com".into());
        r.updated = NOW;
        r.windows = windows;
        r
    }

    #[test]
    fn shows_the_number_of_the_panel() {
        let q = reading(vec![
            window(Period::FiveHour, 85.6, Some(NOW + 600)),
            window(Period::Week, 40.0, Some(NOW + 86_400)),
        ]);
        let ai = &Tracker::default().read(&[q], 600, NOW)[0];
        assert_eq!((ai.left, ai.resets_at), (14, Some(NOW + 600)));
        assert_eq!(ai.week, Some(Week { left: 60, resets_at: Some(NOW + 86_400) }));
    }

    #[test]
    fn a_spent_week_counts_as_nothing_left() {
        let q = reading(vec![
            window(Period::FiveHour, 10.0, Some(NOW + 600)),
            window(Period::Week, 100.0, Some(NOW + 9_000)),
        ]);
        let ai = &Tracker::default().read(&[q], 600, NOW)[0];
        assert_eq!((ai.left, ai.resets_at), (0, Some(NOW + 9_000)));
    }

    #[test]
    fn notices_a_refill_once() {
        let mut t = Tracker::default();
        let low = reading(vec![window(Period::FiveHour, 92.0, Some(NOW + 60))]);
        assert_eq!(t.read(&[low.clone()], 600, NOW)[0].refilled_at, None);
        // The reset has passed: full again, before the next reading arrives.
        assert_eq!(t.read(&[low.clone()], 600, NOW + 61)[0].refilled_at, Some(NOW + 61));
        assert_eq!(t.read(&[low], 600, NOW + 120)[0].refilled_at, Some(NOW + 61));
    }

    #[test]
    fn leaves_out_old_readings_and_balances() {
        let mut old = reading(vec![window(Period::FiveHour, 10.0, None)]);
        old.updated = NOW - 700;
        let balance = reading(vec![]);
        assert!(Tracker::default().read(&[old, balance], 600, NOW).is_empty());
    }

    #[test]
    fn tells_no_plan_or_account() {
        let q = reading(vec![window(Period::FiveHour, 10.0, None)]);
        let ai = Tracker::default().read(&[q], 600, NOW);
        let text = serde_json::to_string(&Status { v: 1, at: 1, fullscreen: false, ai, door: None, peek: None }).unwrap();
        assert!(!text.contains("Pro") && !text.contains('@'), "{text}");
    }

    /// A folder of its own for each test, with the permit as DeskD writes it.
    fn folder(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("dwbar-link-{}-{name}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }
    fn permit(dir: &Path, at: i64, share: bool) {
        std::fs::write(dir.join("deskd.json"), format!(r#"{{"v":1,"at":{at},"share":{share}}}"#)).unwrap();
    }
    fn status(at: i64) -> Status {
        Status { v: 1, at, fullscreen: false, ai: vec![], door: None, peek: None }
    }

    #[test]
    fn stops_and_clears_when_the_link_is_switched_off() {
        let dir = folder("off");
        permit(&dir, 1_000_000, true);
        write_in(&dir, &status(1_000_000)).unwrap();
        assert!(dir.join("dwbar.json").exists());
        // Switched off, but the folder could not be deleted: something else is in it.
        std::fs::write(dir.join("copyc.json"), "{}").unwrap();
        permit(&dir, 1_005_000, false);
        write_in(&dir, &status(1_005_000)).unwrap();
        assert!(!dir.join("dwbar.json").exists() && dir.join("copyc.json").exists());
        // No permit at all is a no as well.
        std::fs::remove_file(dir.join("deskd.json")).unwrap();
        write_in(&dir, &status(1_010_000)).unwrap();
        assert!(!dir.join("dwbar.json").exists());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn stays_silent_after_a_restart_and_when_deskd_is_gone() {
        let dir = folder("restart");
        std::fs::write(dir.join("dwbar.json"), "{}").unwrap(); // left by a crash
        permit(&dir, 1_000_000, true);
        assert!(permitted(&dir, 1_150_000));
        assert!(!permitted(&dir, 1_150_001)); // DeskD was removed: its last permit runs out
        write_in(&dir, &status(2_000_000)).unwrap();
        assert!(!dir.join("dwbar.json").exists());
        std::fs::write(dir.join("deskd.json"), "{").unwrap();
        assert!(!permitted(&dir, 1_000_000));
        assert!(!permitted(&dir.join("missing"), 1_000_000));
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn presses_only_its_own_button_of_this_panel() {
        let dir = folder("press");
        let say = |extra: &str| std::fs::write(dir.join("deskd.json"), format!(r#"{{"v":1,"at":1000000,"share":true{extra}}}"#)).unwrap();
        say(""); // an older DeskD
        assert!(!pressed_in(&dir, 1_000_000, 0));
        assert_eq!(stay_in(&dir, 1_000_000), 15_000);
        say(r#","closes":true,"press":{"app":"dwbar","at":1000500}"#);
        assert_eq!(stay_in(&dir, 1_000_000), 32_000);
        assert!(pressed_in(&dir, 1_000_600, 1_000_200));
        assert!(!pressed_in(&dir, 1_000_600, 1_000_501)); // that was the last panel
        say(r#","press":{"app":"copyc","at":1000500}"#);
        assert!(!pressed_in(&dir, 1_000_600, 0));
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn turns_only_its_own_list_of_this_panel() {
        let dir = folder("turn");
        let say = |extra: &str| std::fs::write(dir.join("deskd.json"), format!(r#"{{"v":1,"at":1000000,"share":true{extra}}}"#)).unwrap();
        say("");
        assert_eq!(turned_in(&dir, 1_000_000, 0), None);
        say(r#","turn":{"app":"dwbar","at":1000500,"by":4}"#);
        assert_eq!(turned_in(&dir, 1_000_600, 1_000_200), Some(4));
        assert_eq!(turned_in(&dir, 1_000_600, 1_000_501), None); // that was the last panel
        say(r#","turn":{"app":"copyc","at":1000500,"by":4}"#);
        assert_eq!(turned_in(&dir, 1_000_600, 0), None);
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn an_older_deskd_still_finds_the_panel() {
        let button = on_screen([326.0, 30.0, 30.0, 30.0], (-1920, 100), 1.5);
        assert_eq!((button.x, button.y, button.w, button.h), (-1431, 145, 45, 45));
        let peek = Peek { at: 7, panel: Spot { x: 1, y: 2, w: 3, h: 4 }, close: Some(button), open: true, hands: false };
        let v = serde_json::to_value(peek).unwrap();
        assert_eq!((v["at"].as_i64(), v["x"].as_i64(), v["h"].as_i64()), (Some(7), Some(1), Some(4)));
        assert_eq!(v["close"]["x"], -1431);
    }

    #[test]
    fn forgets_a_refill_after_a_day() {
        let mut t = Tracker::default();
        let mut q = reading(vec![window(Period::FiveHour, 92.0, None)]);
        t.read(&[q.clone()], 600, NOW);
        q.windows = vec![window(Period::FiveHour, 0.0, None)];
        assert_eq!(t.read(&[q.clone()], 600, NOW)[0].refilled_at, Some(NOW));
        q.updated = NOW + 86_400;
        assert_eq!(t.read(&[q], 600, NOW + 86_400)[0].refilled_at, None);
    }
}
