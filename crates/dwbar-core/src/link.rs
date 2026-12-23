//! What DW Bar tells DeskD (the desktop pet) on the same computer: only how much each AI has left.
//!
//! DeskD keeps a folder in the user's home, `.dreamsworld`, while its 「看看其他 App」 switch is
//! on. DW Bar writes `dwbar.json` there, and writes nothing when the folder does not exist. The
//! file holds AI names, remaining percentages and reset times: no plan, account or balance.
//! (Not `%LOCALAPPDATA%`: Windows gives every Store app a private copy of it.)
use crate::{
    layout::Rect,
    quota::{Period, Reading, Window},
};
use serde::Serialize;
use std::{collections::HashMap, path::PathBuf};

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

/// Where the usage panel is on the screen, in physical px, since `at` (Unix ms).
#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
pub struct Peek {
    pub at: i64,
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

impl Peek {
    pub fn new(at: i64, r: Rect) -> Self {
        Self { at, x: r.left, y: r.top, w: r.width(), h: r.height() }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Status {
    pub v: u32,
    /// Unix ms of this write; an old one means DW Bar is not running.
    pub at: i64,
    /// A game, a film or a presentation covers the screen.
    pub fullscreen: bool,
    pub ai: Vec<Ai>,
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
    let home = std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" })?;
    Some(PathBuf::from(home).join(".dreamsworld"))
}

/// DeskD is here and wants to know.
pub fn wanted() -> bool {
    dir().is_some_and(|d| d.is_dir())
}

/// Written beside the file and renamed, so DeskD never reads half of it.
pub fn write(status: &Status) -> std::io::Result<()> {
    let Some(dir) = dir().filter(|d| d.is_dir()) else { return Ok(()) };
    let tmp = dir.join("dwbar.json.tmp");
    std::fs::write(&tmp, serde_json::to_vec(status)?)?;
    std::fs::rename(tmp, dir.join("dwbar.json"))
}

pub fn remove() {
    if let Some(dir) = dir() {
        let _ = std::fs::remove_file(dir.join("dwbar.json"));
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
        let text = serde_json::to_string(&Status { v: 1, at: 1, fullscreen: false, ai, peek: None }).unwrap();
        assert!(!text.contains("Pro") && !text.contains('@'), "{text}");
    }
}
