//! Other devices' batteries (headphones, mice, keyboards…) for the taskbar's device blocks.
//!
//! * Windows: Bluetooth (classic and LE) devices that report a battery level, through SetupAPI.
//! * macOS: Apple HID peripherals from `ioreg`, plus connected Bluetooth devices from
//!   `system_profiler SPBluetoothDataType -json` (AirPods and other headphones).
//! * Elsewhere: nothing.
//!
//! The parsers are plain functions over text so they are unit-tested on any OS.
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Device {
    /// Stable id across reads: `"bt:" + Bluetooth address` (12 lower-case hex digits) when
    /// known, else `"bt:" + container id / serial`, else a hash of the OS's device id or name.
    /// A saved setting can point at it.
    pub id: String,
    /// Display name as the OS shows it ("AirPods Pro", "Magic Mouse", "WH-1000XM5").
    pub name: String,
    /// Rough kind for the icon: "headphones" | "mouse" | "keyboard" | "trackpad" | "gamepad" |
    /// "phone" | "other".
    pub kind: String,
    /// 0..=100
    pub percent: u8,
    /// true when known to be charging; false otherwise/unknown.
    pub charging: bool,
}

/// Connected peripherals that report a battery level. Empty when none or unsupported.
/// Never panics; may take up to ~2 s, so call it from a background thread.
pub fn read() -> Vec<Device> {
    std::panic::catch_unwind(read_os).unwrap_or_default()
}

fn read_os() -> Vec<Device> {
    #[cfg(windows)]
    {
        windows()
    }
    #[cfg(target_os = "macos")]
    {
        macos()
    }
    #[cfg(not(any(windows, target_os = "macos")))]
    {
        Vec::new()
    }
}

// ---------------------------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------------------------

/// Icon kind from an OS hint (Windows device class, macOS minor type) and the device name.
/// A hint that names a kind wins; otherwise the name's keywords decide.
#[cfg_attr(not(any(windows, target_os = "macos")), allow(dead_code))]
pub(crate) fn kind_for(name: &str, hint: &str) -> &'static str {
    match kind_from_words(&hint.to_lowercase()) {
        "other" => kind_from_words(&name.to_lowercase()),
        k => k,
    }
}

fn kind_from_words(s: &str) -> &'static str {
    let any = |words: &[&str]| words.iter().any(|w| s.contains(w));
    if any(&["trackpad", "touchpad"]) {
        "trackpad"
    } else if any(&["controller", "gamepad", "joystick", "joy-con", "joycon", "dualsense", "dualshock", "xbox"]) {
        "gamepad"
    } else if any(&["keyboard", "mx keys", "keychron"]) {
        "keyboard"
    } else if any(&["mouse", "mx master", "mx anywhere", "mx ergo"]) {
        "mouse"
    } else if any(&[
        "airpods", "headphone", "headset", "earphone", "earbud", "buds", "beats", "wh-1000", "wf-1000", "hands-free",
        "handsfree", "audio", "bose", "jabra", "sennheiser",
    ]) {
        // Before "phone": "headphone" / "earphone" contain it.
        "headphones"
    } else if any(&["iphone", "smartphone", "phone", "cellular", "galaxy s", "galaxy z", "pixel"]) {
        "phone"
    } else {
        "other"
    }
}

/// 12 lower-case hex digits from "AA:BB:CC:DD:EE:FF", "aa-bb-…" or "AABBCCDDEEFF"; `None` otherwise.
#[cfg_attr(not(any(windows, target_os = "macos")), allow(dead_code))]
pub(crate) fn norm_address(s: &str) -> Option<String> {
    let hex: String = s.chars().filter(|c| c.is_ascii_hexdigit()).collect::<String>().to_lowercase();
    let only_hex_and_seps = s.chars().all(|c| c.is_ascii_hexdigit() || matches!(c, ':' | '-' | ' '));
    (only_hex_and_seps && hex.len() == 12 && hex.chars().any(|c| c != '0')).then_some(hex)
}

/// FNV-1a, so an id built from a hash stays the same across builds (unlike `DefaultHasher`).
#[cfg_attr(not(any(windows, target_os = "macos")), allow(dead_code))]
pub(crate) fn stable_hash(s: &str) -> String {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in s.to_lowercase().bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    format!("{h:016x}")
}

/// Keep the first of each device: same id or same name (case-insensitive) counts as the same.
#[cfg_attr(not(any(windows, target_os = "macos")), allow(dead_code))]
pub(crate) fn dedupe(list: Vec<Device>) -> Vec<Device> {
    let mut out: Vec<Device> = Vec::new();
    for d in list {
        let name = d.name.trim().to_lowercase();
        if !out.iter().any(|o| o.id == d.id || o.name.trim().to_lowercase() == name) {
            out.push(d);
        }
    }
    out
}

// ---------------------------------------------------------------------------------------------
// macOS
// ---------------------------------------------------------------------------------------------

#[cfg(unix)]
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
fn macos() -> Vec<Device> {
    use std::time::Duration;
    let mut all = Vec::new();
    if let Some(text) = run("/usr/sbin/ioreg", &["-r", "-l", "-k", "BatteryPercent"], Duration::from_secs(3)) {
        all.extend(parse_ioreg(&text));
    }
    if let Some(json) = run("/usr/sbin/system_profiler", &["SPBluetoothDataType", "-json"], Duration::from_secs(5)) {
        all.extend(parse_system_profiler(&json));
    }
    dedupe(all)
}

/// Run a command and return its stdout, or `None` if it fails or runs past `timeout`.
#[cfg(unix)]
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
fn run(prog: &str, args: &[&str], timeout: std::time::Duration) -> Option<String> {
    use std::io::Read;
    use std::process::{Command, Stdio};
    let mut child = Command::new(prog)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    // Read on another thread so a big output can't fill the pipe while we wait.
    let mut stdout = child.stdout.take()?;
    let reader = std::thread::spawn(move || {
        let mut buf = Vec::new();
        let _ = stdout.read_to_end(&mut buf);
        buf
    });
    let start = std::time::Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) if start.elapsed() < timeout => std::thread::sleep(std::time::Duration::from_millis(25)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                let _ = reader.join();
                return None;
            }
        }
    }
    let buf = reader.join().ok()?;
    Some(String::from_utf8_lossy(&buf).into_owned())
}

/// `ioreg -r -l -k BatteryPercent`: one `+-o Name <class …>` block per registry entry, each
/// followed by `"Key" = value` lines. Apple peripherals (Magic Mouse/Keyboard/Trackpad) carry
/// `Product`, `BatteryPercent` and usually `BatteryStatusFlags` (bit 1 set while charging).
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub(crate) fn parse_ioreg(text: &str) -> Vec<Device> {
    use std::collections::HashMap;
    let mut blocks: Vec<HashMap<String, String>> = Vec::new();
    for line in text.lines() {
        let t = line.trim_start_matches([' ', '|', '\t']).trim();
        if t.starts_with("+-o") {
            blocks.push(HashMap::new());
            continue;
        }
        let (Some(block), Some(rest)) = (blocks.last_mut(), t.strip_prefix('"')) else { continue };
        let Some((key, value)) = rest.split_once("\" = ") else { continue };
        let value = value.trim();
        let value = value.strip_prefix('"').and_then(|v| v.strip_suffix('"')).unwrap_or(value);
        block.entry(key.to_string()).or_insert_with(|| value.to_string());
    }

    let mut out = Vec::new();
    for b in blocks {
        let Some(name) = b.get("Product").map(|s| s.trim()).filter(|s| !s.is_empty()) else { continue };
        let Some(percent) = b.get("BatteryPercent").and_then(|p| p.trim().parse::<u32>().ok()) else { continue };
        if b.get("Built-In").is_some_and(|v| v.eq_ignore_ascii_case("yes")) {
            continue;
        }
        let flags = b.get("BatteryStatusFlags").and_then(|f| f.trim().parse::<u32>().ok()).unwrap_or(0);
        let id = ["DeviceAddress", "SerialNumber"]
            .iter()
            .filter_map(|k| b.get(*k))
            .find_map(|v| norm_address(v))
            .or_else(|| b.get("SerialNumber").map(|s| s.trim().to_lowercase()).filter(|s| !s.is_empty()))
            .unwrap_or_else(|| stable_hash(name));
        out.push(Device {
            id: format!("bt:{id}"),
            name: name.to_string(),
            kind: kind_for(name, "").to_string(),
            percent: percent.min(100) as u8,
            charging: flags & 0b10 != 0,
        });
    }
    dedupe(out)
}

/// `system_profiler SPBluetoothDataType -json`. macOS 13+ lists `device_connected` /
/// `device_not_connected`; older versions list everything under `device_title` with
/// `device_isconnected`. Each entry is `{ "<name>": { "device_batteryLevelMain": "71%", … } }`.
/// AirPods report Left/Right/Case: the lower of Left and Right is used, the case is ignored.
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub(crate) fn parse_system_profiler(json: &str) -> Vec<Device> {
    use serde_json::Value;
    let Ok(root) = serde_json::from_str::<Value>(json) else { return Vec::new() };
    let pct = |v: Option<&Value>| -> Option<u8> {
        let s = v?.as_str()?.trim().trim_end_matches('%').trim();
        s.parse::<u32>().ok().map(|n| n.min(100) as u8)
    };
    let mut out = Vec::new();
    for ctl in root.get("SPBluetoothDataType").and_then(Value::as_array).into_iter().flatten() {
        for list in ["device_connected", "device_title"] {
            for entry in ctl.get(list).and_then(Value::as_array).into_iter().flatten() {
                for (name, props) in entry.as_object().into_iter().flatten() {
                    let name = name.trim();
                    if name.is_empty() {
                        continue;
                    }
                    let connected = props.get("device_isconnected").and_then(Value::as_str);
                    if connected.is_some_and(|c| c != "attrib_Yes") {
                        continue;
                    }
                    let main = pct(props.get("device_batteryLevelMain")).or_else(|| pct(props.get("device_batteryLevel")));
                    let buds = [pct(props.get("device_batteryLevelLeft")), pct(props.get("device_batteryLevelRight"))]
                        .into_iter()
                        .flatten()
                        .min();
                    let Some(percent) = main.or(buds) else { continue };
                    let address = props
                        .get("device_address")
                        .or_else(|| props.get("device_addr"))
                        .and_then(Value::as_str)
                        .and_then(norm_address);
                    let hint = props.get("device_minorType").and_then(Value::as_str).unwrap_or("");
                    out.push(Device {
                        id: format!("bt:{}", address.unwrap_or_else(|| stable_hash(name))),
                        name: name.to_string(),
                        kind: kind_for(name, hint).to_string(),
                        percent,
                        charging: false,
                    });
                }
            }
        }
    }
    dedupe(out)
}

// ---------------------------------------------------------------------------------------------
// Windows
// ---------------------------------------------------------------------------------------------

/// Bluetooth address from a PnP instance id, e.g.
/// `BTHENUM\{0000110b-…}_LOCALMFG&000f\7&1a2b3c4d&0&ACBF71123456_C00000000`,
/// `BTHLE\DEV_D1E2F3A4B5C6\7&3a…&0&D1E2F3A4B5C6`. Only for `BTH…` ids; GUIDs are skipped.
#[cfg_attr(not(windows), allow(dead_code))]
pub(crate) fn bt_address_from_instance_id(instance: &str) -> Option<String> {
    if !instance.to_ascii_uppercase().starts_with("BTH") {
        return None;
    }
    // Drop `{…}` service GUIDs: their last group is 12 hex digits too.
    let mut plain = String::with_capacity(instance.len());
    let mut depth = 0;
    for c in instance.chars() {
        match c {
            '{' => depth += 1,
            '}' => {
                depth = 0;
                plain.push('\\');
            }
            _ if depth == 0 => plain.push(c),
            _ => {}
        }
    }
    plain
        .split(|c: char| !c.is_ascii_alphanumeric())
        .filter(|t| t.len() == 12 && t.chars().all(|c| c.is_ascii_hexdigit()))
        .find_map(norm_address)
}

/// Windows names one headset several ways ("Headset (WH-1000XM5 Hands-Free AG Audio)",
/// "WH-1000XM5 Hands-Free AG", "WH-1000XM5 Avrcp Transport"); reduce them to "WH-1000XM5".
#[cfg_attr(not(windows), allow(dead_code))]
pub(crate) fn clean_win_name(name: &str) -> String {
    let mut s = name.trim().to_string();
    for wrapper in ["Headset (", "Headphones (", "Earphones (", "Speakers ("] {
        if s.len() > wrapper.len() + 1
            && s.is_char_boundary(wrapper.len())
            && s[..wrapper.len()].eq_ignore_ascii_case(wrapper)
            && s.ends_with(')')
        {
            s = s[wrapper.len()..s.len() - 1].trim().to_string();
            break;
        }
    }
    let suffixes = [
        " hands-free ag audio",
        " hands-free ag",
        " hands-free audio",
        " hands-free",
        " stereo",
        " avrcp transport",
        " avrcp",
    ];
    loop {
        let lower = s.to_lowercase();
        // Lower-casing keeps byte lengths for these ASCII suffixes, so the cut is on a boundary
        // as long as the cut point is a char boundary of `s` (checked).
        match suffixes.iter().find(|x| lower.ends_with(*x) && lower.len() > x.len()) {
            Some(x) if s.is_char_boundary(s.len() - x.len()) => s = s[..s.len() - x.len()].trim_end().to_string(),
            _ => break,
        }
    }
    s
}

/// One PnP node that reported a battery level.
#[cfg_attr(not(windows), allow(dead_code))]
#[derive(Clone, Debug)]
pub(crate) struct WinNode {
    pub instance: String,
    pub container: Option<String>,
    pub name: String,
    pub class: String,
    pub percent: u8,
}

/// Group the nodes of one physical device (same container id, else same address, else same
/// cleaned name), then one [`Device`] per group: the shortest cleaned name, the lowest level.
#[cfg_attr(not(windows), allow(dead_code))]
pub(crate) fn merge_win_nodes(nodes: Vec<WinNode>) -> Vec<Device> {
    struct Group {
        key: String,
        address: Option<String>,
        container: Option<String>,
        names: Vec<String>,
        hints: Vec<String>,
        percent: u8,
        first_instance: String,
    }
    let mut groups: Vec<Group> = Vec::new();
    for n in nodes {
        let name = clean_win_name(&n.name);
        if name.is_empty() {
            continue;
        }
        let address = bt_address_from_instance_id(&n.instance);
        let key = n
            .container
            .clone()
            .map(|c| format!("c:{c}"))
            .or_else(|| address.clone().map(|a| format!("a:{a}")))
            .unwrap_or_else(|| format!("n:{}", name.to_lowercase()));
        match groups.iter_mut().find(|g| g.key == key) {
            Some(g) => {
                g.names.push(name);
                g.hints.push(n.class);
                g.percent = g.percent.min(n.percent);
                if g.address.is_none() {
                    g.address = address;
                }
            }
            None => groups.push(Group {
                key,
                address,
                container: n.container,
                names: vec![name],
                hints: vec![n.class],
                percent: n.percent,
                first_instance: n.instance,
            }),
        }
    }
    let out = groups
        .into_iter()
        .map(|g| {
            let name = g.names.iter().min_by_key(|n| n.chars().count()).cloned().unwrap_or_default();
            let kind = g
                .hints
                .iter()
                .map(|h| kind_for(&name, h))
                .find(|k| *k != "other")
                .unwrap_or_else(|| kind_for(&name, ""));
            let id = g
                .address
                .or(g.container)
                .unwrap_or_else(|| stable_hash(if g.first_instance.is_empty() { &name } else { &g.first_instance }));
            Device { id: format!("bt:{id}"), name, kind: kind.to_string(), percent: g.percent.min(100), charging: false }
        })
        .collect();
    dedupe(out)
}

#[cfg(any(windows, feature = "lint-win"))]
#[cfg_attr(not(windows), allow(dead_code))]
fn windows() -> Vec<Device> {
    use windows_sys::core::GUID;
    use windows_sys::Win32::Devices::DeviceAndDriverInstallation::{
        SetupDiDestroyDeviceInfoList, SetupDiEnumDeviceInfo, SetupDiGetClassDevsW, DIGCF_ALLCLASSES, DIGCF_PRESENT,
        HDEVINFO, SP_DEVINFO_DATA,
    };
    use windows_sys::Win32::Devices::Properties::{
        DEVPKEY_Device_Class, DEVPKEY_Device_ContainerId, DEVPKEY_Device_DeviceDesc, DEVPKEY_Device_FriendlyName,
        DEVPKEY_Device_InstanceId, DEVPKEY_NAME, DEVPROP_TYPE_BOOLEAN, DEVPROP_TYPE_BYTE, DEVPROP_TYPE_GUID,
        DEVPROP_TYPE_STRING,
    };
    use windows_sys::Win32::Foundation::DEVPROPKEY;

    /// Bluetooth battery level (0–100, a byte), set by the hands-free / HID / GATT battery drivers.
    const BATTERY: DEVPROPKEY =
        DEVPROPKEY { fmtid: GUID::from_u128(0x104ea319_6ee2_4701_bd47_8ddbf425bbe5), pid: 2 };
    /// "Is connected" boolean on Bluetooth device nodes (classic nodes stay present while
    /// disconnected, with their last level). Missing on some nodes: then the node is kept.
    const CONNECTED: DEVPROPKEY =
        DEVPROPKEY { fmtid: GUID::from_u128(0x83da6326_97a6_4088_9453_a1923f573b29), pid: 15 };
    /// The computer's own container: not a peripheral, so not used to group nodes.
    const NO_CONTAINER: &str = "00000000-0000-0000-ffff-ffffffffffff";

    /// A property's type and raw bytes.
    unsafe fn prop(set: HDEVINFO, info: &SP_DEVINFO_DATA, key: &DEVPROPKEY) -> Option<(u32, Vec<u8>)> {
        use windows_sys::Win32::Devices::DeviceAndDriverInstallation::SetupDiGetDevicePropertyW;
        let mut ty = 0u32;
        let mut buf = vec![0u8; 256];
        let mut need = 0u32;
        let ok = SetupDiGetDevicePropertyW(set, info, key, &mut ty, buf.as_mut_ptr(), buf.len() as u32, &mut need, 0);
        if ok == 0 {
            if need as usize <= buf.len() || need > 64 * 1024 {
                return None;
            }
            buf = vec![0u8; need as usize];
            let ok =
                SetupDiGetDevicePropertyW(set, info, key, &mut ty, buf.as_mut_ptr(), buf.len() as u32, &mut need, 0);
            if ok == 0 {
                return None;
            }
        }
        buf.truncate((need as usize).min(buf.len()));
        Some((ty, buf))
    }
    unsafe fn prop_string(set: HDEVINFO, info: &SP_DEVINFO_DATA, key: &DEVPROPKEY) -> Option<String> {
        let (ty, buf) = prop(set, info, key)?;
        if ty != DEVPROP_TYPE_STRING {
            return None;
        }
        let wide: Vec<u16> = buf.chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect();
        let end = wide.iter().position(|&c| c == 0).unwrap_or(wide.len());
        let s = String::from_utf16_lossy(&wide[..end]).trim().to_string();
        (!s.is_empty()).then_some(s)
    }
    unsafe fn prop_byte(set: HDEVINFO, info: &SP_DEVINFO_DATA, key: &DEVPROPKEY) -> Option<u8> {
        let (ty, buf) = prop(set, info, key)?;
        (ty == DEVPROP_TYPE_BYTE).then(|| buf.first().copied()).flatten()
    }
    unsafe fn prop_bool(set: HDEVINFO, info: &SP_DEVINFO_DATA, key: &DEVPROPKEY) -> Option<bool> {
        let (ty, buf) = prop(set, info, key)?;
        (ty == DEVPROP_TYPE_BOOLEAN).then(|| buf.first().map(|&b| b != 0)).flatten()
    }
    unsafe fn prop_guid(set: HDEVINFO, info: &SP_DEVINFO_DATA, key: &DEVPROPKEY) -> Option<String> {
        let (ty, b) = prop(set, info, key)?;
        if ty != DEVPROP_TYPE_GUID || b.len() < 16 {
            return None;
        }
        let d1 = u32::from_le_bytes([b[0], b[1], b[2], b[3]]);
        let d2 = u16::from_le_bytes([b[4], b[5]]);
        let d3 = u16::from_le_bytes([b[6], b[7]]);
        let tail: String = b[10..16].iter().map(|x| format!("{x:02x}")).collect();
        Some(format!("{d1:08x}-{d2:04x}-{d3:04x}-{:02x}{:02x}-{tail}", b[8], b[9]))
    }

    let mut nodes = Vec::new();
    unsafe {
        let set = SetupDiGetClassDevsW(
            std::ptr::null(),
            std::ptr::null(),
            std::ptr::null_mut(),
            DIGCF_PRESENT | DIGCF_ALLCLASSES,
        );
        if set == -1 || set == 0 {
            return Vec::new();
        }
        for index in 0..20_000u32 {
            let mut info = SP_DEVINFO_DATA { cbSize: std::mem::size_of::<SP_DEVINFO_DATA>() as u32, ..Default::default() };
            if SetupDiEnumDeviceInfo(set, index, &mut info) == 0 {
                break; // ERROR_NO_MORE_ITEMS
            }
            let Some(level) = prop_byte(set, &info, &BATTERY) else { continue };
            if level > 100 || prop_bool(set, &info, &CONNECTED) == Some(false) {
                continue;
            }
            let Some(name) = prop_string(set, &info, &DEVPKEY_Device_FriendlyName)
                .or_else(|| prop_string(set, &info, &DEVPKEY_NAME))
                .or_else(|| prop_string(set, &info, &DEVPKEY_Device_DeviceDesc))
            else {
                continue;
            };
            nodes.push(WinNode {
                instance: prop_string(set, &info, &DEVPKEY_Device_InstanceId).unwrap_or_default(),
                container: prop_guid(set, &info, &DEVPKEY_Device_ContainerId).filter(|c| c != NO_CONTAINER),
                name,
                class: prop_string(set, &info, &DEVPKEY_Device_Class).unwrap_or_default(),
                percent: level,
            });
        }
        SetupDiDestroyDeviceInfoList(set);
    }
    merge_win_nodes(nodes)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kinds() {
        assert_eq!(kind_for("AirPods Pro", ""), "headphones");
        assert_eq!(kind_for("WH-1000XM5", ""), "headphones");
        assert_eq!(kind_for("Galaxy Buds2 Pro", ""), "headphones");
        assert_eq!(kind_for("Pixel Buds Pro", ""), "headphones");
        assert_eq!(kind_for("Bose QC45", ""), "headphones");
        assert_eq!(kind_for("Magic Mouse", ""), "mouse");
        assert_eq!(kind_for("MX Master 3S", ""), "mouse");
        assert_eq!(kind_for("Magic Keyboard with Touch ID", ""), "keyboard");
        assert_eq!(kind_for("MX Keys Mini", ""), "keyboard");
        assert_eq!(kind_for("Magic Trackpad", ""), "trackpad");
        assert_eq!(kind_for("Xbox Wireless Controller", ""), "gamepad");
        assert_eq!(kind_for("DualSense Wireless Controller", ""), "gamepad");
        assert_eq!(kind_for("阿翔的 iPhone", ""), "phone");
        assert_eq!(kind_for("Some Gadget", ""), "other");
        // Hints from the OS win over the name.
        assert_eq!(kind_for("JBL Tune 510BT", "Headphones"), "headphones");
        assert_eq!(kind_for("JBL Tune 510BT", "AudioEndpoint"), "headphones");
        assert_eq!(kind_for("M720 Triathlon", "Mouse"), "mouse");
        assert_eq!(kind_for("K380", "Keyboard"), "keyboard");
        // Uninformative hints fall back to the name.
        assert_eq!(kind_for("MX Master 3", "HIDClass"), "mouse");
        assert_eq!(kind_for("Unknown", "Bluetooth"), "other");
    }

    #[test]
    fn addresses() {
        assert_eq!(norm_address("AC:BF:71:12:34:56").as_deref(), Some("acbf71123456"));
        assert_eq!(norm_address("ac-bf-71-12-34-56").as_deref(), Some("acbf71123456"));
        assert_eq!(norm_address("00:00:00:00:00:00"), None);
        assert_eq!(norm_address("C02XK1ABJG5J"), None);
        assert_eq!(stable_hash("Magic Mouse"), stable_hash("magic mouse"));
    }

    const IOREG: &str = r#"+-o AppleDeviceManagementHIDEventService  <class AppleDeviceManagementHIDEventService, id 0x100000a3c, registered, matched, active, busy 0 (0 ms), retain 7>
    {
      "LowBatteryNotificationPercentage" = 2
      "PrimaryUsagePage" = 65280
      "BatteryFaultNotificationType" = "TPBatteryFault"
      "HasBattery" = Yes
      "VendorID" = 76
      "VersionNumber" = 0
      "Built-In" = No
      "DeviceAddress" = "a4-83-e7-1c-22-9b"
      "WakeReason" = "Host (0x01)"
      "Product" = "Magic Trackpad"
      "SerialNumber" = "a4-83-e7-1c-22-9b"
      "Transport" = "Bluetooth"
      "BatteryPercent" = 64
      "BatteryStatusFlags" = 0
      "ProductID" = 613
      "DeviceUsagePairs" = ({"DeviceUsagePage"=65280,"DeviceUsage"=11})
      "IOPersonalityPublisher" = "com.apple.driver.AppleTopCaseHIDEventDriver"
    }

+-o AppleDeviceManagementHIDEventService  <class AppleDeviceManagementHIDEventService, id 0x100000b51, registered, matched, active, busy 0 (0 ms), retain 7>
    {
      "LowBatteryNotificationPercentage" = 2
      "HasBattery" = Yes
      "Built-In" = No
      "DeviceAddress" = "f0-b3-ec-0a-11-7d"
      "Product" = "Magic Keyboard with Touch ID"
      "SerialNumber" = "F0B3EC0A117D"
      "Transport" = "Bluetooth"
      "BatteryPercent" = 100
      "BatteryStatusFlags" = 3
    }

+-o AppleDeviceManagementHIDEventService  <class AppleDeviceManagementHIDEventService, id 0x100000c02, registered, matched, active, busy 0 (0 ms), retain 6>
    {
      "Built-In" = No
      "DeviceAddress" = "a4-83-e7-1c-22-9b"
      "Product" = "Magic Trackpad"
      "BatteryPercent" = 64
    }

+-o AppleSmartBattery  <class AppleSmartBattery, id 0x100000234, registered, matched, active, busy 0 (0 ms), retain 6>
    {
      "Built-In" = Yes
      "BatteryPercent" = 88
    }
"#;

    #[test]
    fn ioreg() {
        let got = parse_ioreg(IOREG);
        assert_eq!(
            got,
            vec![
                Device {
                    id: "bt:a483e71c229b".into(),
                    name: "Magic Trackpad".into(),
                    kind: "trackpad".into(),
                    percent: 64,
                    charging: false,
                },
                Device {
                    id: "bt:f0b3ec0a117d".into(),
                    name: "Magic Keyboard with Touch ID".into(),
                    kind: "keyboard".into(),
                    percent: 100,
                    charging: true,
                },
            ]
        );
        assert!(parse_ioreg("").is_empty());
        assert!(parse_ioreg("garbage\n\"Product\" = \"x\"").is_empty());
    }

    const SP_NEW: &str = r#"{
  "SPBluetoothDataType" : [
    {
      "controller_properties" : {
        "controller_address" : "3C:A6:F6:00:11:22",
        "controller_chipset" : "BCM_4387",
        "controller_discoverable" : "attrib_off",
        "controller_firmwareVersion" : "22.1.534.1694",
        "controller_productID" : "0x4A0C",
        "controller_state" : "attrib_on",
        "controller_supportedServices" : "0x392039 < HFP AVRCP A2DP HID Braille AACP GATT SerialPort >",
        "controller_transport" : "PCIe",
        "controller_vendorID" : "0x004C (Apple)"
      },
      "device_connected" : [
        {
          "阿翔的AirPods Pro" : {
            "device_address" : "60:93:16:AB:CD:EF",
            "device_batteryLevelCase" : "48%",
            "device_batteryLevelLeft" : "100%",
            "device_batteryLevelRight" : "92%",
            "device_firmwareVersion" : "6F21",
            "device_minorType" : "Headphones",
            "device_productID" : "0x2014",
            "device_serialNumber" : "H3KXXXXXXXX",
            "device_services" : "0x980019 < HFP AVRCP A2DP AACP GATT >",
            "device_vendorID" : "0x004C"
          }
        },
        {
          "Magic Mouse" : {
            "device_address" : "D0:C0:50:12:34:56",
            "device_batteryLevelMain" : "71%",
            "device_minorType" : "Mouse",
            "device_productID" : "0x0269",
            "device_services" : "0x400000 < HID >",
            "device_vendorID" : "0x004C"
          }
        },
        {
          "WH-1000XM5" : {
            "device_address" : "AC:80:0A:01:02:03",
            "device_minorType" : "Headphones",
            "device_services" : "0x980019 < HFP AVRCP A2DP >"
          }
        },
        {
          "Xbox Wireless Controller" : {
            "device_address" : "44:16:22:AA:BB:CC",
            "device_batteryLevelMain" : "40%",
            "device_minorType" : "Gamepad"
          }
        }
      ],
      "device_not_connected" : [
        {
          "Magic Keyboard" : {
            "device_address" : "F0:B3:EC:0A:11:7D",
            "device_batteryLevelMain" : "55%",
            "device_minorType" : "Keyboard"
          }
        }
      ]
    }
  ]
}"#;

    /// macOS 12 and older: everything under `device_title`, with `device_isconnected`.
    const SP_OLD: &str = r#"{
  "SPBluetoothDataType" : [
    {
      "device_title" : [
        {
          "Galaxy Buds2" : {
            "device_addr" : "B0-4A-6A-11-22-33",
            "device_batteryLevelLeft" : "60%",
            "device_batteryLevelRight" : "65%",
            "device_isconnected" : "attrib_Yes",
            "device_minorType" : "Headset"
          }
        },
        {
          "Old Mouse" : {
            "device_addr" : "00-1F-20-44-55-66",
            "device_batteryLevel" : "20%",
            "device_isconnected" : "attrib_No"
          }
        }
      ]
    }
  ]
}"#;

    #[test]
    fn system_profiler() {
        let got = parse_system_profiler(SP_NEW);
        assert_eq!(
            got,
            vec![
                Device {
                    id: "bt:609316abcdef".into(),
                    name: "阿翔的AirPods Pro".into(),
                    kind: "headphones".into(),
                    percent: 92,
                    charging: false,
                },
                Device {
                    id: "bt:d0c050123456".into(),
                    name: "Magic Mouse".into(),
                    kind: "mouse".into(),
                    percent: 71,
                    charging: false,
                },
                Device {
                    id: "bt:441622aabbcc".into(),
                    name: "Xbox Wireless Controller".into(),
                    kind: "gamepad".into(),
                    percent: 40,
                    charging: false,
                },
            ]
        );
        let old = parse_system_profiler(SP_OLD);
        assert_eq!(old.len(), 1);
        assert_eq!(old[0].name, "Galaxy Buds2");
        assert_eq!(old[0].id, "bt:b04a6a112233");
        assert_eq!(old[0].percent, 60);
        assert_eq!(old[0].kind, "headphones");
        assert!(parse_system_profiler("").is_empty());
        assert!(parse_system_profiler("{\"SPBluetoothDataType\": 3}").is_empty());
    }

    #[test]
    fn macos_merge_prefers_ioreg() {
        // Magic Mouse shows in both: the ioreg one (with charging state) is kept.
        let ioreg = "+-o X <class X>\n{\n\"Product\" = \"Magic Mouse\"\n\"DeviceAddress\" = \"d0-c0-50-12-34-56\"\n\"BatteryPercent\" = 70\n\"BatteryStatusFlags\" = 3\n}\n";
        let mut all = parse_ioreg(ioreg);
        all.extend(parse_system_profiler(SP_NEW));
        let merged = dedupe(all);
        assert_eq!(merged.len(), 3);
        assert_eq!(merged[0].name, "Magic Mouse");
        assert_eq!(merged[0].percent, 70);
        assert!(merged[0].charging);
    }

    #[test]
    fn windows_instance_ids() {
        assert_eq!(
            bt_address_from_instance_id(
                r"BTHENUM\{0000111E-0000-1000-8000-00805F9B34FB}_LOCALMFG&005D\7&2A5E3B1&0&ACBF71123456_C00000000"
            )
            .as_deref(),
            Some("acbf71123456")
        );
        assert_eq!(
            bt_address_from_instance_id(r"BTHENUM\DEV_ACBF71123456\7&1F2E3D4C&0&BLUETOOTHDEVICE_ACBF71123456")
                .as_deref(),
            Some("acbf71123456")
        );
        assert_eq!(
            bt_address_from_instance_id(r"BTHLE\DEV_D1E2F3A4B5C6\7&3A1B2C3D&0&D1E2F3A4B5C6").as_deref(),
            Some("d1e2f3a4b5c6")
        );
        assert_eq!(
            bt_address_from_instance_id(
                r"BTHLEDEVICE\{00001812-0000-1000-8000-00805F9B34FB}_DEV_VID&02046D_PID&B023_REV&0007_D1E2F3A4B5C6\8&1A2B3C4D&0&0020"
            )
            .as_deref(),
            Some("d1e2f3a4b5c6")
        );
        assert_eq!(bt_address_from_instance_id(r"USB\VID_046D&PID_C52B\5&ACBF71123456"), None);
    }

    #[test]
    fn windows_names() {
        assert_eq!(clean_win_name("Headset (WH-1000XM5 Hands-Free AG Audio)"), "WH-1000XM5");
        assert_eq!(clean_win_name("WH-1000XM5 Hands-Free AG"), "WH-1000XM5");
        assert_eq!(clean_win_name("WH-1000XM5 Avrcp Transport"), "WH-1000XM5");
        assert_eq!(clean_win_name("Headphones (AirPods Pro Stereo)"), "AirPods Pro");
        assert_eq!(clean_win_name("MX Master 3"), "MX Master 3");
        assert_eq!(clean_win_name("Hands-Free"), "Hands-Free");
        assert_eq!(clean_win_name("阿翔的 Buds Hands-Free"), "阿翔的 Buds");
    }

    #[test]
    fn windows_merge() {
        let c = Some("1f2e3d4c-5b6a-7980-a1b2-c3d4e5f60718".to_string());
        let nodes = vec![
            WinNode {
                instance: r"BTHENUM\{0000111E-0000-1000-8000-00805F9B34FB}_LOCALMFG&005D\7&2A5E3B1&0&ACBF71123456_C00000000"
                    .into(),
                container: c.clone(),
                name: "WH-1000XM5 Hands-Free AG".into(),
                class: "System".into(),
                percent: 80,
            },
            WinNode {
                instance: r"BTHENUM\DEV_ACBF71123456\7&1F2E3D4C&0&BLUETOOTHDEVICE_ACBF71123456".into(),
                container: c,
                name: "WH-1000XM5".into(),
                class: "Bluetooth".into(),
                percent: 80,
            },
            WinNode {
                instance: r"BTHLE\DEV_D1E2F3A4B5C6\7&3A1B2C3D&0&D1E2F3A4B5C6".into(),
                container: None,
                name: "MX Master 3".into(),
                class: "Bluetooth".into(),
                percent: 55,
            },
            WinNode {
                instance: String::new(),
                container: None,
                name: "Mystery Pad".into(),
                class: "HIDClass".into(),
                percent: 30,
            },
        ];
        let got = merge_win_nodes(nodes);
        assert_eq!(got.len(), 3);
        assert_eq!(
            got[0],
            Device {
                id: "bt:acbf71123456".into(),
                name: "WH-1000XM5".into(),
                kind: "headphones".into(),
                percent: 80,
                charging: false
            }
        );
        assert_eq!(got[1].id, "bt:d1e2f3a4b5c6");
        assert_eq!(got[1].kind, "mouse");
        assert_eq!(got[2].id, format!("bt:{}", stable_hash("Mystery Pad")));
        assert_eq!(got[2].kind, "other");
    }

    #[test]
    fn read_never_panics() {
        let _ = read();
    }
}
