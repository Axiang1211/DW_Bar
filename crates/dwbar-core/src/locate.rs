//! Find an AI CLI on this machine: the user's custom path first, then PATH
//! (with PATHEXT on Windows), then the places installers usually put it.
use std::path::{Path, PathBuf};

/// Candidate file names for a command on this OS, in preference order.
fn names(command: &str) -> Vec<String> {
    if cfg!(windows) {
        // Native .exe first; npm shims (.cmd) work but go through cmd.exe.
        vec![format!("{command}.exe"), format!("{command}.cmd"), format!("{command}.bat")]
    } else {
        vec![command.to_string()]
    }
}

/// Well-known install folders that are often missing from a GUI app's PATH.
fn known_dirs() -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    let env = |k: &str| std::env::var_os(k).map(PathBuf::from);
    if let Some(home) = env("USERPROFILE").or_else(|| env("HOME")) {
        dirs.push(home.join(".local").join("bin")); // Claude Code native installer
        dirs.push(home.join(".claude").join("local")); // older Claude Code local install
        dirs.push(home.join(".cargo").join("bin"));
        dirs.push(home.join("scoop").join("shims"));
    }
    if !cfg!(windows) {
        if let Some(home) = env("HOME") {
            // Node version managers, which a GUI app's PATH never includes.
            dirs.extend(nvm_dirs(&home.join(".nvm")));
            let fnm = env("FNM_DIR").into_iter().chain([
                home.join(".local").join("share").join("fnm"),
                home.join("Library").join("Application Support").join("fnm"),
                home.join(".fnm"),
            ]);
            dirs.extend(fnm.map(|d| d.join("aliases").join("default").join("bin")));
            dirs.push(home.join(".volta").join("bin"));
        }
    }
    if cfg!(target_os = "macos") {
        dirs.push(PathBuf::from("/opt/homebrew/bin"));
        dirs.push(PathBuf::from("/usr/local/bin"));
        if let Some(home) = env("HOME") {
            dirs.push(home.join(".npm-global").join("bin"));
            dirs.push(home.join(".bun").join("bin"));
            dirs.push(home.join("Library").join("pnpm"));
        }
    }
    if let Some(appdata) = env("APPDATA") {
        dirs.push(appdata.join("npm")); // npm -g on Windows
    }
    if let Some(local) = env("LOCALAPPDATA") {
        dirs.push(local.join("Microsoft").join("WinGet").join("Links"));
        dirs.push(local.join("pnpm"));
        dirs.push(local.join("Volta").join("bin"));
    }
    dirs
}

/// `<nvm>/versions/node/<version>/bin`, newest Node first (plus `$NVM_BIN` if set).
fn nvm_dirs(nvm: &Path) -> Vec<PathBuf> {
    let mut found: Vec<((u32, u32, u32), PathBuf)> = std::fs::read_dir(nvm.join("versions").join("node"))
        .into_iter()
        .flatten()
        .filter_map(Result::ok)
        .filter_map(|e| {
            let name = e.file_name().to_string_lossy().into_owned();
            let mut parts = name.trim_start_matches('v').split('.').map(|p| p.parse::<u32>().ok());
            let version = (parts.next()??, parts.next().flatten().unwrap_or(0), parts.next().flatten().unwrap_or(0));
            Some((version, e.path().join("bin")))
        })
        .collect();
    found.sort_by_key(|f| std::cmp::Reverse(f.0));
    let current = std::env::var_os("NVM_BIN").map(PathBuf::from);
    current.into_iter().chain(found.into_iter().map(|(_, p)| p)).collect()
}

/// PATH for a CLI child process. npm shims start with `#!/usr/bin/env node`, and a GUI
/// app's PATH (on macOS just `/usr/bin:/bin:/usr/sbin:/sbin`) has no Node: put the CLI's
/// own folder first (nvm / fnm / volta keep `node` right beside it), then the usual
/// install folders, then the inherited PATH. On Windows the inherited PATH is the user's
/// full one, so the extra folders go after it instead.
pub fn child_path(program: &Path) -> std::ffi::OsString {
    let inherited: Vec<PathBuf> = std::env::var_os("PATH")
        .map(|v| std::env::split_paths(&v).collect())
        .unwrap_or_default();
    let extra: Vec<PathBuf> = known_dirs().into_iter().filter(|d| d.is_dir()).collect();
    let (before, after) = if cfg!(windows) { (Vec::new(), extra) } else { (extra, Vec::new()) };
    let mut dirs: Vec<PathBuf> = Vec::new();
    let own = program.parent().filter(|p| !p.as_os_str().is_empty()).map(Path::to_path_buf);
    for dir in own.into_iter().chain(before).chain(inherited).chain(after) {
        if !dirs.contains(&dir) {
            dirs.push(dir);
        }
    }
    std::env::join_paths(&dirs).unwrap_or_else(|_| std::env::var_os("PATH").unwrap_or_default())
}

/// Resolve `command` (e.g. `"claude"`). `custom` is a file or a folder the user picked.
pub fn find(command: &str, custom: Option<&str>) -> Option<PathBuf> {
    // The App Sandbox lets neither DW Bar nor a program it starts reach the CLI or its sign-in.
    if cfg!(feature = "appstore") {
        return None;
    }
    if let Some(custom) = custom.map(str::trim).filter(|s| !s.is_empty()) {
        let p = Path::new(custom);
        if p.is_file() {
            return Some(p.to_path_buf());
        }
        if p.is_dir() {
            if let Some(found) = in_dirs(command, std::iter::once(p.to_path_buf())) {
                return Some(found);
            }
        }
    }
    let path_dirs = std::env::var_os("PATH")
        .map(|v| std::env::split_paths(&v).collect::<Vec<_>>())
        .unwrap_or_default();
    in_dirs(command, path_dirs.into_iter().chain(known_dirs()))
        .or_else(|| crate::apps::bundled_engines(command).into_iter().next())
}

fn in_dirs(command: &str, dirs: impl Iterator<Item = PathBuf>) -> Option<PathBuf> {
    let names = names(command);
    for dir in dirs {
        for name in &names {
            let candidate = dir.join(name);
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}

/// Whether a path is a batch shim that must run through `cmd.exe`.
pub fn is_batch(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| e.eq_ignore_ascii_case("cmd") || e.eq_ignore_ascii_case("bat"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn custom_file_wins() {
        let dir = std::env::temp_dir().join("dwbar-locate-test");
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("my-claude");
        std::fs::write(&file, "").unwrap();
        // The Mac App Store version never runs another app's tool.
        assert_eq!(find("claude", file.to_str()), (!cfg!(feature = "appstore")).then_some(file));
    }

    #[test]
    fn nvm_versions_newest_first() {
        let nvm = std::env::temp_dir().join(format!("dwbar-nvm-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&nvm);
        for v in ["v18.20.1", "v22.3.0", "v20.11.0", "not-a-version"] {
            std::fs::create_dir_all(nvm.join("versions").join("node").join(v).join("bin")).unwrap();
        }
        let dirs: Vec<PathBuf> = nvm_dirs(&nvm).into_iter().filter(|d| d.starts_with(&nvm)).collect();
        let _ = std::fs::remove_dir_all(&nvm);
        let names: Vec<String> = dirs
            .iter()
            .map(|d| d.parent().unwrap().file_name().unwrap().to_string_lossy().into_owned())
            .collect();
        assert_eq!(names, ["v22.3.0", "v20.11.0", "v18.20.1"]);
    }

    #[test]
    fn child_path_starts_with_the_cli_folder() {
        let dir = std::env::temp_dir().join("dwbar-child-path").join("bin");
        let path = child_path(&dir.join("claude"));
        let dirs: Vec<PathBuf> = std::env::split_paths(&path).collect();
        assert_eq!(dirs.first(), Some(&dir));
        // Everything inherited is still there, once.
        for d in std::env::var_os("PATH").map(|v| std::env::split_paths(&v).collect::<Vec<_>>()).unwrap_or_default() {
            assert!(dirs.contains(&d));
        }
        let unique: std::collections::HashSet<&PathBuf> = dirs.iter().collect();
        assert_eq!(unique.len(), dirs.len());
    }

    #[test]
    fn batch_detection() {
        assert!(is_batch(Path::new(r"C:\Users\a\AppData\Roaming\npm\codex.CMD")));
        assert!(!is_batch(Path::new(r"C:\x\claude.exe")));
    }
}
