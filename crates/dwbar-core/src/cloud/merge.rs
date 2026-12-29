//! `GET /api/state` → what the usage panel and the account page show: every device of the
//! account (online dot, battery, Bluetooth batteries) and the AIs that only other devices
//! report, merged as api.md says (same `agent` + same `account` hash → one entry, the newest
//! `updated` wins; `sources` are the devices that reported it).
use super::api::{AgentV2, BatteryV2, BluetoothV2, RemoteDevice, StateResponse};
use super::snapshot::account_hash;
use crate::quota::{Reading, Window};
use serde::Serialize;

/// A device counts as online when it uploaded within this long.
pub const ONLINE_SECS: i64 = 50 * 60;

/// How long an iPhone's or iPad's own battery stays worth showing (with its age). iOS decides
/// when an app may run in the background, often hours apart, so a phone can't send the
/// computers' 30-minute heartbeat. Its Bluetooth devices still go by [`ONLINE_SECS`].
pub const PHONE_BATTERY_SECS: i64 = 6 * 3600;

/// AIs that can only be read on a computer where their own app is open, with nothing to sign
/// in to here. Closed on this computer, another computer's numbers stand in (see [`stand_in`]).
const ONLY_WHILE_OPEN: [&str; 1] = ["antigravity"];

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
    /// The device these numbers are from.
    pub device: String,
    /// That device is online, so it would have said so if it could not read the AI any more.
    pub live: bool,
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

fn online(d: &RemoteDevice, server_now: i64) -> bool {
    if d.updated > 0 {
        server_now - d.updated <= ONLINE_SECS
    } else {
        d.online
    }
}

/// Merge the agents of every device but `skip_id` (this computer).
pub fn merge_agents(devices: &[RemoteDevice], skip_id: &str, server_now: i64) -> Vec<RemoteAgent> {
    // (entry, its device) of every agent reported elsewhere.
    let mut all: Vec<(&AgentV2, &RemoteDevice)> = Vec::new();
    for d in devices.iter().filter(|d| d.id != skip_id) {
        for a in d.snapshot.iter().flat_map(|s| s.agents.iter()) {
            if !a.agent.is_empty() {
                all.push((a, d));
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
    type Group<'a> = ((String, Option<String>), Vec<(&'a AgentV2, &'a RemoteDevice)>);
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
            // The newest good reading wins, from a device that is online if there is one; a newer
            // error only shows when nothing is good.
            let good = |live: bool| list.iter().find(|(a, d)| a.ok && (!live || online(d, server_now)));
            let (best, from) = *good(true).or_else(|| good(false)).unwrap_or(&list[0]);
            let mut sources: Vec<String> = Vec::new();
            for (_, dev) in &list {
                if !sources.contains(&dev.name) {
                    sources.push(dev.name.clone());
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
                device: from.name.clone(),
                live: online(from, server_now),
                installed: true,
                remote: true,
            }
        })
        .collect();
    out.sort_by(|a, b| agent_order(&a.agent).cmp(&agent_order(&b.agent)).then_with(|| a.name.cmp(&b.name)));
    out
}

/// The same AI with the same account (or either side doesn't know the account).
fn same(l: &Reading, r: &RemoteAgent, account_id: &str) -> bool {
    let mine = account_hash(account_id, l.account.as_deref());
    l.agent == r.agent && (mine.is_none() || r.account_hash.is_none() || mine == r.account_hash)
}

/// This computer has numbers of its own to show rather than `r`'s. Not the last ones from
/// before the app was closed (they are kept for a while, with a notice) when `r`'s are newer.
fn has_own(l: &Reading, r: &RemoteAgent) -> bool {
    let left_over = ONLY_WHILE_OPEN.contains(&l.agent.as_str()) && l.notice.is_some();
    l.ok && !(left_over && r.live && r.updated > l.updated)
}

/// A remote entry is already on screen when this computer shows the same AI with the same
/// account. A reading that failed here hides only numbers that are old as well.
fn covered(r: &RemoteAgent, local: &[Reading], account_id: &str) -> bool {
    local.iter().any(|l| l.installed && same(l, r, account_id) && (has_own(l, r) || !r.live))
}

/// The readings as the pages show them: an AI that is closed on this computer but open on
/// another one takes that computer's numbers (and leaves `view.agents`, so it is on screen
/// once). For the screen only: what this computer uploads stays its own.
pub fn stand_in(local: &[Reading], view: &mut RemoteView, account_id: &str) -> Vec<Reading> {
    let mut shown = local.to_vec();
    for l in shown.iter_mut().filter(|l| ONLY_WHILE_OPEN.contains(&l.agent.as_str())) {
        let newest = (0..view.agents.len())
            .filter(|&i| view.agents[i].live && same(l, &view.agents[i], account_id) && !has_own(l, &view.agents[i]))
            .max_by_key(|&i| view.agents[i].updated);
        if let Some(i) = newest {
            let r = view.agents.remove(i);
            *l = Reading {
                name: r.name,
                installed: true,
                source: None,
                ok: true,
                plan: r.plan,
                account: None,
                balance: None,
                windows: r
                    .windows
                    .into_iter()
                    .map(|w| Window {
                        period: super::snapshot::period_from(&w.period),
                        label: w.label,
                        used_percent: w.used_percent,
                        resets_at: w.resets_at,
                        group: w.group,
                    })
                    .collect(),
                notice: None,
                updated: r.updated,
                device: Some(r.device),
                ..l.clone()
            };
        }
    }
    shown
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
            let online = online(d, server_now);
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
    let agents = merge_agents(&state.devices, own_id, server_now)
        .into_iter()
        .filter(|a| a.ok && !a.windows.is_empty() && !covered(a, local, account_id))
        .collect();
    RemoteView { at: Some(fetched_at), devices, agents }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cloud::api::{SnapshotV2, WindowV2};
    use crate::quota::Period;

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
        let m = merge_agents(&devices, "me", 100);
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
        let m = merge_agents(&devices, "me", 100);
        assert_eq!(m.len(), 1);
        assert_eq!(m[0].windows[0].used_percent, 30.0);
        assert_eq!(m[0].sources, vec!["B", "A"]);
        // With two accounts it can't tell which: it stays on its own.
        let devices = vec![
            device("a", "A", 90, vec![agent("claude", Some("h1"), 90, 10.0, true), agent("claude", Some("h2"), 90, 10.0, true)]),
            device("b", "B", 95, vec![agent("claude", None, 95, 30.0, true)]),
        ];
        assert_eq!(merge_agents(&devices, "me", 100).len(), 3);
    }

    #[test]
    fn a_newer_error_does_not_hide_good_numbers() {
        let devices = vec![
            device("a", "A", 90, vec![agent("codex", None, 90, 40.0, true)]),
            device("b", "B", 99, vec![agent("codex", None, 99, 0.0, false)]),
        ];
        let m = merge_agents(&devices, "me", 100);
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

    fn antigravity(account: Option<&str>, ok: bool, updated: i64) -> Reading {
        let mut r = Reading::empty("antigravity", "Antigravity");
        r.account = account.map(str::to_owned);
        r.ok = ok;
        r.updated = updated;
        if ok {
            r.windows.push(Window { period: Period::FiveHour, label: "5 小時".into(), used_percent: 11.0, resets_at: None, group: None });
        } else {
            r.notice = Some("打開 Antigravity 後就會顯示用量".into());
        }
        r
    }

    /// What the pages get: (used %, device) of this computer's Antigravity entry, and how many
    /// more Antigravity cards there are.
    fn screen(devices: Vec<RemoteDevice>, local: Reading) -> (Option<f64>, Option<String>, usize) {
        let state = StateResponse { now: 10_000, devices };
        let local = [local];
        let mut v = view(Some(&state), 10_000, "me", "acc", &local, 10_000);
        let shown = stand_in(&local, &mut v, "acc");
        assert_eq!(shown.len(), 1);
        let q = &shown[0];
        assert_eq!(q.ok, !q.windows.is_empty());
        (q.windows.first().map(|w| w.used_percent), q.device.clone(), v.agents.len())
    }

    #[test]
    fn antigravity_open_on_either_computer_shows() {
        let h = account_hash("acc", Some("me@x.com")).unwrap();
        let mac = |updated: i64, ok: bool| vec![
            device("me", "PC", 9_990, vec![]),
            device("mac", "Mac mini", updated, vec![agent("antigravity", Some(&h), updated, 40.0, ok)]),
        ];
        let theirs = (Some(40.0), Some("Mac mini".to_string()), 0);
        // Closed here, open there. Installed here or not makes no difference.
        assert_eq!(screen(mac(9_900, true), antigravity(None, false, 9_990)), theirs);
        let mut absent = antigravity(None, false, 9_990);
        absent.installed = false;
        assert_eq!(screen(mac(9_900, true), absent), theirs);
        // Open on both, or only here: this computer's own numbers, once.
        assert_eq!(screen(mac(9_995, true), antigravity(Some("me@x.com"), true, 9_990)), (Some(11.0), None, 0));
        assert_eq!(screen(mac(9_995, true), antigravity(None, true, 9_990)), (Some(11.0), None, 0));
        assert_eq!(screen(mac(9_995, false), antigravity(Some("me@x.com"), true, 9_990)), (Some(11.0), None, 0));
        // Just closed here: the last numbers are kept with a notice, and give way to newer ones.
        let mut kept = antigravity(Some("me@x.com"), true, 9_800);
        kept.notice = Some("打開 Antigravity 後就會顯示用量".into());
        assert_eq!(screen(mac(9_900, true), kept.clone()), theirs);
        assert_eq!(screen(mac(9_700, true), kept), (Some(11.0), None, 0));
    }

    #[test]
    fn antigravity_closed_on_both_shows_no_old_numbers() {
        let nothing = (None, None, 0);
        let closed = || antigravity(None, false, 9_990);
        let mac = |updated: i64, ok: bool| vec![device("mac", "Mac mini", updated, vec![agent("antigravity", Some("h"), updated, 40.0, ok)])];
        assert_eq!(screen(mac(9_900, false), closed()), nothing);
        // The other computer is asleep or off: it can't say that the app is closed.
        assert_eq!(screen(mac(10_000 - ONLINE_SECS - 1, true), closed()), nothing);
        assert_eq!(screen(vec![], closed()), nothing);
    }

    #[test]
    fn two_antigravity_accounts_stay_apart() {
        let h1 = account_hash("acc", Some("me@x.com")).unwrap();
        let h2 = account_hash("acc", Some("work@x.com")).unwrap();
        let devices = || vec![
            device("mac", "Mac mini", 9_900, vec![agent("antigravity", Some(&h1), 9_900, 40.0, true)]),
            device("air", "MacBook Air", 9_950, vec![agent("antigravity", Some(&h2), 9_950, 70.0, true)]),
        ];
        // Closed here: the newest stands in, the other keeps its own card.
        assert_eq!(screen(devices(), antigravity(None, false, 9_990)), (Some(70.0), Some("MacBook Air".into()), 1));
        // Open here with one of them: only the other one is extra.
        assert_eq!(screen(devices(), antigravity(Some("me@x.com"), true, 9_990)), (Some(11.0), None, 1));
        // The numbers are named after the computer they are from, not one that failed later.
        let devices = vec![
            device("mac", "Mac mini", 9_900, vec![agent("antigravity", Some(&h1), 9_900, 40.0, true)]),
            device("air", "MacBook Air", 9_950, vec![agent("antigravity", None, 9_950, 0.0, false)]),
        ];
        assert_eq!(screen(devices, antigravity(None, false, 9_990)), (Some(40.0), Some("Mac mini".into()), 0));
    }

    #[test]
    fn a_failed_reading_here_does_not_hide_a_live_one() {
        let mac = |updated: i64| StateResponse { now: 10_000, devices: vec![device("mac", "Mac mini", updated, vec![agent("claude", Some("h"), updated, 40.0, true)])] };
        let local = [Reading::failed("claude", "Claude", "尚未連結帳號")];
        let mut v = view(Some(&mac(9_900)), 10_000, "me", "acc", &local, 10_000);
        assert_eq!(v.agents.len(), 1);
        // Claude can be linked here, so its own card (with the button) stays as it is.
        assert_eq!(stand_in(&local, &mut v, "acc"), local);
        assert_eq!(v.agents.len(), 1);
        let v = view(Some(&mac(10_000 - ONLINE_SECS - 1)), 10_000, "me", "acc", &local, 10_000);
        assert!(v.agents.is_empty());
    }
}
