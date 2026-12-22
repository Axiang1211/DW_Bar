//! 小工具 (DW Bar 2.0.3 widgets): one list per DW Bar account, shared by Windows, Mac and iPhone.
//! The contract is `docs/widgets-2.0.3.md`. This module keeps the document (`widgets.json` next to
//! `config.json`), validates it, merges two copies (the server's into this computer's), and does
//! the date math the countdown and progress widgets show. Plain Rust, unit-tested on any OS.
//!
//! Unknown kinds and unknown fields are kept untouched (`extra`), so a newer client's widgets
//! survive a round trip through this one.
use chrono::{Datelike, Duration, NaiveDate, NaiveDateTime, NaiveTime};
use serde::{Deserialize, Deserializer, Serialize};
use serde_json::{Map, Value};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
};

/// The kinds this version knows (others pass through). `board` (組合看板) since 2.0.6.
pub const KINDS: [&str; 7] = ["countdown", "mix", "code", "clock", "pomodoro", "progress", "board"];
/// 組合看板: at most this many cells.
pub const BOARD_CELLS_MAX: usize = 16;
pub const MAX_ITEMS: usize = 200;
pub const MAX_GROUPS: usize = 30;
/// Largest document, serialized (the server refuses more).
pub const MAX_BYTES: usize = 64 * 1024;
pub const NAME_MAX: usize = 60;
pub const GROUP_NAME_MAX: usize = 60;
pub const CONTENT_MAX: usize = 1000;
pub const FIELDS_MAX_BYTES: usize = 2048;
/// Tombstones are kept this long.
pub const TOMBSTONE_MS: i64 = 30 * 24 * 3600 * 1000;

// ───────────────────────── lenient field readers ─────────────────────────
// A field of the wrong type falls back to its default instead of failing the whole document.

fn num_i64<'de, D: Deserializer<'de>>(d: D) -> Result<i64, D::Error> {
    Ok(match Value::deserialize(d)? {
        Value::Number(n) => n.as_i64().or_else(|| n.as_f64().map(|f| f as i64)).unwrap_or(0),
        Value::String(s) => s.trim().parse::<f64>().map(|f| f as i64).unwrap_or(0),
        _ => 0,
    })
}

fn num_f64<'de, D: Deserializer<'de>>(d: D) -> Result<f64, D::Error> {
    Ok(match Value::deserialize(d)? {
        Value::Number(n) => n.as_f64().filter(|f| f.is_finite()).unwrap_or(0.0),
        Value::String(s) => s.trim().parse::<f64>().ok().filter(|f| f.is_finite()).unwrap_or(0.0),
        _ => 0.0,
    })
}

fn string<'de, D: Deserializer<'de>>(d: D) -> Result<String, D::Error> {
    Ok(match Value::deserialize(d)? {
        Value::String(s) => s,
        Value::Number(n) => n.to_string(),
        _ => String::new(),
    })
}

fn boolean<'de, D: Deserializer<'de>>(d: D) -> Result<bool, D::Error> {
    Ok(matches!(Value::deserialize(d)?, Value::Bool(true)))
}

/// A list whose entries that don't parse are dropped (one bad widget never loses the rest).
fn lenient_vec<'de, D: Deserializer<'de>, T: serde::de::DeserializeOwned>(d: D) -> Result<Vec<T>, D::Error> {
    Ok(match Value::deserialize(d)? {
        Value::Array(list) => list.into_iter().filter_map(|v| serde_json::from_value(v).ok()).collect(),
        _ => Vec::new(),
    })
}

fn is_false(b: &bool) -> bool {
    !*b
}

fn one() -> u32 {
    1
}

// ───────────────────────── document ─────────────────────────

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Doc {
    #[serde(default = "one")]
    pub v: u32,
    #[serde(default, deserialize_with = "lenient_vec")]
    pub groups: Vec<Group>,
    #[serde(default, deserialize_with = "lenient_vec")]
    pub items: Vec<Widget>,
    #[serde(default, deserialize_with = "lenient_vec")]
    pub deleted: Vec<Tombstone>,
    #[serde(flatten)]
    pub extra: Map<String, Value>,
}

impl Default for Doc {
    fn default() -> Self {
        Doc { v: 1, groups: Vec::new(), items: Vec::new(), deleted: Vec::new(), extra: Map::new() }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Group {
    #[serde(default, deserialize_with = "string")]
    pub id: String,
    #[serde(default, deserialize_with = "string")]
    pub name: String,
    #[serde(default, deserialize_with = "num_i64")]
    pub updated: i64,
    #[serde(flatten)]
    pub extra: Map<String, Value>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Tombstone {
    #[serde(default, deserialize_with = "string")]
    pub id: String,
    #[serde(default, deserialize_with = "num_i64")]
    pub at: i64,
}

/// One widget. The per-kind fields (`date`, `entries`, `content`, `zones`, …) live in `extra`.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Widget {
    #[serde(default, deserialize_with = "string")]
    pub id: String,
    #[serde(default, deserialize_with = "string")]
    pub kind: String,
    #[serde(default, deserialize_with = "string")]
    pub name: String,
    #[serde(default, deserialize_with = "string")]
    pub group: String,
    #[serde(default, deserialize_with = "num_f64")]
    pub order: f64,
    #[serde(default, deserialize_with = "num_i64")]
    pub updated: i64,
    /// 只存在這台裝置: never uploaded.
    #[serde(default, deserialize_with = "boolean", skip_serializing_if = "is_false")]
    pub local: bool,
    #[serde(flatten)]
    pub extra: Map<String, Value>,
}

impl Widget {
    /// A per-kind string field ("" when missing or not a string).
    pub fn str(&self, key: &str) -> &str {
        self.extra.get(key).and_then(Value::as_str).unwrap_or("")
    }
}

/// `[A-Za-z0-9_-]{1,40}`.
pub fn valid_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 40 && id.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'_' || c == b'-')
}

/// `w_` / `g_` + 10 random base36 characters.
pub fn new_id(prefix: &str) -> String {
    const DIGITS: &[u8] = b"0123456789abcdefghijklmnopqrstuvwxyz";
    let mut b = [0u8; 10];
    if getrandom::getrandom(&mut b).is_err() {
        let hex = crate::cloud::random_hex(10);
        b.copy_from_slice(&hex.as_bytes()[..10]);
    }
    let tail: String = b.iter().map(|x| DIGITS[(*x as usize) % 36] as char).collect();
    format!("{prefix}{tail}")
}

fn trim_chars(s: &str, max: usize) -> String {
    let t = s.trim();
    if t.chars().count() > max {
        t.chars().take(max).collect()
    } else {
        t.to_string()
    }
}

/// Clamp a number that is there (a missing one stays missing: clients fill defaults on read).
fn clamp_num(extra: &mut Map<String, Value>, key: &str, lo: i64, hi: i64, default: i64) {
    if !extra.contains_key(key) {
        return;
    }
    let v = extra.get(key).and_then(|v| v.as_f64()).map(|f| f.round() as i64).unwrap_or(default);
    extra.insert(key.into(), Value::from(v.clamp(lo, hi)));
}

fn trim_field(extra: &mut Map<String, Value>, key: &str, max: usize) {
    if let Some(Value::String(s)) = extra.get(key) {
        let t = trim_chars(s, max);
        extra.insert(key.into(), Value::String(t));
    }
}

/// A value of `key` that is there but not one of `allowed` becomes `default`.
fn one_of(extra: &mut Map<String, Value>, key: &str, allowed: &[&str], default: &str) {
    let ok = extra.get(key).is_none_or(|v| v.as_str().is_some_and(|s| allowed.contains(&s)));
    if !ok {
        extra.insert(key.into(), Value::from(default));
    }
}

impl Widget {
    /// Trim strings to their limits and clamp numbers (contract: Validation). Unknown fields stay.
    pub fn clamp(&mut self) {
        self.name = trim_chars(&self.name, NAME_MAX);
        if !valid_id(&self.group) {
            self.group.clear();
        }
        if !self.order.is_finite() {
            self.order = 0.0;
        }
        let e = &mut self.extra;
        match self.kind.as_str() {
            "countdown" => {
                trim_field(e, "date", 10);
                trim_field(e, "time", 5);
                trim_field(e, "start", 10);
                one_of(e, "repeat", &["none", "weekly", "monthly", "yearly"], "none");
                one_of(e, "mode", &["auto", "down", "up"], "auto");
                one_of(e, "color", &["amber", "purple", "green", "red", "blue"], "amber");
            }
            "mix" => {
                if let Some(Value::Array(list)) = e.get_mut("entries") {
                    list.retain(Value::is_object);
                    list.truncate(8);
                }
            }
            "code" => {
                one_of(e, "format", &["qr", "code128", "ean13"], "qr");
                trim_field(e, "content", CONTENT_MAX);
                let too_big = e.get("fields").is_some_and(|f| serde_json::to_vec(f).map(|b| b.len() > FIELDS_MAX_BYTES).unwrap_or(true));
                if too_big {
                    e.insert("fields".into(), Value::Object(Map::new()));
                }
            }
            "clock" => {
                if let Some(Value::Array(list)) = e.get_mut("zones") {
                    list.retain(|z| z.get("tz").and_then(Value::as_str).is_some_and(|s| !s.is_empty()));
                    list.truncate(4);
                    for z in list.iter_mut() {
                        if let Some(Value::String(l)) = z.get("label") {
                            let t = trim_chars(l, 24);
                            z["label"] = Value::String(t);
                        }
                    }
                }
            }
            "pomodoro" => {
                clamp_num(e, "work", 1, 180, 25);
                clamp_num(e, "short", 1, 180, 5);
                clamp_num(e, "long", 1, 180, 15);
                clamp_num(e, "rounds", 1, 12, 4);
            }
            "progress" => {
                one_of(e, "period", &["year", "month", "week", "day", "custom"], "year");
                trim_field(e, "start", 10);
                trim_field(e, "end", 10);
            }
            "board" => {
                clamp_num(e, "cols", 2, 6, 4);
                if let Some(Value::Array(list)) = e.get_mut("cells") {
                    list.retain(Value::is_object);
                    list.truncate(BOARD_CELLS_MAX);
                    for c in list.iter_mut() {
                        let Value::Object(cell) = c else { continue };
                        for (k, n) in [("key", 40), ("type", 16), ("ref", 40), ("agent", 32), ("device", 64), ("id", 80), ("style", 16), ("color", 16), ("label", 30)] {
                            trim_field(cell, k, n);
                        }
                        clamp_num(cell, "x", -1, 63, -1);
                        clamp_num(cell, "y", -1, 63, -1);
                        clamp_num(cell, "w", 1, 6, 1);
                        clamp_num(cell, "h", 1, 4, 1);
                        clamp_num(cell, "zone", 0, 3, 0);
                    }
                }
            }
            _ => {}
        }
    }
}

impl Doc {
    pub fn path() -> PathBuf {
        crate::data_dir().join("widgets.json")
    }

    pub fn load() -> Self {
        Self::load_from(&Self::path())
    }

    /// A missing or unreadable file is an empty document (an unreadable one is kept as `widgets.bad.json`).
    pub fn load_from(path: &Path) -> Self {
        match std::fs::read_to_string(path) {
            Ok(text) => match serde_json::from_str::<Doc>(&text) {
                Ok(mut d) => {
                    d.clamp();
                    d
                }
                Err(e) => {
                    let _ = std::fs::write(path.with_file_name("widgets.bad.json"), &text);
                    crate::log::write("widgets", &format!("widgets.json did not parse ({e}); kept a copy"));
                    Doc::default()
                }
            },
            Err(_) => Doc::default(),
        }
    }

    pub fn save(&self) -> std::io::Result<()> {
        self.save_to(&Self::path())
    }

    pub fn save_to(&self, path: &Path) -> std::io::Result<()> {
        let body = serde_json::to_vec_pretty(self).map_err(std::io::Error::other)?;
        crate::config::write_atomic(path, &body)
    }

    /// Lenient parse of any JSON value (the server's `doc`).
    pub fn from_value(v: &Value) -> Self {
        let mut d = serde_json::from_value::<Doc>(v.clone()).unwrap_or_default();
        d.clamp();
        d
    }

    /// Validate: ids, limits, numbers. Duplicate ids keep the newest copy.
    pub fn clamp(&mut self) {
        self.v = self.v.max(1);
        self.items.retain(|w| valid_id(&w.id));
        dedup_by_id(&mut self.items, |w| (&w.id, w.updated));
        for w in &mut self.items {
            w.clamp();
        }
        self.groups.retain(|g| valid_id(&g.id));
        dedup_by_id(&mut self.groups, |g| (&g.id, g.updated));
        for g in &mut self.groups {
            g.name = trim_chars(&g.name, GROUP_NAME_MAX);
        }
        self.deleted.retain(|t| valid_id(&t.id));
        sort_items(&mut self.items);
        sort_groups(&mut self.groups);
        self.items.truncate(MAX_ITEMS);
        self.groups.truncate(MAX_GROUPS);
    }

    /// Serialized size in bytes.
    pub fn size(&self) -> usize {
        serde_json::to_vec(self).map(|b| b.len()).unwrap_or(usize::MAX)
    }

    /// The copy that goes to the server: no `local: true` items.
    pub fn for_upload(&self) -> Doc {
        let mut d = self.clone();
        d.items.retain(|w| !w.local);
        d
    }

    pub fn widget(&self, id: &str) -> Option<&Widget> {
        self.items.iter().find(|w| w.id == id)
    }

    pub fn is_deleted(&self, id: &str) -> bool {
        self.deleted.iter().any(|t| t.id == id)
    }
}

/// Keep one entry per id: the one with the larger `updated` (the later one on a tie).
fn dedup_by_id<T>(list: &mut Vec<T>, key: impl Fn(&T) -> (&String, i64)) {
    let mut best: HashMap<String, (usize, i64)> = HashMap::new();
    for (i, x) in list.iter().enumerate() {
        let (id, up) = key(x);
        match best.get(id) {
            Some(&(_, u)) if u > up => {}
            _ => {
                best.insert(id.clone(), (i, up));
            }
        }
    }
    let mut i = 0;
    list.retain(|x| {
        let keep = best.get(key(x).0).is_some_and(|&(j, _)| j == i);
        i += 1;
        keep
    });
}

impl Group {
    /// Optional sort key (groups are shown by `order`, then id).
    pub fn order(&self) -> f64 {
        self.extra.get("order").and_then(Value::as_f64).filter(|f| f.is_finite()).unwrap_or(0.0)
    }
}

pub fn sort_groups(groups: &mut [Group]) {
    groups.sort_by(|a, b| a.order().total_cmp(&b.order()).then_with(|| a.id.cmp(&b.id)));
}

/// Contract rule 5: by `order`, then `id`.
pub fn sort_items(items: &mut [Widget]) {
    items.sort_by(|a, b| a.order.total_cmp(&b.order).then_with(|| a.id.cmp(&b.id)));
}

/// Union by id; on both sides the larger `updated` wins, a tie goes to `remote`.
fn union<T: Clone>(local: &[T], remote: &[T], id: impl Fn(&T) -> &str, updated: impl Fn(&T) -> i64) -> Vec<T> {
    let mut out: Vec<T> = remote.to_vec();
    for l in local {
        match out.iter_mut().find(|r| id(r) == id(l)) {
            Some(r) => {
                if updated(l) > updated(r) {
                    *r = l.clone();
                }
            }
            None => out.push(l.clone()),
        }
    }
    out
}

/// Fold `remote` (the server's copy) into `local` (this computer's) — contract "Merge".
/// Clients keep their own `local: true` items.
pub fn merge(local: &Doc, remote: &Doc, now_ms: i64) -> Doc {
    merge_with(local, remote, now_ms, true)
}

/// The same merge; `keep_local` = false is the server's version (drops `local: true` items).
pub fn merge_with(local: &Doc, remote: &Doc, now_ms: i64, keep_local: bool) -> Doc {
    // 2. Tombstones: union, the larger `at`.
    let mut deleted: Vec<Tombstone> = Vec::new();
    for t in remote.deleted.iter().chain(local.deleted.iter()) {
        match deleted.iter_mut().find(|d| d.id == t.id) {
            Some(d) => d.at = d.at.max(t.at),
            None => deleted.push(t.clone()),
        }
    }
    let at = |id: &str| deleted.iter().find(|t| t.id == id).map(|t| t.at);

    // 1. Items.
    let mut items = union(&local.items, &remote.items, |w| &w.id, |w| w.updated);
    // 3. Groups (same rule).
    let mut groups = union(&local.groups, &remote.groups, |g| &g.id, |g| g.updated);

    // Drop what a tombstone at or after its last edit says is gone; an edit after the
    // tombstone revives it (and the tombstone goes).
    // A client keeps the tombstone under one of its own `local: true` items: it is how the
    // server learns to drop its older copy after the item was switched to 只存在這台電腦.
    let mut revived: Vec<String> = Vec::new();
    items.retain(|w| match at(&w.id) {
        Some(t) if t >= w.updated => false,
        Some(_) => {
            if !(keep_local && w.local) {
                revived.push(w.id.clone());
            }
            true
        }
        None => true,
    });
    groups.retain(|g| match at(&g.id) {
        Some(t) if t >= g.updated => false,
        Some(_) => {
            revived.push(g.id.clone());
            true
        }
        None => true,
    });
    deleted.retain(|t| !revived.contains(&t.id));

    // 4. Old tombstones; the server drops local items.
    deleted.retain(|t| now_ms - t.at <= TOMBSTONE_MS);
    if !keep_local {
        items.retain(|w| !w.local);
    }
    // Items whose group is gone fall back to "no category".
    for w in &mut items {
        if !w.group.is_empty() && !groups.iter().any(|g| g.id == w.group) {
            w.group.clear();
        }
    }
    // 5. Sort (groups too: by their optional `order`, then id — as the server and iOS do).
    sort_items(&mut items);
    sort_groups(&mut groups);
    let mut extra = local.extra.clone();
    for (k, v) in &remote.extra {
        extra.insert(k.clone(), v.clone());
    }
    let mut out = Doc { v: local.v.max(remote.v).max(1), groups, items, deleted, extra };
    out.items.truncate(MAX_ITEMS);
    out.groups.truncate(MAX_GROUPS);
    out
}

/// Whether two documents say the same once normalised (sorted, old tombstones dropped).
pub fn same(a: &Doc, b: &Doc, now_ms: i64) -> bool {
    let empty = Doc::default();
    merge(a, &empty, now_ms) == merge(b, &empty, now_ms)
}

// ───────────────────────── countdown (倒數日) ─────────────────────────

pub fn parse_date(s: &str) -> Option<NaiveDate> {
    NaiveDate::parse_from_str(s.trim(), "%Y-%m-%d").ok()
}

pub fn parse_time(s: &str) -> Option<NaiveTime> {
    NaiveTime::parse_from_str(s.trim(), "%H:%M").ok()
}

fn days_in_month(y: i32, m: u32) -> u32 {
    let (ny, nm) = if m == 12 { (y + 1, 1) } else { (y, m + 1) };
    NaiveDate::from_ymd_opt(ny, nm, 1)
        .and_then(|d| d.pred_opt())
        .map(|d| d.day())
        .unwrap_or(28)
}

/// `base` moved `n` months on, its day clamped to the month's last day (31 → 30 / 28 / 29).
pub fn add_months(base: NaiveDate, n: i64) -> Option<NaiveDate> {
    let total = base.year() as i64 * 12 + base.month0() as i64 + n;
    let y = i32::try_from(total.div_euclid(12)).ok()?;
    let m = total.rem_euclid(12) as u32 + 1;
    NaiveDate::from_ymd_opt(y, m, base.day().min(days_in_month(y, m)))
}

/// The `n`-th occurrence (n ≥ 0) of `date` under `repeat`.
fn occurrence(date: NaiveDate, repeat: &str, n: i64) -> Option<NaiveDate> {
    match repeat {
        "weekly" => date.checked_add_signed(Duration::days(7 * n)),
        "monthly" => add_months(date, n),
        "yearly" => add_months(date, 12 * n),
        _ => (n == 0).then_some(date),
    }
}

/// First occurrence at or after `at` (date, time), or the last one at or before it.
fn find(date: NaiveDate, time: NaiveTime, repeat: &str, at: NaiveDateTime, after: bool) -> Option<NaiveDate> {
    let first = date.and_time(time);
    if repeat == "none" || !matches!(repeat, "weekly" | "monthly" | "yearly") {
        return if after { (first >= at).then_some(date) } else { (first <= at).then_some(date) };
    }
    if at <= first {
        return if after { Some(date) } else { (first == at).then_some(date) };
    }
    // A guess a little before the answer, then step forward.
    let guess = match repeat {
        "weekly" => (at.date() - date).num_days() / 7,
        "monthly" => (at.year() as i64 - date.year() as i64) * 12 + at.month() as i64 - date.month() as i64,
        _ => at.year() as i64 - date.year() as i64,
    };
    let mut n = (guess - 1).max(0);
    let mut last_before = None;
    loop {
        let d = occurrence(date, repeat, n)?;
        let dt = d.and_time(time);
        if dt >= at {
            return if after || dt == at { Some(d) } else { last_before };
        }
        last_before = Some(d);
        n += 1;
        if n > guess + 3 {
            return if after { None } else { last_before };
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Countdown {
    /// Counting up (days since), else down (days left).
    pub up: bool,
    /// Whole days left / since (calendar days for a whole-day date; full 24 h for a timed one).
    pub days: i64,
    /// Timed dates: seconds left / since (≥ 0).
    pub secs: Option<i64>,
    /// The date counted to (the next occurrence) or from.
    pub target: NaiveDate,
    /// It is the day itself (whole-day dates).
    pub today: bool,
    /// From `start` to the date, 0..=1 (counting down only).
    pub progress: Option<f64>,
}

/// Countdown math in local time. `repeat`: none / weekly / monthly / yearly; `mode`: auto / down / up.
/// Repeating dates always count down to the next occurrence in auto mode. Counting up before the
/// first date shows the days left instead.
pub fn countdown(
    date: NaiveDate,
    time: Option<NaiveTime>,
    repeat: &str,
    mode: &str,
    start: Option<NaiveDate>,
    now: NaiveDateTime,
) -> Countdown {
    let today = now.date();
    // Whole-day dates compare by calendar day: "at" is the start of today.
    let (t, at) = match time {
        Some(t) => (t, now),
        None => (NaiveTime::MIN, today.and_time(NaiveTime::MIN)),
    };
    let next = find(date, t, repeat, at, true);
    let last = find(date, t, repeat, at, false);
    let want_up = match mode {
        "up" => true,
        "down" => false,
        _ => repeat == "none" && next.is_none(),
    };
    let (up, target) = match (want_up, last, next) {
        (true, Some(l), _) => (true, l),
        (_, _, Some(n)) => (false, n),
        (_, Some(l), None) => (true, l), // "down" after a one-off date: it has passed, count up
        _ => (false, date),
    };
    let (days, secs) = match time {
        None => {
            let d = (target - today).num_days();
            (d.abs(), None)
        }
        Some(t) => {
            let s = (target.and_time(t) - now).num_seconds().abs();
            (s / 86_400, Some(s))
        }
    };
    let progress = match (up, start) {
        (false, Some(s)) if s < target => {
            let total = (target.and_time(t) - s.and_time(NaiveTime::MIN)).num_seconds() as f64;
            let done = (now - s.and_time(NaiveTime::MIN)).num_seconds() as f64;
            Some((done / total).clamp(0.0, 1.0))
        }
        _ => None,
    };
    Countdown { up, days, secs, target, today: time.is_none() && target == today, progress }
}

/// The countdown of a `countdown` widget, or None when its date doesn't parse.
pub fn widget_countdown(w: &Widget, now: NaiveDateTime) -> Option<Countdown> {
    let date = parse_date(w.str("date"))?;
    let repeat = match w.str("repeat") {
        "" => "none",
        r => r,
    };
    Some(countdown(date, parse_time(w.str("time")), repeat, w.str("mode"), parse_date(w.str("start")), now))
}

// ───────────────────────── 組合看板 layout ─────────────────────────

/// Where one cell of a 組合看板 sits: column, row, width, height (grid squares).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CellPlace {
    pub x: usize,
    pub y: usize,
    pub w: usize,
    pub h: usize,
}

/// Place the cells of a board (contract: "組合看板 layout"): cells with a position first, then
/// the rest in the first free spot, rows from the top, columns from the left. Same rules as
/// `boardLayout` in src/widgets.js and `BoardLayout` on iOS.
pub fn board_layout(board: &Widget) -> (Vec<CellPlace>, usize) {
    let cols = board.extra.get("cols").and_then(Value::as_f64).map_or(4, |c| (c.round() as i64).clamp(2, 6) as usize);
    let cells: Vec<&Value> = board.extra.get("cells").and_then(Value::as_array).map_or(Vec::new(), |l| l.iter().filter(|c| c.is_object()).take(BOARD_CELLS_MAX).collect());
    let get = |c: &Value, k: &str, d: i64| c.get(k).and_then(Value::as_f64).map_or(d, |f| f.round() as i64);
    let size = |c: &Value| ((get(c, "w", 1).clamp(1, cols as i64)) as usize, (get(c, "h", 1).clamp(1, 4)) as usize);
    let mut taken: Vec<Vec<bool>> = Vec::new();
    let free = |taken: &Vec<Vec<bool>>, x: usize, y: usize, w: usize, h: usize| {
        (y..y + h).all(|r| (x..x + w).all(|col| taken.get(r).is_none_or(|row| !row[col])))
    };
    let mark = |taken: &mut Vec<Vec<bool>>, p: CellPlace| {
        while taken.len() < p.y + p.h {
            taken.push(vec![false; cols]);
        }
        for row in taken.iter_mut().skip(p.y).take(p.h) {
            for sq in row.iter_mut().skip(p.x).take(p.w) {
                *sq = true;
            }
        }
    };
    let mut out: Vec<Option<CellPlace>> = vec![None; cells.len()];
    for (i, c) in cells.iter().enumerate() {
        let (x, y) = (get(c, "x", -1), get(c, "y", -1));
        if x < 0 || y < 0 {
            continue;
        }
        let (w, h) = size(c);
        let p = CellPlace { x: (x as usize).min(cols - w), y: (y as usize).min(63), w, h };
        if free(&taken, p.x, p.y, w, h) {
            mark(&mut taken, p);
            out[i] = Some(p);
        }
    }
    for (i, c) in cells.iter().enumerate() {
        if out[i].is_some() {
            continue;
        }
        let (w, h) = size(c);
        'find: for y in 0.. {
            for x in 0..=cols - w {
                if free(&taken, x, y, w, h) {
                    let p = CellPlace { x, y, w, h };
                    mark(&mut taken, p);
                    out[i] = Some(p);
                    break 'find;
                }
            }
        }
    }
    let places: Vec<CellPlace> = out.into_iter().flatten().collect();
    let rows = places.iter().map(|p| p.y + p.h).max().unwrap_or(0);
    (places, rows)
}

// ───────────────────────── progress (年度進度) ─────────────────────────

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Progress {
    /// 0..=1.
    pub fraction: f64,
    pub start: NaiveDateTime,
    pub end: NaiveDateTime,
}

/// How much of the period has passed (local time). Weeks start on Monday; a custom span runs
/// from `start` 00:00 to the end of `end`.
pub fn progress(period: &str, start: &str, end: &str, now: NaiveDateTime) -> Option<Progress> {
    let day = now.date();
    let midnight = |d: NaiveDate| d.and_time(NaiveTime::MIN);
    let (s, e) = match period {
        "month" => {
            let first = NaiveDate::from_ymd_opt(day.year(), day.month(), 1)?;
            (first, add_months(first, 1)?)
        }
        "week" => {
            let monday = day - Duration::days(day.weekday().num_days_from_monday() as i64);
            (monday, monday + Duration::days(7))
        }
        "day" => (day, day.succ_opt()?),
        "custom" => {
            let s = parse_date(start)?;
            let e = parse_date(end)?.succ_opt()?;
            if e <= s {
                return None;
            }
            (s, e)
        }
        _ => (NaiveDate::from_ymd_opt(day.year(), 1, 1)?, NaiveDate::from_ymd_opt(day.year() + 1, 1, 1)?),
    };
    let (s, e) = (midnight(s), midnight(e));
    let total = (e - s).num_seconds() as f64;
    let done = (now - s).num_seconds() as f64;
    Some(Progress { fraction: (done / total).clamp(0.0, 1.0), start: s, end: e })
}

// ───────────────────────── EAN-13 ─────────────────────────

/// The check digit of the first 12 digits (`None` unless exactly 12 ASCII digits).
pub fn ean13_check(digits12: &str) -> Option<u8> {
    if digits12.len() != 12 || !digits12.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let sum: u32 = digits12.bytes().enumerate().map(|(i, b)| (b - b'0') as u32 * if i % 2 == 0 { 1 } else { 3 }).sum();
    Some(((10 - sum % 10) % 10) as u8)
}

/// 12 digits (the check digit is added) or 13 with a correct one → the 13 digits.
pub fn ean13_full(text: &str) -> Option<String> {
    let t = text.trim();
    match t.len() {
        12 => ean13_check(t).map(|c| format!("{t}{c}")),
        13 => (ean13_check(&t[..12])? == t.as_bytes()[12].wrapping_sub(b'0')).then(|| t.to_string()),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn w(id: &str, updated: i64) -> Widget {
        Widget { id: id.into(), kind: "countdown".into(), updated, ..Default::default() }
    }
    fn dt(s: &str) -> NaiveDateTime {
        NaiveDateTime::parse_from_str(s, "%Y-%m-%d %H:%M").unwrap()
    }
    fn d(s: &str) -> NaiveDate {
        parse_date(s).unwrap()
    }
    const NOW: i64 = 1_766_300_000_000;

    #[test]
    fn unknown_kinds_and_fields_round_trip() {
        let text = r#"{"v":1,"future":true,"groups":[{"id":"g_1","name":"生活","updated":5,"color":"red"}],
            "items":[{"id":"w_a","kind":"hologram","name":"x","order":1,"updated":7,"beam":{"r":1}},
                     {"id":"w_b","kind":"countdown","date":"2027-01-13","updated":1.766e12,"order":"2"},
                     {"id":"bad id!","kind":"countdown"}, 5],
            "deleted":[{"id":"w_z","at":9}]}"#;
        let doc: Doc = serde_json::from_str(text).unwrap();
        let mut doc = doc;
        doc.clamp();
        assert_eq!(doc.items.len(), 2);
        let v = serde_json::to_value(&doc).unwrap();
        assert_eq!(v["future"], true);
        assert_eq!(v["groups"][0]["color"], "red");
        assert_eq!(v["items"][0]["beam"]["r"], 1);
        assert_eq!(v["items"][1]["updated"], 1_766_000_000_000i64);
        assert_eq!(v["items"][1]["order"], 2.0);
        assert!(v["items"][0].get("local").is_none());
    }

    #[test]
    fn clamps_per_kind() {
        let mut p = Widget { id: "w_p".into(), kind: "pomodoro".into(), ..Default::default() };
        p.extra = json!({"work": 999, "short": 0, "rounds": 40}).as_object().unwrap().clone();
        p.clamp();
        assert_eq!(p.extra["work"], 180);
        assert_eq!(p.extra["short"], 1);
        assert!(p.extra.get("long").is_none());
        assert_eq!(p.extra["rounds"], 12);
        let mut c = Widget { id: "w_c".into(), kind: "clock".into(), name: "x".repeat(99), ..Default::default() };
        c.extra = json!({"zones": [{"tz":"Asia/Taipei"},{"tz":""},{"tz":"UTC"},{"tz":"UTC"},{"tz":"UTC"},{"tz":"UTC"}]}).as_object().unwrap().clone();
        c.clamp();
        assert_eq!(c.name.chars().count(), NAME_MAX);
        assert_eq!(c.extra["zones"].as_array().unwrap().len(), 4);
        let mut q = Widget { id: "w_q".into(), kind: "code".into(), ..Default::default() };
        q.extra = json!({"content": "a".repeat(2000), "fields": {"x": "y".repeat(5000)}, "format": "pdf417"}).as_object().unwrap().clone();
        q.clamp();
        assert_eq!(q.str("content").len(), CONTENT_MAX);
        assert_eq!(q.extra["fields"], json!({}));
        assert_eq!(q.str("format"), "qr");
    }

    #[test]
    fn board_clamps_and_lays_out() {
        let mut b = Widget { id: "w_b".into(), kind: "board".into(), ..Default::default() };
        b.extra = json!({"cols": 9, "cells": [
            {"key":"c1","type":"countdown","w":2,"h":1},
            {"key":"c2","type":"clock","w":2,"h":1},
            {"key":"c3","type":"ai","w":9,"h":0,"label":"x".repeat(40)},
            {"key":"c4","type":"code","x":3,"y":2,"w":2,"h":2},
            {"key":"c5","type":"bt"},
            5
        ]}).as_object().unwrap().clone();
        b.clamp();
        assert_eq!(b.extra["cols"], 6);
        let cells = b.extra["cells"].as_array().unwrap();
        assert_eq!(cells.len(), 5);
        assert_eq!(cells[2]["w"], 6);
        assert_eq!(cells[2]["h"], 1);
        assert_eq!(cells[2]["label"].as_str().unwrap().chars().count(), 30);
        b.extra.insert("cols".into(), json!(4));
        let (p, rows) = board_layout(&b);
        // c4 asks for x 3 with width 2: moved to x 2, placed first at row 2.
        assert_eq!(p[3], CellPlace { x: 2, y: 2, w: 2, h: 2 });
        assert_eq!(p[0], CellPlace { x: 0, y: 0, w: 2, h: 1 });
        assert_eq!(p[1], CellPlace { x: 2, y: 0, w: 2, h: 1 });
        assert_eq!(p[2], CellPlace { x: 0, y: 1, w: 4, h: 1 });
        assert_eq!(p[4], CellPlace { x: 0, y: 2, w: 1, h: 1 });
        assert_eq!(rows, 4);
        // An overlapping fixed cell falls back to the first free spot.
        b.extra["cells"] = json!([{"x":0,"y":0,"w":2,"h":2},{"x":1,"y":1,"w":1,"h":1}]);
        let (p, rows) = board_layout(&b);
        assert_eq!(p[1], CellPlace { x: 2, y: 0, w: 1, h: 1 });
        assert_eq!(rows, 2);
    }

    #[test]
    fn merge_newer_wins_and_ties_go_remote() {
        let mut a = w("w_a", 10);
        a.name = "local".into();
        let mut b = w("w_a", 20);
        b.name = "remote".into();
        let local = Doc { items: vec![a.clone(), w("w_l", 1)], ..Default::default() };
        let remote = Doc { items: vec![b.clone(), w("w_r", 1)], ..Default::default() };
        let m = merge(&local, &remote, NOW);
        assert_eq!(m.widget("w_a").unwrap().name, "remote");
        assert!(m.widget("w_l").is_some() && m.widget("w_r").is_some());
        // Newer local edit wins.
        a.updated = 30;
        let m = merge(&Doc { items: vec![a.clone()], ..Default::default() }, &remote, NOW);
        assert_eq!(m.widget("w_a").unwrap().name, "local");
        // Tie: the remote copy.
        a.updated = 20;
        let m = merge(&Doc { items: vec![a], ..Default::default() }, &remote, NOW);
        assert_eq!(m.widget("w_a").unwrap().name, "remote");
    }

    #[test]
    fn merge_tombstones() {
        let local = Doc { items: vec![w("w_a", 100), w("w_b", 300)], ..Default::default() };
        let remote = Doc {
            deleted: vec![Tombstone { id: "w_a".into(), at: 200 }, Tombstone { id: "w_b".into(), at: 200 }],
            ..Default::default()
        };
        let m = merge(&local, &remote, 1000);
        // Deleted after its last edit: gone. Edited after the deletion: survives, tombstone dropped.
        assert!(m.widget("w_a").is_none());
        assert!(m.widget("w_b").is_some());
        assert_eq!(m.deleted, vec![Tombstone { id: "w_a".into(), at: 200 }]);
        // Tombstone at == updated also deletes.
        let m = merge(&Doc { items: vec![w("w_c", 5)], ..Default::default() }, &Doc { deleted: vec![Tombstone { id: "w_c".into(), at: 5 }], ..Default::default() }, 10);
        assert!(m.items.is_empty());
        // Tombstones union with the larger `at`, and old ones go after 30 days.
        let l = Doc { deleted: vec![Tombstone { id: "w_x".into(), at: 50 }, Tombstone { id: "w_old".into(), at: 1 }], ..Default::default() };
        let r = Doc { deleted: vec![Tombstone { id: "w_x".into(), at: 70 }], ..Default::default() };
        let m = merge(&l, &r, TOMBSTONE_MS + 60);
        assert_eq!(m.deleted, vec![Tombstone { id: "w_x".into(), at: 70 }]);
    }

    #[test]
    fn local_switch_keeps_shadow_tombstone() {
        let mut a = w("w_a", 500);
        a.local = true;
        let local = Doc { items: vec![a], deleted: vec![Tombstone { id: "w_a".into(), at: 499 }], ..Default::default() };
        let remote = Doc { items: vec![w("w_a", 100)], ..Default::default() };
        let m = merge(&local, &remote, 1000);
        assert!(m.widget("w_a").unwrap().local);
        assert!(m.deleted.iter().any(|t| t.id == "w_a"));
        // The server drops its old copy.
        let up = m.for_upload();
        let s = merge_with(&remote, &up, 1000, false);
        assert!(s.widget("w_a").is_none());
    }

    #[test]
    fn merge_local_items() {
        let mut mine = w("w_wifi", 10);
        mine.local = true;
        let local = Doc { items: vec![mine.clone(), w("w_s", 1)], ..Default::default() };
        let m = merge(&local, &Doc::default(), NOW);
        assert!(m.widget("w_wifi").is_some_and(|w| w.local));
        assert!(m.for_upload().widget("w_wifi").is_none());
        assert!(m.for_upload().widget("w_s").is_some());
        // Server merge drops them.
        let s = merge_with(&Doc::default(), &local, NOW, false);
        assert!(s.widget("w_wifi").is_none());
        assert!(serde_json::to_string(&m.for_upload()).unwrap().find("\"local\"").is_none());
    }

    #[test]
    fn merge_groups_and_sorting() {
        let g = |id: &str, up: i64| Group { id: id.into(), name: id.into(), updated: up, extra: Map::new() };
        let mut x = w("w_b", 1);
        x.order = 2.0;
        x.group = "g_gone".into();
        let mut y = w("w_a", 1);
        y.order = 2.0;
        let mut z = w("w_c", 1);
        z.order = -1.0;
        let mut g2 = g("g_2", 50);
        g2.extra.insert("order".into(), json!(-1));
        let mut g1 = g("g_1", 50);
        g1.name = "mine".into();
        let local = Doc { groups: vec![g1, g2], items: vec![x, y, z], ..Default::default() };
        let remote = Doc { groups: vec![g("g_1", 10), g("g_3", 10)], ..Default::default() };
        let m = merge(&local, &remote, NOW);
        let ids: Vec<_> = m.items.iter().map(|w| w.id.as_str()).collect();
        assert_eq!(ids, ["w_c", "w_a", "w_b"]);
        assert_eq!(m.widget("w_b").unwrap().group, "");
        // Groups: newer copy wins; sorted by their optional `order`, then id.
        let gids: Vec<_> = m.groups.iter().map(|g| g.id.as_str()).collect();
        assert_eq!(gids, ["g_2", "g_1", "g_3"]);
        assert_eq!(m.groups[1].name, "mine");
        assert!(same(&m, &merge(&m, &m, NOW), NOW));
    }

    #[test]
    fn ids() {
        let id = new_id("w_");
        assert_eq!(id.len(), 12);
        assert!(valid_id(&id) && id.starts_with("w_"));
        assert_ne!(new_id("g_"), new_id("g_"));
        assert!(!valid_id("") && !valid_id(&"a".repeat(41)) && !valid_id("a b"));
    }

    #[test]
    fn countdown_whole_day() {
        let c = countdown(d("2027-01-13"), None, "none", "auto", None, dt("2026-12-21 23:59"));
        assert_eq!((c.up, c.days, c.today), (false, 23, false));
        let c = countdown(d("2027-01-13"), None, "none", "auto", None, dt("2027-01-13 08:00"));
        assert_eq!((c.up, c.days, c.today), (false, 0, true));
        // After the date, auto counts up.
        let c = countdown(d("2025-11-04"), None, "none", "auto", None, dt("2026-12-21 10:00"));
        assert_eq!((c.up, c.days), (true, 412));
        // Explicit up before the date: still shows the days left.
        let c = countdown(d("2027-01-13"), None, "none", "up", None, dt("2026-12-21 10:00"));
        assert_eq!((c.up, c.days), (false, 23));
        // Progress from a start date.
        let c = countdown(d("2027-01-11"), None, "none", "down", Some(d("2027-01-01")), dt("2027-01-06 00:00"));
        assert!((c.progress.unwrap() - 0.5).abs() < 1e-9);
    }

    #[test]
    fn countdown_timed() {
        let c = countdown(d("2026-12-22"), parse_time("09:30"), "none", "auto", None, dt("2026-12-21 08:30"));
        assert_eq!((c.up, c.days, c.secs), (false, 1, Some(90_000)));
        let c = countdown(d("2026-12-21"), parse_time("09:30"), "none", "auto", None, dt("2026-12-21 10:30"));
        assert_eq!((c.up, c.days, c.secs), (true, 0, Some(3600)));
    }

    #[test]
    fn countdown_repeat_yearly_feb_29() {
        // Born on Feb 29: non-leap years count to Feb 28.
        let c = countdown(d("2024-02-29"), None, "yearly", "auto", None, dt("2025-01-01 12:00"));
        assert_eq!((c.up, c.target), (false, d("2025-02-28")));
        let c = countdown(d("2024-02-29"), None, "yearly", "auto", None, dt("2027-03-01 00:00"));
        assert_eq!(c.target, d("2028-02-29"));
        // On the day itself: today, 0.
        let c = countdown(d("2020-12-21"), None, "yearly", "auto", None, dt("2026-12-21 18:00"));
        assert_eq!((c.target, c.days, c.today), (d("2026-12-21"), 0, true));
        // The day after: next year.
        let c = countdown(d("2020-12-21"), None, "yearly", "auto", None, dt("2026-12-22 00:00"));
        assert_eq!((c.target, c.days), (d("2027-12-21"), 364));
        // A yearly date still in the future counts to itself.
        let c = countdown(d("2030-05-01"), None, "yearly", "auto", None, dt("2026-12-22 00:00"));
        assert_eq!(c.target, d("2030-05-01"));
    }

    #[test]
    fn countdown_repeat_monthly_31st_clamps() {
        let c = countdown(d("2026-01-31"), None, "monthly", "auto", None, dt("2026-02-10 00:00"));
        assert_eq!(c.target, d("2026-02-28"));
        // Clamping never sticks: March goes back to the 31st.
        let c = countdown(d("2026-01-31"), None, "monthly", "auto", None, dt("2026-03-01 00:00"));
        assert_eq!(c.target, d("2026-03-31"));
        let c = countdown(d("2026-01-31"), None, "monthly", "auto", None, dt("2026-04-01 00:00"));
        assert_eq!(c.target, d("2026-04-30"));
        let c = countdown(d("2023-01-31"), None, "monthly", "auto", None, dt("2024-02-01 00:00"));
        assert_eq!(c.target, d("2024-02-29"));
        // Counting up from the last occurrence.
        let c = countdown(d("2026-01-31"), None, "monthly", "up", None, dt("2026-03-05 00:00"));
        assert_eq!((c.up, c.target, c.days), (true, d("2026-02-28"), 5));
    }

    #[test]
    fn countdown_repeat_weekly() {
        // 2026-12-21 is a Monday.
        let c = countdown(d("2026-11-06"), None, "weekly", "auto", None, dt("2026-12-21 12:00"));
        assert_eq!((c.target, c.days), (d("2026-12-25"), 4));
        let c = countdown(d("2026-11-06"), parse_time("18:00"), "weekly", "down", None, dt("2026-12-25 19:00"));
        assert_eq!(c.target, d("2027-01-01"));
    }

    #[test]
    fn countdown_from_widget() {
        let mut x = w("w_x", 1);
        x.extra = json!({"date": "2027-01-13", "time": "", "repeat": "none", "mode": "auto"}).as_object().unwrap().clone();
        assert_eq!(widget_countdown(&x, dt("2026-12-21 10:00")).unwrap().days, 23);
        x.extra.insert("date".into(), json!("13/1/2027"));
        assert!(widget_countdown(&x, dt("2026-12-21 10:00")).is_none());
    }

    #[test]
    fn progress_periods() {
        let now = dt("2026-07-02 12:00");
        let y = progress("year", "", "", now).unwrap();
        // 2026: 182.5 of 365 days.
        assert!((y.fraction - 182.5 / 365.0).abs() < 1e-9);
        let m = progress("month", "", "", now).unwrap();
        assert!((m.fraction - 1.5 / 31.0).abs() < 1e-9);
        // 2026-07-02 is a Thursday: Monday 06-29 + 3.5 days.
        let wk = progress("week", "", "", now).unwrap();
        assert_eq!(wk.start, dt("2026-06-29 00:00"));
        assert!((wk.fraction - 3.5 / 7.0).abs() < 1e-9);
        let dy = progress("day", "", "", now).unwrap();
        assert!((dy.fraction - 0.5).abs() < 1e-9);
        let c = progress("custom", "2026-07-01", "2026-07-04", now).unwrap();
        assert!((c.fraction - 1.5 / 4.0).abs() < 1e-9);
        assert!(progress("custom", "2026-07-04", "2026-07-01", now).is_none());
        assert_eq!(progress("custom", "2027-01-01", "2027-02-01", now).unwrap().fraction, 0.0);
        // Leap year: 2028 has 366 days.
        let y = progress("year", "", "", dt("2028-12-31 00:00")).unwrap();
        assert!((y.fraction - 365.0 / 366.0).abs() < 1e-9);
    }

    #[test]
    fn ean13() {
        assert_eq!(ean13_check("400638133393"), Some(1));
        assert_eq!(ean13_full("400638133393").as_deref(), Some("4006381333931"));
        assert_eq!(ean13_full("4006381333931").as_deref(), Some("4006381333931"));
        assert_eq!(ean13_full("4006381333932"), None);
        assert_eq!(ean13_check("978014300723"), Some(4));
        assert_eq!(ean13_full("12345"), None);
        assert_eq!(ean13_check("40063813339a"), None);
    }

    #[test]
    fn load_and_save() {
        let dir = std::env::temp_dir().join(format!("dwbar-widgets-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("widgets.json");
        assert_eq!(Doc::load_from(&path), Doc::default());
        let doc = Doc { items: vec![w("w_a", 1)], ..Default::default() };
        doc.save_to(&path).unwrap();
        assert_eq!(Doc::load_from(&path), doc);
        std::fs::write(&path, "{nope").unwrap();
        assert_eq!(Doc::load_from(&path), Doc::default());
        assert!(dir.join("widgets.bad.json").is_file());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
