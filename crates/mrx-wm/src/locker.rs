//! Screen-locker process supervision for the X11 session.
//!
//! The marker file is owned by mrx-lock. A locker started by another process
//! (for example xss-lock) is detected through the PID file so the WM does not
//! launch a competing locker while the screen is already grabbed.
use std::{
    path::PathBuf,
    process::{Child, Command},
    time::Duration,
};
use tracing::warn;

pub(super) fn lock_program() -> Option<PathBuf> {
    if let Some(path) = std::env::var_os("MRX_LOCK_COMMAND") {
        return (!path.is_empty()).then(|| PathBuf::from(path));
    }
    Some(PathBuf::from("mrx-lock"))
}

pub(super) fn lock_marker_exists() -> bool {
    std::env::var_os("XDG_RUNTIME_DIR")
        .map(|dir| PathBuf::from(dir).join("mrx").join("locked").exists())
        .unwrap_or(false)
}

pub(super) fn locker_process_alive() -> bool {
    let Some(dir) = std::env::var_os("XDG_RUNTIME_DIR") else {
        return false;
    };
    let Ok(text) = std::fs::read_to_string(PathBuf::from(dir).join("mrx").join("lock.pid")) else {
        return false;
    };
    text.lines()
        .next()
        .and_then(|line| line.trim().parse::<u32>().ok())
        .is_some_and(|pid| {
            std::fs::read_to_string(format!("/proc/{pid}/comm"))
                .is_ok_and(|name| name.trim().starts_with("mrx-lock"))
        })
}

pub(super) fn should_restart_locker(marker_present: bool, since_last_start: Duration) -> bool {
    marker_present && since_last_start >= Duration::from_millis(500)
}

pub(super) fn clear_lock_marker() {
    if let Some(dir) = std::env::var_os("XDG_RUNTIME_DIR") {
        let _ = std::fs::remove_file(PathBuf::from(dir).join("mrx").join("locked"));
    }
}

pub(super) fn lock_screen(running: &mut Option<Child>) {
    if locker_process_alive() {
        return;
    }
    if let Some(child) = running {
        if matches!(child.try_wait(), Ok(None)) {
            return;
        }
    }
    let Some(program) = lock_program() else {
        warn!("screen locking is disabled: MRX_LOCK_COMMAND is empty");
        return;
    };
    match Command::new(&program).spawn() {
        Ok(child) => *running = Some(child),
        Err(error) => warn!(program=%program.display(),%error,"could not start the screen locker"),
    }
}

#[cfg(test)]
mod tests {
    use super::should_restart_locker;
    use std::time::Duration;

    #[test]
    fn locker_is_restarted_only_while_locked_and_not_in_a_tight_loop() {
        assert!(should_restart_locker(true, Duration::from_secs(2)));
        assert!(!should_restart_locker(false, Duration::from_secs(2)));
        assert!(!should_restart_locker(true, Duration::from_millis(100)));
    }
}
