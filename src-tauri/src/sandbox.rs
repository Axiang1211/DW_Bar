//! Mac App Store version: what the App Sandbox makes DW Bar ask macOS for.
//!
//! * Antigravity's folder: the user picks it once in the system's own panel; a security-scoped
//!   bookmark brings the permission back at every start. Read only, that one folder.
//! * Start at login is the system's login item (`SMAppService`): no LaunchAgent from a sandbox.
//! * Web addresses are opened by `NSWorkspace` instead of `/usr/bin/open`.
use crate::i18n;
use dwbar_core::{log, quota::antigravity};
use objc2::{runtime::Bool, MainThreadMarker};
use objc2_app_kit::{NSApplication, NSOpenPanel, NSWorkspace};
use objc2_foundation::{NSData, NSString, NSURLBookmarkCreationOptions, NSURLBookmarkResolutionOptions, NSURL};
use objc2_service_management::{SMAppService, SMAppServiceStatus};
use std::path::PathBuf;

fn bookmark_file() -> PathBuf {
    dwbar_core::data_dir().join("antigravity.bookmark")
}

/// At start, before anything reads.
pub fn init() {
    let _ = dwbar_core::OPEN_URL.set(open_url);
    if let Some(folder) = restore() {
        antigravity::allow(Some(folder));
    }
}

fn open_url(url: &str) -> bool {
    NSURL::URLWithString(&NSString::from_str(url)).is_some_and(|u| NSWorkspace::sharedWorkspace().openURL(&u))
}

// ───────────────────────── Antigravity's folder ─────────────────────────

fn path_of(url: &NSURL) -> Option<PathBuf> {
    url.path().map(|p| PathBuf::from(p.to_string()))
}

fn save(url: &NSURL) -> Result<(), String> {
    let options = NSURLBookmarkCreationOptions::WithSecurityScope | NSURLBookmarkCreationOptions::SecurityScopeAllowOnlyReadAccess;
    let data = url
        .bookmarkDataWithOptions_includingResourceValuesForKeys_relativeToURL_error(options, None, None)
        .map_err(|e| e.localizedDescription().to_string())?;
    let file = bookmark_file();
    if let Some(dir) = file.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    std::fs::write(file, data.to_vec()).map_err(|e| e.to_string())
}

/// The folder allowed earlier. The permission lasts until DW Bar quits.
fn restore() -> Option<PathBuf> {
    let data = NSData::with_bytes(&std::fs::read(bookmark_file()).ok()?);
    let options = NSURLBookmarkResolutionOptions::WithSecurityScope | NSURLBookmarkResolutionOptions::WithoutUI;
    let mut stale = Bool::NO;
    // SAFETY: `stale` outlives the call.
    let url = unsafe { NSURL::URLByResolvingBookmarkData_options_relativeToURL_bookmarkDataIsStale_error(&data, options, None, &mut stale) };
    let url = match url {
        Ok(u) => u,
        Err(e) => {
            log::write("sandbox", &format!("saved folder unavailable: {}", e.localizedDescription()));
            return None;
        }
    };
    // SAFETY: never stopped on purpose, DW Bar reads the folder as long as it runs.
    if !unsafe { url.startAccessingSecurityScopedResource() } {
        log::write("sandbox", "saved folder refused");
        return None;
    }
    if stale.as_bool() {
        let _ = save(&url);
    }
    antigravity::hub_dir_in(&path_of(&url)?)
}

/// Ask for Antigravity's folder in the system's panel, which opens right in it: the user only has
/// to press the button. `Ok(false)` when they cancel. Runs on the UI thread.
pub fn ask_for_folder(lang: &str) -> Result<bool, String> {
    let Some(mtm) = MainThreadMarker::new() else { return Err("not on the main thread".into()) };
    let text = |s: &'static str| NSString::from_str(i18n::tr(lang, s));
    let start = dwbar_core::real_home().map(|h| h.join(".gemini").join("antigravity").join("daemon")).filter(|p| p.exists());
    let Some(start) = start else { return Err("在這台 Mac 上找不到 Antigravity 的資料。先打開 Antigravity 一次，再回來按「允許讀取」。".into()) };
    let panel = NSOpenPanel::openPanel(mtm);
    panel.setCanChooseDirectories(true);
    panel.setCanChooseFiles(false);
    panel.setAllowsMultipleSelection(false);
    panel.setShowsHiddenFiles(true); // `.gemini`
    panel.setMessage(Some(&text("DW Bar 只讀這個「daemon」資料夾裡的用量連線資訊。已經幫你選好，直接按「允許」。")));
    panel.setPrompt(Some(&text("允許")));
    panel.setDirectoryURL(Some(&NSURL::fileURLWithPath(&NSString::from_str(&start.to_string_lossy()))));
    // A menu bar app is not the active one by itself: the panel would open behind the others.
    #[allow(deprecated)]
    NSApplication::sharedApplication(mtm).activateIgnoringOtherApps(true);
    /// NSModalResponseOK
    const OK: isize = 1;
    if panel.runModal() != OK {
        return Ok(false);
    }
    let url = panel.URL().ok_or("沒有選到資料夾")?;
    let folder = path_of(&url).and_then(|p| antigravity::hub_dir_in(&p)).ok_or("這不是 Antigravity 的資料夾，請再試一次")?;
    if let Err(e) = save(&url) {
        // Works until DW Bar quits; it asks again next time.
        log::write("sandbox", &format!("folder permission not saved: {e}"));
    }
    antigravity::allow(Some(folder));
    log::write("sandbox", "Antigravity folder allowed");
    Ok(true)
}

// ───────────────────────── start at login ─────────────────────────

/// The login item needs the user's OK in System Settings → General → Login Items.
pub fn login_item_blocked() -> bool {
    // SAFETY: plain calls without arguments (also below).
    unsafe { SMAppService::mainAppService().status() == SMAppServiceStatus::RequiresApproval }
}

pub fn set_login_item(on: bool) {
    let service = unsafe { SMAppService::mainAppService() };
    let registered = unsafe { service.status() } != SMAppServiceStatus::NotRegistered;
    if !on && !registered {
        return; // nothing to take back; macOS would call that an error
    }
    let result = unsafe {
        if on {
            service.registerAndReturnError()
        } else {
            service.unregisterAndReturnError()
        }
    };
    if let Err(e) = result {
        log::write("app", &format!("login item: {}", e.localizedDescription()));
    }
}

pub fn login_item_on() -> bool {
    unsafe { SMAppService::mainAppService().status() == SMAppServiceStatus::Enabled }
}
