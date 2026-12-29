//! DW Bar core: everything that does not need the webview.
//!
//! * [`layout`]  – where the capsule goes on the taskbar (pure, unit-tested)
//! * [`config`]  – settings persisted as JSON
//! * [`quota`]   – Claude Code / Codex plan usage, read through their own CLIs
//! * [`win`]     – Win32: taskbar lookup, embedding, fullscreen detection, watcher thread
//! * [`log`]     – tiny rotating diagnostics log
//! * [`cloud`]   – DW Bar account: sign-in, upload, other devices
//! * [`report`]  – error reports
//! * [`link`]    – what DeskD (the desktop pet) may know: how much each AI has left
//! * [`widgets`] – 小工具 (2.0.3): the synced widget list, merge, countdown / progress math
//! * [`pods`]    – AirPods / Beats: left / right / case batteries from their Bluetooth broadcast (2.0.4)

pub mod apps;
pub mod battery;
pub mod cloud;
pub mod config;
pub mod devices;
pub mod layout;
pub mod link;
pub mod locate;
pub mod log;
pub mod pods;
pub mod quota;
pub mod report;
pub mod startup;
pub mod widgets;

#[cfg(any(windows, feature = "lint-win"))]
pub mod win;

/// `%LOCALAPPDATA%\DWBar` (falls back to the temp dir off Windows, for tests).
pub fn data_dir() -> std::path::PathBuf {
    if let Some(local) = std::env::var_os("LOCALAPPDATA") {
        return std::path::PathBuf::from(local).join("DWBar");
    }
    // macOS: ~/Library/Application Support/DWBar; other Unix: ~/.local/share/DWBar.
    if let Some(home) = std::env::var_os("HOME").map(std::path::PathBuf::from) {
        let base = if cfg!(target_os = "macos") {
            home.join("Library").join("Application Support")
        } else {
            home.join(".local").join("share")
        };
        return base.join("DWBar");
    }
    std::env::temp_dir().join("DWBar")
}

/// The user's own home. In the App Sandbox `HOME` is the app's private copy
/// (`~/Library/Containers/<id>/Data`), so that tail is cut off.
pub fn real_home() -> Option<std::path::PathBuf> {
    let home = std::env::var_os("HOME").map(std::path::PathBuf::from)?;
    Some(outside_container(&home))
}

fn outside_container(home: &std::path::Path) -> std::path::PathBuf {
    let text = home.to_string_lossy();
    match text.find("/Library/Containers/") {
        Some(at) if at > 0 => std::path::PathBuf::from(&text[..at]),
        _ => home.to_path_buf(),
    }
}

/// Opens a web address another way than `/usr/bin/open`, which the App Sandbox may refuse.
/// Set once at start by the Mac App Store version.
pub static OPEN_URL: std::sync::OnceLock<fn(&str) -> bool> = std::sync::OnceLock::new();

/// Seconds since the Unix epoch.
pub fn now() -> i64 {
    chrono::Utc::now().timestamp()
}

#[cfg(test)]
mod tests {
    use super::outside_container;
    use std::path::Path;

    #[test]
    fn home_outside_the_sandbox() {
        let real = Path::new("/Users/ann");
        assert_eq!(outside_container(Path::new("/Users/ann/Library/Containers/app.dwbar.ios/Data")), real);
        assert_eq!(outside_container(real), real);
    }
}
