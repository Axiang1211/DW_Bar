//! A Job Object that takes a child CLI's whole process tree down with it.
//!
//! npm installs CLIs as `.cmd` shims: killing the shim kills `cmd.exe` only and leaves
//! `node.exe` running. A process in a job created with KILL_ON_JOB_CLOSE (and every
//! process it starts later) is ended when the job's last handle closes.
use windows_sys::Win32::{
    Foundation::{CloseHandle, HANDLE},
    System::JobObjects::{
        AssignProcessToJobObject, CreateJobObjectW, JobObjectExtendedLimitInformation, SetInformationJobObject,
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION, JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
    },
};

/// Owns the job handle (as `isize`, so it is `Send`); dropping it ends the processes in it.
pub struct Job(isize);

impl Job {
    /// Put `process` in a new kill-on-close job.
    ///
    /// # Safety
    /// `process` must be a valid process handle (e.g. `Child::as_raw_handle`) with
    /// PROCESS_SET_QUOTA and PROCESS_TERMINATE access, open for the duration of the call.
    pub unsafe fn kill_on_close(process: HANDLE) -> Option<Job> {
        unsafe {
            let job = CreateJobObjectW(std::ptr::null(), std::ptr::null());
            if job.is_null() {
                return None;
            }
            let job = Job(job as isize);
            let mut info = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
            info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            let set = SetInformationJobObject(
                job.handle(),
                JobObjectExtendedLimitInformation,
                &info as *const JOBOBJECT_EXTENDED_LIMIT_INFORMATION as *const _,
                std::mem::size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32,
            );
            if set == 0 || AssignProcessToJobObject(job.handle(), process) == 0 {
                return None; // `job` is closed on drop; the process was not in it.
            }
            Some(job)
        }
    }

    fn handle(&self) -> HANDLE {
        self.0 as HANDLE
    }
}

impl Drop for Job {
    fn drop(&mut self) {
        unsafe {
            CloseHandle(self.handle());
        }
    }
}
