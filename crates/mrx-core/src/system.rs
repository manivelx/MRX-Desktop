//! System readings and quick controls, backed by the tools already on the
//! system. A reading is `None` when its tool is missing or fails, so clients can
//! mark that control unavailable. Programs are run directly with fixed
//! arguments; the only client-supplied value is a bounded number.
use serde::{Deserialize, Serialize};
use std::{
    io::Read,
    os::unix::process::CommandExt,
    process::{Command, Stdio},
    sync::Mutex,
    thread,
    time::{Duration, Instant},
};

const TIMEOUT: Duration = Duration::from_millis(900);
/// Radios are switched rarely, so their state is not asked for on every status
/// request. A switch made here forgets it at once; one made elsewhere shows
/// after at most this long.
const RADIO_TTL: Duration = Duration::from_secs(15);

static WIFI: RadioCache = RadioCache::new();
static BLUETOOTH: RadioCache = RadioCache::new();

struct RadioCache(Mutex<Radio>);

struct Radio {
    /// Raised by every switch, so a reading started before it is not kept.
    epoch: u64,
    read: Option<(Instant, Option<bool>)>,
}

impl RadioCache {
    const fn new() -> Self {
        Self(Mutex::new(Radio {
            epoch: 0,
            read: None,
        }))
    }

    /// The kept value if still fresh, else the epoch to store a new one under.
    fn lookup(&self, now: Instant) -> Result<Option<bool>, u64> {
        let radio = self.0.lock().unwrap_or_else(|e| e.into_inner());
        match radio.read {
            Some((at, value)) if now.duration_since(at) < RADIO_TTL => Ok(value),
            _ => Err(radio.epoch),
        }
    }

    fn store(&self, epoch: u64, now: Instant, value: Option<bool>) {
        let mut radio = self.0.lock().unwrap_or_else(|e| e.into_inner());
        if radio.epoch == epoch {
            radio.read = Some((now, value));
        }
    }

    fn forget(&self) {
        let mut radio = self.0.lock().unwrap_or_else(|e| e.into_inner());
        radio.epoch += 1;
        radio.read = None;
    }
}

fn wifi_radio() -> Option<bool> {
    match run("nmcli", &["radio", "wifi"])?.trim() {
        "enabled" => Some(true),
        "disabled" => Some(false),
        _ => None,
    }
}

fn bluetooth_radio() -> Option<bool> {
    run("bluetoothctl", &["show"]).and_then(|t| parse_bluetooth(&t))
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Control {
    /// Percent, 0 to 100.
    Volume,
    ToggleMute,
    /// Percent, 1 to 100: a black screen cannot be undone by sight.
    Brightness,
    /// 0 is off, anything else on.
    Wifi,
    Bluetooth,
    PlayPause,
    NextTrack,
    PreviousTrack,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Media {
    pub playing: bool,
    pub title: String,
    pub artist: String,
    /// `mpris:artUrl`: a `file://`, `http(s)://` or empty value.
    #[serde(default)]
    pub art_url: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Status {
    pub cpu_percent: Option<u8>,
    pub memory_percent: Option<u8>,
    pub volume_percent: Option<u8>,
    pub muted: Option<bool>,
    pub brightness_percent: Option<u8>,
    pub wifi_enabled: Option<bool>,
    pub bluetooth_enabled: Option<bool>,
    pub media: Option<Media>,
}

fn run(program: &str, args: &[&str]) -> Option<String> {
    let mut child = Command::new(program)
        .args(args)
        // Its own group, so that helpers it started can be stopped with it.
        .process_group(0)
        .env("LC_ALL", "C.UTF-8")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    // Drain stdout concurrently with the child. Waiting for exit before reading can
    // deadlock when a tool writes more than the OS pipe buffer (the child blocks
    // in write while we keep waiting for it to exit).
    let mut stdout = child.stdout.take()?;
    let reader = thread::spawn(move || {
        let mut kept = Vec::with_capacity(4096);
        let mut buffer = [0u8; 1024];
        loop {
            let count = match stdout.read(&mut buffer) {
                Ok(0) => break,
                Ok(count) => count,
                Err(error) if error.kind() == std::io::ErrorKind::Interrupted => continue,
                Err(error) => return Err(error),
            };
            let remaining = 4096usize.saturating_sub(kept.len());
            kept.extend_from_slice(&buffer[..count.min(remaining)]);
        }
        String::from_utf8(kept)
            .map_err(|error| std::io::Error::new(std::io::ErrorKind::InvalidData, error))
    });

    let deadline = Instant::now() + TIMEOUT;
    let mut status = None;
    loop {
        if status.is_none() {
            status = child.try_wait().ok()?;
        }
        // The pipe stays open for as long as any grandchild holds it.
        if status.is_some() && reader.is_finished() {
            break;
        }
        if Instant::now() >= deadline {
            // SAFETY: the group was created for this child above.
            unsafe { libc::killpg(child.id() as libc::pid_t, libc::SIGKILL) };
            let _ = child.kill();
            let _ = child.wait();
            break;
        }
        thread::sleep(Duration::from_millis(10));
    }
    // A helper that left the group can still hold the pipe; do not wait for it.
    let grace = Instant::now() + Duration::from_millis(100);
    while !reader.is_finished() && Instant::now() < grace {
        thread::sleep(Duration::from_millis(5));
    }
    if !reader.is_finished() {
        return None;
    }
    let output = reader.join().ok()?.ok()?;
    status?.success().then_some(output)
}

fn percent(value: f64) -> u8 {
    value.round().clamp(0.0, 100.0) as u8
}

/// `Volume: 0.40` or `Volume: 0.40 [MUTED]`.
fn parse_volume(text: &str) -> Option<(u8, bool)> {
    let value: f64 = text
        .strip_prefix("Volume:")?
        .split_whitespace()
        .next()?
        .parse()
        .ok()?;
    Some((percent(value * 100.0), text.contains("[MUTED]")))
}

/// Monitors with no backlight are dimmed in software (see `mrx-display`); this is that level.
fn software_brightness() -> Option<u8> {
    let xrandr = std::env::var_os("PATH")?
        .to_str()?
        .split(':')
        .any(|dir| std::path::Path::new(dir).join("xrandr").is_file());
    if !xrandr {
        return None;
    }
    let dir = std::env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into());
    let level = std::fs::read_to_string(format!("{dir}/mrx-brightness"))
        .ok()
        .and_then(|t| t.trim().parse::<u8>().ok())
        .unwrap_or(100);
    Some(level.clamp(1, 100))
}

/// `brightnessctl -m`: `device,class,current,50%,maximum`.
fn parse_brightness(text: &str) -> Option<u8> {
    let field = text.lines().next()?.split(',').nth(3)?;
    field
        .strip_suffix('%')?
        .parse::<u8>()
        .ok()
        .filter(|v| *v <= 100)
}

fn parse_bluetooth(text: &str) -> Option<bool> {
    text.lines().find_map(|line| match line.trim() {
        "Powered: yes" => Some(true),
        "Powered: no" => Some(false),
        _ => None,
    })
}

/// Busy and total jiffies from the first line of `/proc/stat`.
fn parse_cpu(text: &str) -> Option<(u64, u64)> {
    let mut fields = text.lines().next()?.split_whitespace();
    if fields.next()? != "cpu" {
        return None;
    }
    let values: Vec<u64> = fields.take(8).filter_map(|v| v.parse().ok()).collect();
    if values.len() < 5 {
        return None;
    }
    let total: u64 = values.iter().sum();
    Some((total - values[3] - values[4], total))
}

fn parse_memory(text: &str) -> Option<u8> {
    let field = |name: &str| {
        text.lines()
            .find_map(|line| line.strip_prefix(name))
            .and_then(|rest| rest.split_whitespace().next())
            .and_then(|v| v.parse::<f64>().ok())
    };
    let total = field("MemTotal:")?;
    (total > 0.0).then_some(())?;
    Some(percent((total - field("MemAvailable:")?) * 100.0 / total))
}

fn cpu_percent() -> Option<u8> {
    let sample = || parse_cpu(&std::fs::read_to_string("/proc/stat").ok()?);
    let first = sample()?;
    thread::sleep(Duration::from_millis(120));
    let second = sample()?;
    let total = second.1.checked_sub(first.1).filter(|v| *v > 0)?;
    Some(percent(
        second.0.saturating_sub(first.0) as f64 * 100.0 / total as f64,
    ))
}

fn media() -> Option<Media> {
    // One call, so the fields also come from the same player.
    let text = run(
        "playerctl",
        &[
            "metadata",
            "--format",
            "{{status}}\u{1f}{{title}}\u{1f}{{artist}}\u{1f}{{mpris:artUrl}}",
        ],
    )?;
    let mut fields = text.trim_end_matches('\n').split('\u{1f}');
    let playing = match fields.next()?.trim() {
        "Playing" => true,
        "Paused" => false,
        _ => return None,
    };
    let mut short = || {
        fields
            .next()
            .map(|v| v.trim().chars().take(80).collect::<String>())
            .unwrap_or_default()
    };
    let title = short();
    let artist = short();
    let art_url = fields
        .next()
        .map(|v| v.trim().to_string())
        .filter(|v| v.len() < 1024)
        .unwrap_or_default();
    Some(Media {
        playing,
        title,
        artist,
        art_url,
    })
}

/// Blocks for at most a few command timeouts; call it off the WM event loop.
pub fn status() -> Status {
    thread::scope(|scope| {
        let cpu = scope.spawn(cpu_percent);
        let volume = scope.spawn(|| {
            run("wpctl", &["get-volume", "@DEFAULT_AUDIO_SINK@"]).and_then(|t| parse_volume(&t))
        });
        let brightness = scope.spawn(|| {
            run("brightnessctl", &["-m", "-c", "backlight"])
                .and_then(|t| parse_brightness(&t))
                .or_else(software_brightness)
        });
        let now = Instant::now();
        // A thread and a process only when the kept value has expired.
        let wifi = WIFI
            .lookup(now)
            .map_err(|epoch| (epoch, scope.spawn(wifi_radio)));
        let bluetooth = BLUETOOTH
            .lookup(now)
            .map_err(|epoch| (epoch, scope.spawn(bluetooth_radio)));
        let media = scope.spawn(media);
        let volume = volume.join().ok().flatten();
        Status {
            cpu_percent: cpu.join().ok().flatten(),
            memory_percent: std::fs::read_to_string("/proc/meminfo")
                .ok()
                .and_then(|t| parse_memory(&t)),
            volume_percent: volume.map(|v| v.0),
            muted: volume.map(|v| v.1),
            brightness_percent: brightness.join().ok().flatten(),
            wifi_enabled: wifi.unwrap_or_else(|(epoch, reading)| {
                let value = reading.join().ok().flatten();
                WIFI.store(epoch, now, value);
                value
            }),
            bluetooth_enabled: bluetooth.unwrap_or_else(|(epoch, reading)| {
                let value = reading.join().ok().flatten();
                BLUETOOTH.store(epoch, now, value);
                value
            }),
            media: media.join().ok().flatten(),
        }
    })
}

/// The program and arguments for a control, or why the value is unacceptable.
fn command(
    control: Control,
    value: Option<u8>,
) -> Result<(&'static str, Vec<String>), &'static str> {
    let level = |minimum: u8| {
        value
            .filter(|v| (minimum..=100).contains(v))
            .ok_or("value out of range")
    };
    let on = || value.map(|v| v != 0).ok_or("value required");
    let owned = |args: &[&str]| args.iter().map(|a| a.to_string()).collect::<Vec<_>>();
    Ok(match control {
        Control::Volume => {
            let level = format!("{}%", level(0)?);
            (
                "wpctl",
                owned(&["set-volume", "@DEFAULT_AUDIO_SINK@", &level]),
            )
        }
        Control::ToggleMute => (
            "wpctl",
            owned(&["set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"]),
        ),
        Control::Brightness => {
            let level = format!("{}%", level(1)?);
            ("brightnessctl", owned(&["-c", "backlight", "set", &level]))
        }
        Control::Wifi => (
            "nmcli",
            owned(&["radio", "wifi", if on()? { "on" } else { "off" }]),
        ),
        Control::Bluetooth => (
            "bluetoothctl",
            owned(&["power", if on()? { "on" } else { "off" }]),
        ),
        Control::PlayPause => ("mrx-media", owned(&["play-pause"])),
        Control::NextTrack => ("mrx-media", owned(&["next"])),
        Control::PreviousTrack => ("mrx-media", owned(&["previous"])),
    })
}

pub fn apply(control: Control, value: Option<u8>) -> Result<(), String> {
    let (program, args) = command(control, value)?;
    // No backlight device (a desktop monitor): `mrx-display` dims in software instead.
    let (program, args) = if program == "brightnessctl"
        && run("brightnessctl", &["-c", "backlight", "-m"]).is_none_or(|t| t.trim().is_empty())
    {
        let level = args
            .last()
            .map(|l| l.trim_end_matches('%').to_owned())
            .unwrap_or_default();
        ("mrx-display", vec!["brightness".to_owned(), level])
    } else {
        (program, args)
    };
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let radio = match control {
        Control::Wifi => Some(&WIFI),
        Control::Bluetooth => Some(&BLUETOOTH),
        _ => None,
    };
    // Before and after: a status request may run while the switch is in progress.
    radio.inspect(|r| r.forget());
    let result = run(program, &args);
    radio.inspect(|r| r.forget());
    result
        .map(drop)
        .ok_or_else(|| format!("{program} is missing, refused the request or timed out"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn run_drains_large_stdout_without_exceeding_capture_limit() {
        // More than a typical pipe buffer: the child must not block while the
        // parent waits for it, and the retained result stays bounded.
        let output = run("sh", &["-c", "head -c 131072 /dev/zero | tr '\\000' x"])
            .expect("large stdout command should complete");
        assert_eq!(output.len(), 4096);
        assert!(output.bytes().all(|byte| byte == b'x'));
    }

    #[test]
    fn radio_state_expires_and_is_forgotten_on_a_switch() {
        let cache = RadioCache::new();
        let start = Instant::now();
        let epoch = cache.lookup(start).unwrap_err();
        cache.store(epoch, start, Some(true));
        assert_eq!(cache.lookup(start + RADIO_TTL / 2), Ok(Some(true)));
        assert!(cache.lookup(start + RADIO_TTL).is_err());

        cache.forget();
        assert!(cache.lookup(start).is_err());
        // A reading that began before the switch is dropped.
        cache.store(epoch, start, Some(true));
        assert!(cache.lookup(start).is_err());
    }

    #[test]
    fn parses_tool_output() {
        assert_eq!(parse_volume("Volume: 0.40\n"), Some((40, false)));
        assert_eq!(parse_volume("Volume: 1.30 [MUTED]\n"), Some((100, true)));
        assert_eq!(parse_volume("no sink"), None);
        assert_eq!(parse_brightness("intel,backlight,500,50%,1000\n"), Some(50));
        assert_eq!(parse_brightness(""), None);
        assert_eq!(
            parse_bluetooth("Controller X\n\tPowered: yes\n"),
            Some(true)
        );
        assert_eq!(parse_bluetooth("No default controller available"), None);
        assert_eq!(parse_cpu("cpu  10 0 10 70 10 0 0 0 0 0\n"), Some((20, 100)));
        assert_eq!(
            parse_memory("MemTotal: 1000 kB\nMemAvailable: 250 kB\n"),
            Some(75)
        );
    }

    #[test]
    fn controls_use_fixed_arguments_and_bounded_values() {
        assert_eq!(command(Control::Volume, Some(30)).unwrap().1[2], "30%");
        assert!(command(Control::Volume, Some(101)).is_err());
        assert!(command(Control::Brightness, Some(0)).is_err());
        assert!(command(Control::Wifi, None).is_err());
        assert_eq!(
            command(Control::Bluetooth, Some(0)).unwrap().1,
            ["power", "off"]
        );
    }
}

#[cfg(test)]
mod timeout_tests {
    use super::*;

    #[test]
    fn a_grandchild_holding_the_pipe_does_not_outlast_the_timeout() {
        let start = Instant::now();
        assert_eq!(run("sh", &["-c", "sleep 6; true"]), None);
        assert!(
            start.elapsed() < Duration::from_secs(3),
            "{:?}",
            start.elapsed()
        );
        let start = Instant::now();
        assert_eq!(
            run("sh", &["-c", "sleep 6 & echo ok"]).as_deref(),
            Some("ok\n")
        );
        assert!(
            start.elapsed() < Duration::from_secs(3),
            "{:?}",
            start.elapsed()
        );
    }
}

#[cfg(test)]
mod media_tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn media_is_read_with_one_playerctl_process() {
        let dir = std::env::temp_dir().join(format!("mrx-playerctl-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let log = dir.join("calls");
        let tool = dir.join("playerctl");
        std::fs::write(
            &tool,
            format!(
                "#!/bin/sh\necho x >>'{}'\ncase \"$*\" in\n  *--format*) printf 'Playing\\037Song\\037Band\\037file:///a.png\\n' ;;\n  status) echo Playing ;;\n  *title) echo Song ;;\n  *artist) echo Band ;;\n  *) echo file:///a.png ;;\nesac\n",
                log.display()
            ),
        )
        .unwrap();
        std::fs::set_permissions(&tool, std::fs::Permissions::from_mode(0o755)).unwrap();
        let path = std::env::var_os("PATH").unwrap_or_default();
        let with_tool =
            std::env::join_paths(std::iter::once(dir.clone()).chain(std::env::split_paths(&path)))
                .unwrap();
        std::env::set_var("PATH", with_tool);
        let found = media();
        std::env::set_var("PATH", path);
        let calls = std::fs::read_to_string(&log).unwrap().lines().count();
        std::fs::remove_dir_all(&dir).unwrap();
        let found = found.expect("a playing track");
        assert_eq!(
            (
                found.title.as_str(),
                found.artist.as_str(),
                found.art_url.as_str()
            ),
            ("Song", "Band", "file:///a.png")
        );
        assert_eq!(calls, 1);
    }
}
