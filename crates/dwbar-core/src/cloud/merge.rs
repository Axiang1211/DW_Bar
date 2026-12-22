//! `GET /api/state` → what the usage panel and the account page show: every device of the
//! account (online dot, battery, Bluetooth batteries) and the AIs that only other devices
//! report, merged as api.md says (same `agent` + same `account` hash → one entry, the newest
//! `updated` wins; `sources` are the devices that reported it).
use super::api::{AgentV2, BatteryV2, BluetoothV2, RemoteDevice, StateResponse};
use super::snapshot::account_hash;
use crate::quota::Reading;
use serde::Serialize;

/// A device counts as online when it uploaded within this long.
pub const ONLINE_SECS: i64 = 50 * 60;

/// How long an iPhone's or iPad's own battery stays worth showing (with its age). iOS decides
/// when an app may run in the background, often hours apart, so a phone can't send the
/// computers' 30-minute heartbeat. Its Bluetooth devices still go by [`ONLINE_SECS`].
pub const PHONE_BATTERY_SECS: i64 = 6 * 3600;

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct RemoteWindow {
    pub period: String,
    pub label: String,
    pub group: Option<String>,
    /// Same name as a local reading's window, so the pages draw both alike.
    pub used_percent: f64,
    pub resets_at: Option<i64>,
}

/// An AI as other devices report it, shaped like a local reading for the pages.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct RemoteAgent {
    pub agent: String,
    pub name: String,
    pub ok: bool,
    pub plan: Option<String>,
    pub notice: Option<String>,
    pub updated: i64,
    /// The salted account hash (never an email).
    pub account_hash: Option<String>,
    pub windows: Vec<RemoteWindow>,
    /// Names of the devices that reported it, newest first.
    pub sources: Vec<String>,
    pub installed: bool,
    pub remote: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct DeviceRow {
    pub id: String,
    pub name: String,
    pub os: String,
    pub kind: String,
    pub app_version: Option<String>,
    pub updated: i64,
    pub online: bool,
    /// This computer.
    pub this: bool,
    pub battery: Option<BatteryV2>,
    /// The battery is recent enough to show: online, or a phone / tablet seen within
    /// [`PHONE_BATTERY_SECS`].
    pub battery_fresh: bool,
    pub bluetooth: Vec<BluetoothV2>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct RemoteView {
    /// Local Unix seconds of the `/api/state` this was built from.
    pub at: Option<i64>,
    /// This computer first, then online devices, then by last update.
    pub devices: Vec<DeviceRow>,
    /// AIs reported by other devices that this computer does not show itself.
    pub agents: Vec<RemoteAgent>,
}

fn agent_order(agent: &str) -> usize {
    crate::config::AGENTS.iter().position(|a| *a == agent).unwrap_or(usize::MAX)
}

/// Merge the agents of every device but `skip_id` (this computer).
pub fn merge_agents(devices: &[RemoteDevice], skip_id: &str) -> Vec<RemoteAgent> {
    // (entry, device name) of every agent reported elsewhere.
    let mut all: Vec<(&AgentV2, &str)> = Vec::new();
    for d in devices.iter().filter(|d| d.id != skip_id) {
        for a in d.snapshot.iter().flat_map(|s| s.agents.iter()) {
            if !a.agent.is_empty() {
                all.push((a, d.name.as_str()));
            }
        }
    }
    // Group by (agent, hash). An entry without a hash joins its agent's one hashed group
    // when there is exactly one; otherwise it stays in the (agent, none) group.
    let mut keys: Vec<(String, Option<String>)> = Vec::new();
    for (a, _) in &all {
        let k = (a.agent.clone(), a.account.clone());
        if !keys.contains(&k) {
            keys.push(k);
        }
    }
    let key_of = |a: &AgentV2| -> (String, Option<String>) {
        if a.account.is_some() {
            return (a.agent.clone(), a.account.clone());
        }
        let hashed: Vec<_> = keys.iter().filter(|(ag, h)| *ag == a.agent && h.is_some()).collect();
        if hashed.len() == 1 {
            hashed[0].clone()
        } else {
            (a.agent.clone(), None)
        }
    };
    type Group<'a> = ((String, Option<String>), Vec<(&'a AgentV2, &'a str)>);
    let mut groups: Vec<Group> = Vec::new();
    for (a, dev) in &all {
        let k = key_of(a);
        match groups.iter_mut().find(|(gk, _)| *gk == k) {
            Some((_, list)) => list.push((a, dev)),
            None => groups.push((k, vec![(a, dev)])),
        }
    }
    let mut out: Vec<RemoteAgent> = groups
        .into_iter()
        .map(|((agent, hash), mut list)| {
            list.sort_by_key(|x| std::cmp::Reverse(x.0.updated));
            // The newest good reading wins; a newer error only shows when nothing is good.
            let best = list.iter().find(|(a, _)| a.ok).unwrap_or(&list[0]).0;
            let mut sources: Vec<String> = Vec::new();
            for (_, dev) in &list {
                if !sources.iter().any(|s| s == dev) {
                    sources.push(dev.to_string());
                }
            }
            RemoteAgent {
                agent,
                name: if best.name.is_empty() { best.agent.clone() } else { best.name.clone() },
                ok: best.ok,
                plan: best.plan.clone(),
                notice: best.notice.clone(),
                updated: best.updated,
                account_hash: hash,
                windows: best
                    .windows
                    .iter()
                    .map(|w| RemoteWindow {
                        period: w.period.clone(),
                        label: w.label.clone(),
                        group: w.group.clone(),
                        used_percent: w.used.clamp(0.0, 100.0),
                        resets_at: w.resets_at,
                    })
                    .collect(),
                sources,
                installed: true,
                remote: true,
            }
        })
        .collect();
    out.sort_by(|a, b| agent_order(&a.agent).cmp(&agent_order(&b.agent)).then_with(|| a.name.cmp(&b.name)));
    out
}

/// A remote entry is already on screen when this computer shows the same AI with the same
/// account (or either side doesn't know the account).
fn covered(r: &RemoteAgent, local: &[Reading], account_id: &str) -> bool {
    local.iter().filter(|l| l.installed && l.agent == r.agent).any(|l| {
        let mine = account_hash(account_id, l.account.as_deref());
        mine.is_none() || r.account_hash.is_none() || mine == r.account_hash
    })
}

/// Everything the pages need from the last `/api/state`.
pub fn view(state: Option<&StateResponse>, fetched_at: i64, own_id: &str, account_id: &str, local: &[Reading], now: i64) -> RemoteView {
    let Some(state) = state else { return RemoteView::default() };
    // The server's clock, now (online is judged against it).
    let server_now = if state.now > 0 { now + (state.now - fetched_at) } else { now };
    let mut devices: Vec<DeviceRow> = state
        .devices
        .iter()
        .map(|d| {
            let age = server_now - d.updated;
            let online = if d.updated > 0 { age <= ONLINE_SECS } else { d.online };
            let phone = d.kind == "phone" || d.os == "ios";
            DeviceRow {
                id: d.id.clone(),
                name: if d.name.is_empty() { d.id.chars().take(8).collect() } else { d.name.clone() },
                os: d.os.clone(),
                kind: d.kind.clone(),
                app_version: d.app_version.clone(),
                updated: d.updated,
                online,
                this: d.id == own_id,
                battery: d.snapshot.as_ref().and_then(|s| s.battery.clone()),
                battery_fresh: online || (phone && d.updated > 0 && age <= PHONE_BATTERY_SECS),
                bluetooth: d.snapshot.as_ref().map(|s| s.bluetooth.clone()).unwrap_or_default(),
            }
        })
        .collect();
    devices.sort_by(|a, b| b.this.cmp(&a.this).then(b.online.cmp(&a.online)).then(b.updated.cmp(&a.updated)));
    let agents = merge_agents(&state.devices, own_id)
        .into_iter()
        .filter(|a| a.ok && !a.windows.is_empty() && !covered(a, local, account_id))
        .collect();
    RemoteView { at: Some(fetched_at), devices, agents }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cloud::api::{SnapshotV2, WindowV2};

    fn agent(id: &str, hash: Option<&str>, updated: i64, used: f64, ok: bool) -> AgentV2 {
        AgentV2 {
            agent: id.into(),
            name: id.to_uppercase(),
            ok,
            updated,
            account: hash.map(str::to_owned),
            windows: vec![WindowV2 { period: "five_hour".into(), label: "5 小時".into(), group: None, used, resets_at: Some(updated + 100) }],
            ..Default::default()
        }
    }

    fn device(id: &str, name: &str, updated: i64, agents: Vec<AgentV2>) -> RemoteDevice {
        RemoteDevice {
            id: id.into(),
            name: name.into(),
            os: "macos".into(),
            kind: "computer".into(),
            updated,
            online: true,
            snapshot: Some(SnapshotV2 { v: 2, at: updated, agents, ..Default::default() }),
            ..Default::default()
        }
    }

    #[test]
    fn same_account_merges_newest_wins() {
        let devices = vec![
            device("me", "This PC", 100, vec![agent("claude", Some("h1"), 100, 99.0, true)]),
            device("mac", "Mac mini", 90, vec![agent("claude", Some("h1"), 90, 10.0, true), agent("codex", None, 90, 5.0, true)]),
            device("air", "MacBook Air", 95, vec![agent("claude", Some("h1"), 95, 20.0, true), agent("claude", Some("h2"), 80, 50.0, true)]),
        ];
        let m = merge_agents(&devices, "me");
        assert_eq!(m.len(), 3);
        let c1 = m.iter().find(|a| a.account_hash.as_deref() == Some("h1")).unwrap();
        assert_eq!(c1.windows[0].used_percent, 20.0, "newest of the other devices");
        assert_eq!(c1.sources, vec!["MacBook Air", "Mac mini"]);
        let c2 = m.iter().find(|a| a.account_hash.as_deref() == Some("h2")).unwrap();
        assert_eq!(c2.sources, vec!["MacBook Air"]);
        assert_eq!(m[0].agent, "claude", "display order follows AGENTS");
        assert_eq!(m.last().unwrap().agent, "codex");
    }

    #[test]
    fn unhashed_joins_the_only_hashed_group() {
        let devices = vec![
            device("a", "A", 90, vec![agent("claude", Some("h1"), 90, 10.0, true)]),
            device("b", "B", 95, vec![agent("claude", None, 95, 30.0, true)]),
        ];
        let m = merge_agents(&devices, "me");
        assert_eq!(m.len(), 1);
        assert_eq!(m[0].windows[0].used_percent, 30.0);
        assert_eq!(m[0].sources, vec!["B", "A"]);
        // With two accounts it can't tell which: it stays on its own.
        let devices = vec![
            device("a", "A", 90, vec![agent("claude", Some("h1"), 90, 10.0, true), agent("claude", Some("h2"), 90, 10.0, true)]),
            device("b", "B", 95, vec![agent("claude", None, 95, 30.0, true)]),
        ];
        assert_eq!(merge_agents(&devices, "me").len(), 3);
    }

    #[test]
    fn a_newer_error_does_not_hide_good_numbers() {
        let devices = vec![
            device("a", "A", 90, vec![agent("codex", None, 90, 40.0, true)]),
            device("b", "B", 99, vec![agent("codex", None, 99, 0.0, false)]),
        ];
        let m = merge_agents(&devices, "me");
        assert!(m[0].ok);
        assert_eq!(m[0].windows[0].used_percent, 40.0);
    }

    #[test]
    fn a_phones_battery_outlives_its_heartbeat() {
        let phone = |id: &str, age: i64| RemoteDevice { os: "ios".into(), kind: "phone".into(), ..device(id, "iPad", 100_000 - age, vec![]) };
        let state = StateResponse {
            now: 100_000,
            devices: vec![
                phone("now", 60),
                phone("hours", 3 * 3600),
                phone("old", PHONE_BATTERY_SECS + 1),
                device("pc", "PC", 100_000 - 3 * 3600, vec![]),
            ],
        };
        let v = view(Some(&state), 100_000, "me", "acc", &[], 100_000);
        let row = |id: &str| v.devices.iter().find(|d| d.id == id).map(|d| (d.online, d.battery_fresh)).unwrap();
        assert_eq!(row("now"), (true, true));
        assert_eq!(row("hours"), (false, true));
        assert_eq!(row("old"), (false, false));
        assert_eq!(row("pc"), (false, false), "computers have a heartbeat: silent means offline");
    }

    #[test]
    fn view_hides_what_this_computer_shows() {
        let acct = "acc";
        let mine = account_hash(acct, Some("me@x.com")).unwrap();
        let other = account_hash(acct, Some("work@x.com")).unwrap();
        let state = StateResponse {
            now: 10_000,
            devices: vec![
                device("me", "This PC", 9_990, vec![]),
                device("mac", "Mac mini", 9_000, vec![
                    agent("claude", Some(&mine), 9_000, 10.0, true),
                    agent("claude", Some(&other), 9_000, 30.0, true),
                    agent("gemini", None, 9_000, 50.0, true),
                    agent("cursor", None, 9_000, 0.0, false),
                ]),
                device("old", "Old PC", 10_000 - ONLINE_SECS - 1, vec![]),
            ],
        };
        let mut local = Reading::empty("claude", "Claude");
        local.ok = true;
        local.account = Some("ME@x.com".into());
        // Local clock 100 s behind the server's.
        let v = view(Some(&state), 9_900, "me", acct, &[local], 9_900);
        let names: Vec<_> = v.agents.iter().map(|a| (a.agent.as_str(), a.account_hash.clone())).collect();
        assert_eq!(names, vec![("claude", Some(other.clone())), ("gemini", None)]);
        assert_eq!(v.agents[0].sources, vec!["Mac mini"]);
        assert!(v.devices[0].this && v.devices[0].online);
        assert!(v.devices.iter().find(|d| d.id == "mac").unwrap().online);
        assert!(!v.devices.iter().find(|d| d.id == "old").unwrap().online);
        assert_eq!(v.devices.last().unwrap().id, "old");
        assert_eq!(view(None, 0, "me", acct, &[], 0), RemoteView::default());
        // Nothing local: the same-account Claude shows too.
        let v = view(Some(&state), 9_900, "me", acct, &[], 9_900);
        assert_eq!(v.agents.len(), 3);
        // A local reading without an email covers every Claude.
        let mut anon = Reading::empty("claude", "Claude");
        anon.ok = true;
        let v = view(Some(&state), 9_900, "me", acct, &[anon], 9_900);
        assert_eq!(v.agents.len(), 1);
    }
}
