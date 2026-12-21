//! "Is something fullscreen in front right now?" (spec §3).
//!
//! 1. `SHQueryUserNotificationState` – the shell's own answer for D3D games,
//!    presentations and busy fullscreen apps.
//! 2. Otherwise, the foreground window covers its whole monitor and is not the
//!    desktop, the shell or one of our own windows.
use super::{class_name, h, window_rect, Hwnd};
use crate::layout::Rect;
use windows_sys::Win32::{
    Graphics::Gdi::{GetMonitorInfoW, MonitorFromWindow, MONITORINFO, MONITOR_DEFAULTTONEAREST},
    System::Threading::GetCurrentProcessId,
    UI::{
        Shell::{SHQueryUserNotificationState, QUNS_BUSY, QUNS_PRESENTATION_MODE, QUNS_RUNNING_D3D_FULL_SCREEN},
        WindowsAndMessaging::{
            GetForegroundWindow, GetShellWindow, GetWindowLongPtrW, GetWindowThreadProcessId,
            IsWindowVisible, IsZoomed, GWL_STYLE, WS_CAPTION,
        },
    },
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reason {
    None,
    D3D,
    Presentation,
    Busy,
    CoversMonitor,
}

pub fn shell_state() -> Reason {
    let mut state = 0;
    let hr = unsafe { SHQueryUserNotificationState(&mut state) };
    if hr < 0 {
        return Reason::None;
    }
    match state {
        QUNS_RUNNING_D3D_FULL_SCREEN => Reason::D3D,
        QUNS_PRESENTATION_MODE => Reason::Presentation,
        QUNS_BUSY => Reason::Busy,
        _ => Reason::None,
    }
}

fn monitor_rect(hwnd: Hwnd) -> Option<Rect> {
    unsafe {
        let mon = MonitorFromWindow(h(hwnd), MONITOR_DEFAULTTONEAREST);
        if mon.is_null() {
            return None;
        }
        let mut info: MONITORINFO = std::mem::zeroed();
        info.cbSize = std::mem::size_of::<MONITORINFO>() as u32;
        (GetMonitorInfoW(mon, &mut info) != 0).then(|| super::rect(info.rcMonitor))
    }
}

const SHELL_CLASSES: [&str; 5] = ["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "Windows.UI.Core.CoreWindow"];

pub fn foreground_covers_monitor() -> bool {
    unsafe {
        let fg = GetForegroundWindow() as Hwnd;
        if fg == 0 || fg == GetShellWindow() as Hwnd {
            return false;
        }
        let mut pid = 0u32;
        GetWindowThreadProcessId(h(fg), &mut pid);
        if pid == GetCurrentProcessId() {
            return false;
        }
        if SHELL_CLASSES.contains(&class_name(fg).as_str()) || IsWindowVisible(h(fg)) == 0 {
            return false;
        }
        // A maximized window with a title bar is not fullscreen, even when it covers the
        // monitor (it does whenever the taskbar auto-hides). Real fullscreen – games,
        // video, F11 – is borderless.
        let style = GetWindowLongPtrW(h(fg), GWL_STYLE) as u32;
        if IsZoomed(h(fg)) != 0 || style & WS_CAPTION == WS_CAPTION {
            return false;
        }
        match (window_rect(fg), monitor_rect(fg)) {
            (Some(w), Some(m)) => w.covers(&m),
            _ => false,
        }
    }
}

pub fn detect() -> Reason {
    decide(shell_state(), foreground_covers_monitor)
}

/// The shell's answer, checked against the foreground window.
///
/// `QUNS_BUSY` is not reliable on its own: Windows 11 also reports it when every window is
/// closed or minimised and only the desktop is showing, which hid DW Bar on an empty desktop
/// until some window came back. So "busy" counts only when the window in front really
/// covers its monitor (a borderless fullscreen app). Games (D3D) and presentation mode are
/// trusted as they are.
fn decide(shell: Reason, covers: impl Fn() -> bool) -> Reason {
    match shell {
        Reason::Busy if covers() => Reason::Busy,
        Reason::Busy => Reason::None,
        Reason::None if covers() => Reason::CoversMonitor,
        r => r,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn busy_needs_a_window_that_covers_the_monitor() {
        // Empty desktop: the shell says busy, nothing covers the monitor → keep showing.
        assert_eq!(decide(Reason::Busy, || false), Reason::None);
        assert_eq!(decide(Reason::Busy, || true), Reason::Busy);
    }

    #[test]
    fn games_and_presentations_are_trusted() {
        assert_eq!(decide(Reason::D3D, || false), Reason::D3D);
        assert_eq!(decide(Reason::Presentation, || false), Reason::Presentation);
    }

    #[test]
    fn a_borderless_window_covering_the_monitor_hides() {
        assert_eq!(decide(Reason::None, || true), Reason::CoversMonitor);
        assert_eq!(decide(Reason::None, || false), Reason::None);
    }
}
