//! `dwbar://`: lets DeskD see that DW Bar is installed and ask it to show the usage panel.
//! The Microsoft Store package declares it in msix/AppxManifest.xml; any other build
//! registers it here for the current user.
use super::wide;
use windows_sys::Win32::System::Registry::{RegSetKeyValueW, HKEY_CURRENT_USER, REG_SZ};

pub fn register(scheme: &str, name: &str) -> Result<(), String> {
    if super::autostart::packaged() {
        return Ok(());
    }
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let key = format!(r"Software\Classes\{scheme}");
    set(&key, None, &format!("URL:{name}"))?;
    set(&key, Some("URL Protocol"), "")?;
    set(&format!(r"{key}\shell\open\command"), None, &format!("\"{}\" \"%1\"", exe.display()))
}

fn set(key: &str, name: Option<&str>, value: &str) -> Result<(), String> {
    let (key, name, value) = (wide(key), name.map(wide), wide(value));
    let name = name.as_ref().map_or(std::ptr::null(), |n| n.as_ptr());
    let rc = unsafe {
        RegSetKeyValueW(HKEY_CURRENT_USER, key.as_ptr(), name, REG_SZ, value.as_ptr() as *const _, (value.len() * 2) as u32)
    };
    if rc == 0 { Ok(()) } else { Err(format!("protocol write failed ({rc})")) }
}
