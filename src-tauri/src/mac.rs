//! macOS only, for DeskD's look (see link.rs).
use dwbar_core::layout::{fills_screen, Rect};
use objc2_app_kit::NSWindow;
use objc2_core_foundation::{CFArray, CFDictionary, CFNumber, CFRetained, CFString, CFType, CGRect};
use objc2_core_graphics::{
    kCGNullWindowID, kCGWindowAlpha, kCGWindowBounds, kCGWindowLayer, CGDisplayBounds, CGGetActiveDisplayList,
    CGRectMakeWithDictionaryRepresentation, CGWindowListCopyWindowInfo, CGWindowListOption,
};
use objc2_foundation::{NSFileManager, NSString};
use tauri::WebviewWindow;

/// Ask macOS for the folder of the App Group (`dwbar_core::link::GROUP`). That makes it when it
/// isn't there (DeskD can't, from its sandbox) and lets this app read and write in it.
pub fn make_shared_folder() -> bool {
    NSFileManager::defaultManager().containerURLForSecurityApplicationGroupIdentifier(&NSString::from_str(dwbar_core::link::GROUP)).is_some()
}

/// On the screen without becoming the key window: the user keeps typing where they were.
/// Runs on the UI thread.
pub fn show_quietly(win: &WebviewWindow) {
    if let Ok(ns) = win.ns_window() {
        // SAFETY: the window's own NSWindow, alive as long as `win`, on the main thread.
        unsafe { &*ns.cast::<NSWindow>() }.orderFrontRegardless();
    }
}

/// A game, a film or a presentation covers a screen. Reads only where windows are, no titles.
pub fn fullscreen() -> bool {
    /// kCGMainMenuWindowLevel
    const MENU_BAR: i64 = 24;
    let Some(list) = CGWindowListCopyWindowInfo(CGWindowListOption::OptionOnScreenOnly | CGWindowListOption::ExcludeDesktopElements, kCGNullWindowID) else {
        return false;
    };
    // SAFETY: documented as an array of dictionaries with string keys.
    let list: CFRetained<CFArray<CFDictionary<CFString, CFType>>> = unsafe { CFRetained::cast_unchecked(list) };
    let windows: Vec<(i64, Rect)> = list
        .iter()
        .filter_map(|w| {
            // SAFETY: constants of the framework.
            let (layer, alpha, bounds) = unsafe { (kCGWindowLayer, kCGWindowAlpha, kCGWindowBounds) };
            if w.get(alpha)?.downcast_ref::<CFNumber>()?.as_f64()? < 0.1 {
                return None; // the see-through overlays of capture and drawing tools
            }
            let layer = w.get(layer)?.downcast_ref::<CFNumber>()?.as_i64()?;
            let bounds = w.get(bounds)?;
            let mut r = CGRect::default();
            // SAFETY: `r` outlives the call.
            unsafe { CGRectMakeWithDictionaryRepresentation(bounds.downcast_ref::<CFDictionary>(), &mut r) }.then(|| (layer, points(r)))
        })
        .collect();
    let screens: Vec<(Rect, bool)> = displays()
        .into_iter()
        .map(|s| (s, windows.iter().any(|(layer, w)| *layer == MENU_BAR && w.left == s.left && w.width() == s.width() && (w.top - s.top).abs() <= 1)))
        .collect();
    // Front to back: the first ordinary window is the one in front.
    windows.iter().find(|(layer, _)| *layer == 0).is_some_and(|(_, w)| fills_screen(w, &screens))
}

fn displays() -> Vec<Rect> {
    let mut ids = [0; 16];
    let mut n = 0;
    // SAFETY: room for 16 ids, and `n` says how many were written.
    unsafe { CGGetActiveDisplayList(ids.len() as u32, ids.as_mut_ptr(), &mut n) };
    ids[..(n as usize).min(ids.len())].iter().map(|&id| points(CGDisplayBounds(id))).collect()
}

fn points(r: CGRect) -> Rect {
    let (x, y) = (r.origin.x.round() as i32, r.origin.y.round() as i32);
    Rect::new(x, y, x + r.size.width.round() as i32, y + r.size.height.round() as i32)
}
