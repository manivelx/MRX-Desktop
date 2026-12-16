//! Programs started by keyboard shortcuts. All are run directly, without a
//! shell, and reaped on a helper thread.
use std::{
    ffi::OsString,
    path::{Path, PathBuf},
    process::Command,
    thread,
};
use tracing::warn;

// Kitty is the default terminal.
const TERMINALS: [&str; 7] = [
    "kitty",
    "alacritty",
    "wezterm",
    "konsole",
    "gnome-terminal",
    "xfce4-terminal",
    "xterm",
];

fn on_path(name: &str, path: &std::ffi::OsStr) -> bool {
    std::env::split_paths(path).any(|dir| dir.join(name).is_file())
}

/// `MRX_TERMINAL`, or the first common terminal installed.
fn terminal_program(chosen: Option<OsString>, path: &std::ffi::OsStr) -> Option<OsString> {
    chosen.filter(|value| !value.is_empty()).or_else(|| {
        TERMINALS
            .iter()
            .find(|name| on_path(name, path))
            .map(OsString::from)
    })
}

pub fn open_terminal() {
    let path = std::env::var_os("PATH").unwrap_or_default();
    let Some(program) = terminal_program(std::env::var_os("MRX_TERMINAL"), &path) else {
        warn!("no terminal found; set MRX_TERMINAL");
        return;
    };
    match Command::new(&program).spawn() {
        Ok(mut child) => {
            thread::spawn(move || {
                let _ = child.wait();
            });
        }
        Err(error) => warn!(?program, %error, "could not start the terminal"),
    }
}

/// Start a program by name, without a shell. A missing program is logged.
pub fn run(program: &'static str) {
    match Command::new(program).spawn() {
        Ok(mut child) => {
            thread::spawn(move || {
                let _ = child.wait();
            });
        }
        Err(error) => warn!(program, %error, "could not start the program"),
    }
}

/// Like `run`, with fixed arguments.
pub fn run_args(program: &'static str, args: &'static [&'static str]) {
    match Command::new(program).args(args).spawn() {
        Ok(mut child) => {
            thread::spawn(move || {
                let _ = child.wait();
            });
        }
        Err(error) => warn!(program, %error, "could not start the program"),
    }
}

fn screenshot_dir() -> Option<PathBuf> {
    std::env::var_os("HOME").map(|home| Path::new(&home).join("Pictures/Screenshots"))
}

/// Saves a PNG with `maim` and copies it with `xclip` when that is installed.
pub fn screenshot(region: bool, done: impl FnOnce() + Send + 'static) {
    let Some(dir) = screenshot_dir() else {
        warn!("screenshot skipped: HOME is unset");
        return;
    };
    thread::spawn(move || {
        if let Err(error) = std::fs::create_dir_all(&dir) {
            warn!(%error, "could not create the screenshot directory");
            return;
        }
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_millis())
            .unwrap_or(0);
        let file = dir.join(format!("mrx-{stamp}.png"));
        let mut maim = Command::new("maim");
        if region {
            maim.arg("--select");
        }
        match maim.arg(&file).status() {
            Ok(status) if status.success() => {
                done();
                let copy = Command::new("xclip")
                    .args(["-selection", "clipboard", "-t", "image/png", "-i"])
                    .arg(&file)
                    .status();
                if !matches!(copy, Ok(s) if s.success()) {
                    warn!("screenshot saved but not copied; is xclip installed?");
                }
            }
            Ok(status) => warn!(%status, "screenshot cancelled or failed"),
            Err(error) => warn!(%error, "could not run maim"),
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kitty_is_the_first_default_terminal() {
        assert_eq!(TERMINALS[0], "kitty");
    }

    #[test]
    fn chosen_terminal_wins_and_missing_ones_are_skipped() {
        let empty = std::ffi::OsStr::new("/nonexistent");
        assert_eq!(
            terminal_program(Some("foo".into()), empty),
            Some("foo".into())
        );
        assert_eq!(terminal_program(Some("".into()), empty), None);
    }
}
