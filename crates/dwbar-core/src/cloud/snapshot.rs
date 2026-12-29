//! What this computer uploads (`PUT /api/devices/<id>`, snapshot v2), and when.
//!
//! Only installed AIs go up, with their windows, plan and notice; the AI account's email is
//! replaced by a salted hash so other devices can tell two accounts of one AI apart. Never
//! any credential, cookie, prompt or conversation.
use crate::battery::Battery;
use crate::devices::Device;
use crate::quota::{Period, Reading};
use serde_json::{json, Value};

/// A heartbeat upload at least this often, so other devices see this computer as online.
pub const HEARTBEAT_SECS: i64 = 30 * 60;
/// A failed heartbeat is retried this often.
pub const RETRY_SECS: i64 = 5 * 60;
/// The Worker answers 429 to a second PUT within 20 s.
pub const MIN_GAP_SECS: i64 = 21;

pub fn period(p: Period) -> &'static str {
    match p {
        Period::FiveHour => "five_hour",
        Period::Day => "day",
        Period::Week => "week",
        Period::Month => "month",
        Period::Other => "other",
    }
}

/// The other way round, for a snapshot read back.
pub fn period_from(s: &str) -> Period {
    [Period::FiveHour, Period::Day, Period::Week, Period::Month].into_iter().find(|p| period(*p) == s).unwrap_or(Period::Other)
}

/// `sha256(accountId + ':' + lower(email))`, first 16 hex; `None` without an email.
pub fn account_hash(account_id: &str, email: Option<&str>) -> Option<String> {
    let email = email.map(str::trim).filter(|e| e.contains('@'))?.to_lowercase();
    Some(super::sha256_hex(&format!("{account_id}:{email}"))[..16].to_string())
}

/// Snapshot v2 of this computer.
pub fn snapshot(readings: &[Reading], battery: Option<Battery>, bluetooth: &[Device], account_id: &str, now: i64) -> Value {
    let agents: Vec<Value> = readings
        .iter()
        .filter(|r| r.installed)
        .map(|r| {
            json!({
                "agent": r.agent,
                "name": r.name,
                "ok": r.ok,
                "plan": r.plan,
                "notice": r.notice,
                "updated": r.updated,
                "account": account_hash(account_id, r.account.as_deref()),
                "windows": r.windows.iter().map(|w| json!({
                    "period": period(w.period),
                    "label": w.label,
                    "group": w.group,
                    "used": (w.used_percent * 10.0).round() / 10.0,
                    "resets_at": w.resets_at,
                })).collect::<Vec<_>>(),
            })
        })
        .collect();
    let bluetooth: Vec<Value> = bluetooth
        .iter()
        .take(32)
        .map(|d| json!({ "id": d.id, "name": d.name, "kind": d.kind, "percent": d.percent.min(100), "charging": d.charging }))
        .collect();
    json!({
        "v": 2,
        "at": now,
        "battery": battery.map(|b| json!({ "percent": b.percent.min(100), "charging": b.charging, "low_power": b.low_power })),
        "agents": agents,
        "bluetooth": bluetooth,
    })
}

/// The whole `PUT /api/devices/<id>` body.
pub fn device_body(device: &super::Identity, app_version: &str, snapshot: &Value) -> Vec<u8> {
    json!({
        "name": device.name,
        "os": device.os,
        "kind": "computer",
        "app_version": app_version,
        "snapshot": snapshot,
    })
    .to_string()
    .into_bytes()
}

/// What changed enough to be worth an upload: whole percents, reset minutes, plan and
/// notice, the battery in 5 % steps (and Low Power Mode at once) and Bluetooth batteries in 10 % steps.
pub fn fingerprint(snapshot: &Value) -> String {
    let mut parts = Vec::new();
    for a in snapshot["agents"].as_array().into_iter().flatten() {
        parts.push(format!(
            "{}:{}:{}:{}:{}",
            a["agent"].as_str().unwrap_or(""),
            a["ok"],
            a["account"].as_str().unwrap_or("-"),
            a["plan"].as_str().unwrap_or("-"),
            a["notice"].as_str().unwrap_or("-")
        ));
        for w in a["windows"].as_array().into_iter().flatten() {
            parts.push(format!(
                "{}|{}={:.0}@{}",
                w["period"].as_str().unwrap_or(""),
                w["group"].as_str().unwrap_or(""),
                w["used"].as_f64().unwrap_or(0.0),
                w["resets_at"].as_i64().unwrap_or(0) / 60
            ));
        }
    }
    let b = &snapshot["battery"];
    if b.is_object() {
        parts.push(format!("bat={}:{}:{}", b["percent"].as_u64().unwrap_or(0) / 5, b["charging"], b["low_power"]));
    }
    for d in snapshot["bluetooth"].as_array().into_iter().flatten() {
        parts.push(format!("bt={}:{}:{}", d["id"].as_str().unwrap_or(""), d["percent"].as_u64().unwrap_or(0) / 10, d["charging"]));
    }
    parts.join(",")
}

/// When to upload: on change, and a heartbeat every [`HEARTBEAT_SECS`].
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct UploadClock {
    /// Fingerprint and time of the last successful upload.
    last: Option<(String, i64)>,
    /// Time of the last attempt.
    last_try: i64,
}

impl UploadClock {
    pub const fn new() -> Self {
        UploadClock { last: None, last_try: 0 }
    }

    /// Should `print` go up now? `changed_only`: a refresh just finished (upload on change);
    /// otherwise it is the minute tick (heartbeat, retries and changes held back by the gap).
    pub fn due(&self, print: &str, now: i64, changed_only: bool) -> bool {
        if self.last_try > 0 && now - self.last_try < MIN_GAP_SECS {
            return false;
        }
        match &self.last {
            None => changed_only || self.last_try == 0 || now - self.last_try >= RETRY_SECS,
            Some((last, at)) => {
                // A change (or one held back by the gap) goes up now.
                if last != print {
                    return true;
                }
                now - at >= HEARTBEAT_SECS && (changed_only || now - self.last_try >= RETRY_SECS || self.last_try <= *at)
            }
        }
    }

    pub fn tried(&mut self, now: i64) {
        self.last_try = now;
    }

    pub fn done(&mut self, print: String, now: i64) {
        self.last = Some((print, now));
    }

    /// Forget the last upload (after signing in): the next check sends at once.
    pub fn reset(&mut self) {
        *self = UploadClock::default();
    }

    pub fn last_upload(&self) -> Option<i64> {
        self.last.as_ref().map(|l| l.1)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::quota::Window;

    fn reading() -> Reading {
        let mut r = Reading::empty("antigravity", "Antigravity");
        r.ok = true;
        r.account = Some(" A@B.c ".into());
        r.windows.push(Window {
            period: Period::FiveHour,
            label: "Claude and GPT models · 5 小時".into(),
            group: Some("Claude and GPT models".into()),
            used_percent: 81.234,
            resets_at: Some(600),
        });
        r
    }

    #[test]
    fn shape() {
        let mut hidden = Reading::empty("cursor", "Cursor");
        hidden.installed = false;
        let bt = Device { id: "bt:a1".into(), name: "AirPods".into(), kind: "headphones".into(), percent: 80, charging: false };
        let s = snapshot(&[reading(), hidden], Some(Battery { percent: 60, charging: true, low_power: true }), &[bt], "acct", 5);
        assert_eq!(s["v"], 2);
        assert_eq!(s["agents"].as_array().unwrap().len(), 1);
        let a = &s["agents"][0];
        assert_eq!(a["account"], account_hash("acct", Some("a@b.c")).unwrap());
        assert_eq!(a["account"].as_str().unwrap().len(), 16);
        assert_eq!(a["windows"][0]["group"], "Claude and GPT models");
        assert_eq!(a["windows"][0]["used"], 81.2);
        assert_eq!(a["windows"][0]["period"], "five_hour");
        assert_eq!(s["battery"]["percent"], 60);
        assert_eq!(s["battery"]["low_power"], true);
        assert_eq!(s["bluetooth"][0]["kind"], "headphones");
        // No email anywhere in what is uploaded.
        let id = super::super::Identity { id: "0".repeat(32), name: "PC".into(), os: "windows" };
        let body = String::from_utf8(device_body(&id, "2.0.1", &s)).unwrap();
        assert!(!body.to_lowercase().contains("a@b.c"));
        assert!(body.contains("\"app_version\":\"2.0.1\""));
        let none = snapshot(&[], None, &[], "acct", 5);
        assert!(none["battery"].is_null());
    }

    #[test]
    fn hashes() {
        assert_eq!(account_hash("x", None), None);
        assert_eq!(account_hash("x", Some("Pro")), None);
        assert_eq!(account_hash("x", Some("Me@Mail.com")), account_hash("x", Some("me@mail.com")));
        assert_ne!(account_hash("x", Some("me@mail.com")), account_hash("y", Some("me@mail.com")));
        assert_eq!(account_hash("acc", Some("a@b.c")).unwrap(), sha256_prefix("acc:a@b.c"));
    }

    fn sha256_prefix(s: &str) -> String {
        super::super::sha256_hex(s)[..16].to_string()
    }

    #[test]
    fn fingerprint_ignores_noise() {
        let s1 = snapshot(&[reading()], Some(Battery { percent: 61, charging: false, low_power: false }), &[], "a", 1);
        let mut r = reading();
        r.windows[0].used_percent = 81.4;
        let s2 = snapshot(&[r], Some(Battery { percent: 63, charging: false, low_power: false }), &[], "a", 2);
        assert_eq!(fingerprint(&s1), fingerprint(&s2));
        let s3 = snapshot(&[reading()], Some(Battery { percent: 66, charging: false, low_power: false }), &[], "a", 3);
        assert_ne!(fingerprint(&s1), fingerprint(&s3));
        let s4 = snapshot(&[reading()], Some(Battery { percent: 61, charging: false, low_power: true }), &[], "a", 4);
        assert_ne!(fingerprint(&s1), fingerprint(&s4), "Low Power Mode goes up at once");
    }

    #[test]
    fn upload_timing() {
        let mut c = UploadClock::default();
        // First refresh: upload at once.
        assert!(c.due("a", 1000, true));
        c.tried(1000);
        // Failed: the tick retries after 5 minutes, not before.
        assert!(!c.due("a", 1100, false));
        assert!(c.due("a", 1000 + RETRY_SECS, false));
        c.tried(1300);
        c.done("a".into(), 1300);
        // Same numbers: nothing until the heartbeat.
        assert!(!c.due("a", 1400, true));
        assert!(!c.due("a", 1400, false));
        assert!(c.due("a", 1300 + HEARTBEAT_SECS, false));
        // A change goes up on refresh, but never within 21 s of the last try.
        assert!(!c.due("b", 1310, true));
        assert!(c.due("b", 1330, true));
        // …and a change held back by the gap goes out on the next tick.
        assert!(c.due("b", 1360, false));
        // A failed heartbeat is retried 5 minutes later.
        let hb = 1300 + HEARTBEAT_SECS;
        c.tried(hb);
        assert!(!c.due("a", hb + 60, false));
        assert!(c.due("a", hb + RETRY_SECS, false));
        assert_eq!(c.last_upload(), Some(1300));
        c.reset();
        assert!(c.due("a", 0, true));
    }
}
