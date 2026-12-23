//! This computer's battery, for the iPhone widget (desktops without a battery give `None`).
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Battery {
    /// 0–100.
    pub percent: u8,
    /// Plugged in (charging or full).
    pub charging: bool,
    /// Low Power Mode (macOS) or energy saver (Windows) is on: drawn orange instead of green.
    #[serde(default)]
    pub low_power: bool,
}

/// Current battery state, or `None` when there is no battery or it can't be read.
pub fn read() -> Option<Battery> {
    #[cfg(windows)]
    {
        windows()
    }
    #[cfg(target_os = "macos")]
    {
        let out = std::process::Command::new("/usr/bin/pmset").args(["-g", "batt"]).output().ok()?;
        let battery = parse_pmset(&String::from_utf8_lossy(&out.stdout))?;
        // The settings in use now (they differ between battery and power adapter).
        let settings = std::process::Command::new("/usr/bin/pmset").arg("-g").output().ok();
        let low_power = settings.is_some_and(|o| parse_low_power(&String::from_utf8_lossy(&o.stdout)));
        Some(Battery { low_power, ..battery })
    }
    #[cfg(not(any(windows, target_os = "macos")))]
    {
        None
    }
}

#[cfg(any(windows, feature = "lint-win"))]
#[cfg_attr(not(windows), allow(dead_code))]
fn windows() -> Option<Battery> {
    use windows_sys::Win32::System::Power::{GetSystemPowerStatus, SYSTEM_POWER_STATUS};
    let mut st: SYSTEM_POWER_STATUS = unsafe { std::mem::zeroed() };
    if unsafe { GetSystemPowerStatus(&mut st) } == 0 {
        return None;
    }
    let battery = from_power_status(st.ACLineStatus, st.BatteryFlag, st.BatteryLifePercent)?;
    Some(Battery { low_power: st.SystemStatusFlag == 1 || energy_saver::on(), ..battery })
}

/// Windows 11 24H2's energy saver, which can also run while plugged in. `SystemStatusFlag` is
/// the older battery saver flag; this power setting tells both levels (standard, high savings).
/// Windows reports the current value right after registering and again on every change; older
/// versions don't know the setting and never call back.
#[cfg(any(windows, feature = "lint-win"))]
#[cfg_attr(not(windows), allow(dead_code))]
mod energy_saver {
    use std::ffi::c_void;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Once;
    use windows_sys::core::GUID;
    use windows_sys::Win32::System::Power::{PowerSettingRegisterNotification, DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS, POWERBROADCAST_SETTING};
    use windows_sys::Win32::UI::WindowsAndMessaging::{DEVICE_NOTIFY_CALLBACK, PBT_POWERSETTINGCHANGE};

    /// GUID_ENERGY_SAVER_STATUS (winnt.h; not in windows-sys yet). A DWORD: 0 = off.
    const STATUS: GUID = GUID::from_u128(0x550e8400_e29b_41d4_a716_446655440000);
    static ON: AtomicBool = AtomicBool::new(false);
    static REGISTER: Once = Once::new();

    unsafe extern "system" fn changed(_context: *const c_void, kind: u32, setting: *const c_void) -> u32 {
        if kind == PBT_POWERSETTINGCHANGE && !setting.is_null() {
            let s = setting as *const POWERBROADCAST_SETTING;
            if unsafe { (*s).DataLength } >= 4 {
                let value = unsafe { std::ptr::addr_of!((*s).Data).cast::<u32>().read_unaligned() };
                ON.store(value != 0, Ordering::Relaxed);
            }
        }
        0
    }

    pub fn on() -> bool {
        REGISTER.call_once(|| {
            // Windows may keep the pointer, so the parameters live as long as the app does.
            let params = Box::leak(Box::new(DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS { Callback: Some(changed), Context: std::ptr::null_mut() }));
            let mut handle: *mut c_void = std::ptr::null_mut();
            unsafe { PowerSettingRegisterNotification(&STATUS, DEVICE_NOTIFY_CALLBACK, std::ptr::from_mut(params).cast(), &mut handle) };
        });
        ON.load(Ordering::Relaxed)
    }
}

/// `SYSTEM_POWER_STATUS` fields → battery. Flag 128 = no system battery; 255 = unknown.
pub fn from_power_status(ac_line: u8, flag: u8, percent: u8) -> Option<Battery> {
    if flag == 255 || flag & 128 != 0 || percent > 100 {
        return None;
    }
    Some(Battery { percent, charging: ac_line == 1 || flag & 8 != 0, low_power: false })
}

/// `pmset -g batt`: "-InternalBattery-0 (id=…) <tab> 60%; charging; 1:23 remaining present: true".
pub fn parse_pmset(text: &str) -> Option<Battery> {
    let line = text.lines().find(|l| l.contains("InternalBattery"))?;
    let pct = line.split('\t').nth(1).unwrap_or(line);
    let percent: u8 = pct.split('%').next()?.trim().rsplit(' ').next()?.parse().ok()?;
    let ac = text.contains("'AC Power'");
    let state = line.to_lowercase();
    let charging = ac || (state.contains("charg") && !state.contains("discharging"));
    Some(Battery { percent: percent.min(100), charging, low_power: false })
}

/// `pmset -g`: " lowpowermode 1" on most Macs; the ones that also have High Power Mode say
/// " powermode 1" instead (0 = automatic, 1 = low, 2 = high).
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub fn parse_low_power(text: &str) -> bool {
    text.lines().any(|l| {
        let mut words = l.split_whitespace();
        matches!(words.next(), Some("lowpowermode" | "powermode")) && words.next() == Some("1")
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn power_status() {
        assert_eq!(from_power_status(1, 8, 60), Some(Battery { percent: 60, charging: true, low_power: false }));
        assert_eq!(from_power_status(0, 1, 93), Some(Battery { percent: 93, charging: false, low_power: false }));
        assert_eq!(from_power_status(1, 128, 255), None);
        assert_eq!(from_power_status(255, 255, 255), None);
    }

    #[test]
    fn pmset() {
        let on = "Now drawing from 'AC Power'\n -InternalBattery-0 (id=123)\t60%; charging; 1:02 remaining present: true\n";
        assert_eq!(parse_pmset(on), Some(Battery { percent: 60, charging: true, low_power: false }));
        let off = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=123)\t93%; discharging; 5:10 remaining present: true\n";
        assert_eq!(parse_pmset(off), Some(Battery { percent: 93, charging: false, low_power: false }));
        assert_eq!(parse_pmset("Now drawing from 'AC Power'\n"), None);
    }
    #[test]
    fn low_power_mode() {
        let out = |line: &str| format!("System-wide power settings:\nCurrently in use:\n standby              1\n{line}\n womp                 0\n");
        assert!(parse_low_power(&out(" lowpowermode         1")));
        assert!(!parse_low_power(&out(" lowpowermode         0")));
        assert!(parse_low_power(&out(" powermode            1")));
        assert!(!parse_low_power(&out(" powermode            2")), "High Power Mode");
        assert!(!parse_low_power(&out(" powernap             1")));
        assert!(!parse_low_power(""));
    }
}
