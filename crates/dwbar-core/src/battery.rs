//! This computer's battery, for the iPhone widget (desktops without a battery give `None`).
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Battery {
    /// 0–100.
    pub percent: u8,
    /// Plugged in (charging or full).
    pub charging: bool,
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
        parse_pmset(&String::from_utf8_lossy(&out.stdout))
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
    from_power_status(st.ACLineStatus, st.BatteryFlag, st.BatteryLifePercent)
}

/// `SYSTEM_POWER_STATUS` fields → battery. Flag 128 = no system battery; 255 = unknown.
pub fn from_power_status(ac_line: u8, flag: u8, percent: u8) -> Option<Battery> {
    if flag == 255 || flag & 128 != 0 || percent > 100 {
        return None;
    }
    Some(Battery { percent, charging: ac_line == 1 || flag & 8 != 0 })
}

/// `pmset -g batt`: "-InternalBattery-0 (id=…) <tab> 60%; charging; 1:23 remaining present: true".
pub fn parse_pmset(text: &str) -> Option<Battery> {
    let line = text.lines().find(|l| l.contains("InternalBattery"))?;
    let pct = line.split('\t').nth(1).unwrap_or(line);
    let percent: u8 = pct.split('%').next()?.trim().rsplit(' ').next()?.parse().ok()?;
    let ac = text.contains("'AC Power'");
    let state = line.to_lowercase();
    let charging = ac || (state.contains("charg") && !state.contains("discharging"));
    Some(Battery { percent: percent.min(100), charging })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn power_status() {
        assert_eq!(from_power_status(1, 8, 60), Some(Battery { percent: 60, charging: true }));
        assert_eq!(from_power_status(0, 1, 93), Some(Battery { percent: 93, charging: false }));
        assert_eq!(from_power_status(1, 128, 255), None);
        assert_eq!(from_power_status(255, 255, 255), None);
    }

    #[test]
    fn pmset() {
        let on = "Now drawing from 'AC Power'\n -InternalBattery-0 (id=123)\t60%; charging; 1:02 remaining present: true\n";
        assert_eq!(parse_pmset(on), Some(Battery { percent: 60, charging: true }));
        let off = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=123)\t93%; discharging; 5:10 remaining present: true\n";
        assert_eq!(parse_pmset(off), Some(Battery { percent: 93, charging: false }));
        assert_eq!(parse_pmset("Now drawing from 'AC Power'\n"), None);
    }
}
