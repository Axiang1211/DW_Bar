//! A child CLI that speaks one JSON object per line on stdin/stdout.
//! Killed when dropped, so a hung CLI never outlives the read.
use serde_json::Value;
use std::{
    io::{BufRead, BufReader, Read, Write},
    path::Path,
    process::{Child, ChildStdin, Command, Stdio},
    sync::mpsc::{self, Receiver, RecvTimeoutError},
    sync::{Arc, Mutex},
    thread::JoinHandle,
    time::{Duration, Instant},
};

/// How long to wait, once the CLI's stdout has closed, for it to exit and for the rest of
/// its stderr. Bounded: a grandchild may keep the pipe open.
const EXIT_GRACE: Duration = Duration::from_secs(2);

pub struct Engine {
    child: Child,
    stdin: Option<ChildStdin>,
    lines: Receiver<Value>,
    stderr: Arc<Mutex<String>>,
    stderr_reader: Option<JoinHandle<()>>,
    /// stdout ended: the CLI exited (or closed it) rather than timing out.
    closed: bool,
    /// Windows: the job that ends the whole process tree (npm `.cmd` shim → `node.exe`).
    #[cfg(windows)]
    job: Option<crate::win::job::Job>,
}

impl Engine {
    pub fn start(program: &Path, args: &[&str], envs: &[(&str, String)]) -> Result<Self, String> {
        let mut cmd = Command::new(program);
        cmd.args(args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            // npm shims run `node` through PATH, which a GUI app often lacks.
            .env("PATH", crate::locate::child_path(program));
        for (k, v) in envs {
            cmd.env(k, v);
        }
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            const CREATE_NO_WINDOW: u32 = 0x0800_0000;
            cmd.creation_flags(CREATE_NO_WINDOW);
        }
        let mut child = cmd
            .spawn()
            .map_err(|e| format!("無法啟動 {}：{e}", program.display()))?;
        #[cfg(windows)]
        let job = {
            use std::os::windows::io::AsRawHandle;
            // SAFETY: the handle belongs to `child`, which is alive here (std opens it with full access).
            unsafe { crate::win::job::Job::kill_on_close(child.as_raw_handle() as _) }
        };

        let stdout = child.stdout.take().ok_or("沒有 stdout")?;
        let (tx, lines) = mpsc::channel();
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines() {
                let Ok(line) = line else { break };
                if let Ok(value) = serde_json::from_str::<Value>(line.trim()) {
                    if tx.send(value).is_err() {
                        break;
                    }
                }
            }
        });

        let stderr = Arc::new(Mutex::new(String::new()));
        let stderr_reader = child.stderr.take().map(|mut err| {
            let sink = stderr.clone();
            std::thread::spawn(move || {
                let mut buf = [0u8; 1024];
                while let Ok(n) = err.read(&mut buf) {
                    if n == 0 {
                        break;
                    }
                    if let Ok(mut s) = sink.lock() {
                        if s.len() < 4096 {
                            s.push_str(&String::from_utf8_lossy(&buf[..n]));
                        }
                    }
                }
            })
        });

        let stdin = child.stdin.take();
        Ok(Self {
            child,
            stdin,
            lines,
            stderr,
            stderr_reader,
            closed: false,
            #[cfg(windows)]
            job,
        })
    }

    pub fn send(&mut self, message: &Value) -> Result<(), String> {
        let stdin = self.stdin.as_mut().ok_or("stdin 已關閉")?;
        let mut line = message.to_string();
        line.push('\n');
        stdin
            .write_all(line.as_bytes())
            .and_then(|_| stdin.flush())
            .map_err(|e| format!("寫入失敗：{e}"))
    }

    /// The next JSON line, or `None` once `deadline` passes or the CLI exits.
    pub fn next(&mut self, deadline: Instant) -> Option<Value> {
        let wait = deadline.checked_duration_since(Instant::now())?;
        match self.lines.recv_timeout(wait) {
            Ok(v) => Some(v),
            Err(RecvTimeoutError::Timeout) => None,
            Err(RecvTimeoutError::Disconnected) => {
                self.closed = true;
                None
            }
        }
    }

    /// First `max` characters of stderr, for error messages.
    pub fn stderr_preview(&self, max: usize) -> Option<String> {
        let s = self.stderr.lock().ok()?;
        let t = s.trim();
        (!t.is_empty()).then(|| t.chars().take(max).collect())
    }

    /// Why no answer came, once [`next`](Self::next) returned `None`. When the CLI quit on
    /// its own this waits (briefly) for its exit and the rest of its stderr, so an instant
    /// failure is reported as what the CLI said, not as `timed_out`.
    pub fn failure(&mut self, max: usize, timed_out: &str) -> String {
        if !self.closed {
            return self.stderr_preview(max).unwrap_or_else(|| timed_out.to_owned());
        }
        let until = Instant::now() + EXIT_GRACE;
        let mut status = None;
        while Instant::now() < until {
            if status.is_none() {
                status = self.child.try_wait().ok().flatten();
            }
            let stderr_done = self.stderr_reader.as_ref().is_none_or(JoinHandle::is_finished);
            if status.is_some() && stderr_done {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        if let Some(reader) = self.stderr_reader.take_if(|r| r.is_finished()) {
            let _ = reader.join();
        }
        if let Some(text) = self.stderr_preview(max) {
            return text;
        }
        match status.and_then(|s| s.code()) {
            Some(code) => format!("CLI 沒有回覆就結束了（結束代碼 {code}）"),
            None => "CLI 沒有回覆就結束了".into(),
        }
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        self.stdin.take();
        let _ = self.child.kill();
        let _ = self.child.wait();
        // Closing the job ends whatever the CLI started (node.exe behind a .cmd shim).
        #[cfg(windows)]
        self.job.take();
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;

    #[test]
    fn instant_exit_reports_stderr() {
        let mut e = Engine::start(Path::new("/bin/sh"), &["-c", "echo 'error: not logged in' >&2; exit 3"], &[]).unwrap();
        assert!(e.next(Instant::now() + Duration::from_secs(10)).is_none());
        assert_eq!(e.failure(200, "timed out"), "error: not logged in");
    }

    #[test]
    fn silent_exit_reports_the_code() {
        let mut e = Engine::start(Path::new("/bin/sh"), &["-c", "exit 7"], &[]).unwrap();
        assert!(e.next(Instant::now() + Duration::from_secs(10)).is_none());
        assert!(e.failure(200, "timed out").contains('7'));
    }

    #[test]
    fn timeout_keeps_the_timeout_message() {
        let mut e = Engine::start(Path::new("/bin/sh"), &["-c", "sleep 5"], &[]).unwrap();
        assert!(e.next(Instant::now() + Duration::from_millis(100)).is_none());
        assert_eq!(e.failure(200, "timed out"), "timed out");
    }

    #[test]
    fn child_sees_its_own_folder_on_path() {
        let mut e = Engine::start(Path::new("/bin/sh"), &["-c", r#"printf '{"path":"%s"}\n' "$PATH""#], &[]).unwrap();
        let v = e.next(Instant::now() + Duration::from_secs(10)).unwrap();
        assert!(v["path"].as_str().unwrap().starts_with("/bin"));
    }
}
