//! Shared, versioned data model for MRX Desktop.
//!
//! This crate deliberately contains no X11 or Qt code so the protocol and
//! settings model can be tested without starting a graphical session.

pub mod applications;
pub mod desktop_exec;
pub mod layout;
pub mod notifications;
pub mod system;

use anyhow::Context;
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs::{self, OpenOptions},
    io::Write,
    path::{Path, PathBuf},
};

pub const IPC_PROTOCOL_VERSION: u32 = 3;
pub const SOCKET_NAME: &str = "mrx.sock";
pub const DEFAULT_WORKSPACES: usize = 9;
pub const MAX_WORKSPACES: usize = 32;
/// Larger values push tiled windows off the screen or shrink them to nothing.
pub const MAX_GAPS: u32 = 128;
pub const MAX_BORDER_WIDTH: u32 = 32;
/// Names are repeated in every snapshot, which has to fit one IPC frame.
pub const MAX_WORKSPACE_NAME_CHARS: usize = 32;
/// Record budget per application page; leaves room for the envelope in 64 KiB.
const APPLICATION_PAGE_BYTES: usize = 56 * 1024;

fn clamp_text(text: &mut String) {
    const LIMIT: usize = 256;
    if let Some((end, _)) = text.char_indices().nth(LIMIT) {
        text.truncate(end);
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(default)]
pub struct Settings {
    pub animation: AnimationSettings,
    pub appearance: AppearanceSettings,
    pub workspace: WorkspaceSettings,
    pub window: WindowSettings,
    pub compositor: CompositorSettings,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct CompositorSettings {
    /// "mrx" is the compositor built into the window manager. "picom" is only accepted
    /// from older settings files and means the same thing: Picom is no longer used.
    pub backend: String,
    /// Soft shadows behind ordinary windows.
    pub shadows: bool,
    /// Blur behind translucent windows (a translucent terminal, for example).
    pub blur: bool,
    /// Antialiased corner radius of ordinary windows in pixels; 0 keeps them square.
    pub corner_radius: u32,
}

impl Default for CompositorSettings {
    fn default() -> Self {
        Self {
            backend: "mrx".into(),
            shadows: true,
            blur: false,
            corner_radius: 10,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct AnimationSettings {
    pub enabled: bool,
    pub workspace_duration_ms: u64,
    pub window_open: bool,
    pub window_close: bool,
    pub easing: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct AppearanceSettings {
    pub theme: String,
    pub accent: String,
    pub corner_radius: u32,
    pub panel_opacity: f32,
    pub gaps: u32,
    pub border_width: u32,
    /// "manga-dark", "manga-light", "none" or an absolute image path.
    pub wallpaper: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct WorkspaceSettings {
    pub count: usize,
    pub wrap: bool,
    pub names: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct WindowSettings {
    pub layout: String,
    pub focus_follows_pointer: bool,
    pub master_ratio: f32,
    pub floating_modifier: String,
}

impl Default for AnimationSettings {
    fn default() -> Self {
        Self {
            enabled: true,
            workspace_duration_ms: 280,
            window_open: true,
            window_close: true,
            easing: "ease-out-cubic".into(),
        }
    }
}

impl Default for AppearanceSettings {
    fn default() -> Self {
        Self {
            theme: "amber-gold".into(),
            accent: "#D6A84B".into(),
            corner_radius: 14,
            panel_opacity: 0.94,
            gaps: 8,
            border_width: 0,
            wallpaper: "manga-dark".into(),
        }
    }
}

impl Default for WorkspaceSettings {
    fn default() -> Self {
        Self {
            count: DEFAULT_WORKSPACES,
            wrap: true,
            names: (1..=DEFAULT_WORKSPACES).map(|n| n.to_string()).collect(),
        }
    }
}

impl Default for WindowSettings {
    fn default() -> Self {
        Self {
            layout: "dwindle".into(),
            focus_follows_pointer: true,
            master_ratio: 0.5,
            floating_modifier: "super".into(),
        }
    }
}

impl Settings {
    /// Resolve the per-session configuration directory. The explicit MRX
    /// override keeps the session isolated from other desktop environments.
    pub fn config_dir() -> PathBuf {
        if let Some(path) = std::env::var_os("MRX_CONFIG_HOME") {
            return PathBuf::from(path);
        }
        std::env::var_os("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .unwrap_or_else(|| {
                PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".config")
            })
            .join("mrx")
    }

    pub fn path() -> PathBuf {
        Self::config_dir().join("settings.toml")
    }

    pub fn validate_profile_name(name: &str) -> anyhow::Result<()> {
        anyhow::ensure!(
            !name.is_empty() && name.len() <= 48,
            "profile name must contain 1-48 characters"
        );
        anyhow::ensure!(
            name.bytes()
                .all(|byte| byte.is_ascii_alphanumeric() || byte == b'-' || byte == b'_'),
            "profile name may contain only ASCII letters, digits, '-' and '_'"
        );
        Ok(())
    }

    fn profiles_dir() -> anyhow::Result<PathBuf> {
        let dir = Self::config_dir().join("profiles");
        match fs::symlink_metadata(&dir) {
            Ok(metadata) if metadata.file_type().is_symlink() => {
                anyhow::bail!("refusing to use a symlink as the profiles directory")
            }
            Ok(metadata) if !metadata.is_dir() => {
                anyhow::bail!("profiles path exists but is not a directory")
            }
            Ok(_) => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => fs::create_dir_all(&dir)?,
            Err(error) => return Err(error.into()),
        }
        Ok(dir)
    }

    pub fn profile_path(name: &str) -> anyhow::Result<PathBuf> {
        Self::validate_profile_name(name)?;
        Ok(Self::config_dir()
            .join("profiles")
            .join(format!("{name}.toml")))
    }

    pub fn load_profile(name: &str) -> anyhow::Result<Self> {
        let dir = Self::profiles_dir()?;
        let path = Self::profile_path(name)?;
        let metadata = fs::symlink_metadata(&path)?;
        anyhow::ensure!(
            !metadata.file_type().is_symlink() && metadata.is_file(),
            "profile is not a regular file"
        );
        let contents = fs::read_to_string(path)?;
        let mut settings: Self = toml::from_str(&contents)?;
        settings.clamp_to_limits();
        settings.validate()?;
        let _ = dir;
        Ok(settings)
    }

    pub fn save_profile_atomic(&self, name: &str) -> anyhow::Result<()> {
        self.validate()?;
        let _ = Self::profiles_dir()?;
        let path = Self::profile_path(name)?;
        self.save_to_path_atomic(&path)
    }

    pub fn load() -> anyhow::Result<Self> {
        Self::load_from_path(&Self::path())
    }

    /// Load settings from an explicit path. A missing file means first-run
    /// defaults; unreadable, malformed or invalid existing files are errors.
    /// In particular, callers must not silently replace a user's broken
    /// configuration with defaults on the next settings write.
    fn load_from_path(path: &Path) -> anyhow::Result<Self> {
        let contents = match fs::read_to_string(path) {
            Ok(contents) => contents,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                return Ok(Self::default());
            }
            Err(error) => return Err(error.into()),
        };
        let mut settings: Self = toml::from_str(&contents)
            .with_context(|| format!("failed to parse settings file {}", path.display()))?;
        settings.clamp_to_limits();
        settings
            .validate()
            .with_context(|| format!("settings file {} contains invalid values", path.display()))?;
        Ok(settings)
    }

    /// Files written before a limit existed are brought inside it rather than refused,
    /// because a settings file that fails to load stops the window manager starting.
    fn clamp_to_limits(&mut self) {
        self.appearance.gaps = self.appearance.gaps.min(MAX_GAPS);
        self.appearance.border_width = self.appearance.border_width.min(MAX_BORDER_WIDTH);
        for name in &mut self.workspace.names {
            if let Some((end, _)) = name.char_indices().nth(MAX_WORKSPACE_NAME_CHARS) {
                name.truncate(end);
            }
        }
    }

    /// Reject invalid values before they reach the window manager or shell.
    pub fn validate(&self) -> anyhow::Result<()> {
        anyhow::ensure!(
            (1..=MAX_WORKSPACES).contains(&self.workspace.count),
            "workspace count must be between 1 and {MAX_WORKSPACES}"
        );
        anyhow::ensure!(
            self.workspace.names.len() <= MAX_WORKSPACES,
            "workspace names cannot exceed {MAX_WORKSPACES} entries"
        );
        anyhow::ensure!(
            self.workspace
                .names
                .iter()
                .all(|name| name.chars().count() <= MAX_WORKSPACE_NAME_CHARS),
            "workspace names cannot exceed {MAX_WORKSPACE_NAME_CHARS} characters"
        );
        anyhow::ensure!(
            self.appearance.gaps <= MAX_GAPS,
            "gaps cannot exceed {MAX_GAPS}"
        );
        anyhow::ensure!(
            self.appearance.border_width <= MAX_BORDER_WIDTH,
            "border width cannot exceed {MAX_BORDER_WIDTH}"
        );
        anyhow::ensure!(
            (0.2..=1.0).contains(&self.appearance.panel_opacity),
            "panel opacity must be between 0.2 and 1.0"
        );
        anyhow::ensure!(
            (0.2..=0.8).contains(&self.window.master_ratio),
            "master ratio must be between 0.2 and 0.8"
        );
        anyhow::ensure!(
            matches!(self.compositor.backend.as_str(), "picom" | "mrx"),
            "compositor backend must be picom or mrx"
        );
        anyhow::ensure!(
            self.animation.workspace_duration_ms <= 2_000,
            "workspace animation duration cannot exceed 2000 ms"
        );
        anyhow::ensure!(
            matches!(
                self.window.layout.as_str(),
                "dwindle" | "master-stack" | "monocle" | "columns"
            ),
            "unsupported layout: {}",
            self.window.layout
        );
        anyhow::ensure!(
            self.appearance.accent.len() == 7
                && self.appearance.accent.starts_with('#')
                && self.appearance.accent[1..]
                    .bytes()
                    .all(|b| b.is_ascii_hexdigit()),
            "accent must be a six-digit hexadecimal color"
        );
        let wallpaper = self.appearance.wallpaper.as_str();
        anyhow::ensure!(
            matches!(wallpaper, "manga-dark" | "manga-light" | "none")
                || (wallpaper.starts_with('/') && wallpaper.len() <= 4096),
            "wallpaper must be manga-dark, manga-light, none or an absolute path"
        );
        Ok(())
    }

    /// Persist using a same-directory temporary file, fsync and atomic rename.
    pub fn save_atomic(&self) -> anyhow::Result<()> {
        self.validate()?;
        self.save_to_path_atomic(&Self::path())
    }

    fn save_to_path_atomic(&self, path: &Path) -> anyhow::Result<()> {
        self.validate()?;
        let parent = path
            .parent()
            .ok_or_else(|| anyhow::anyhow!("settings path has no parent directory"))?;
        fs::create_dir_all(parent)?;
        let filename = path
            .file_name()
            .and_then(|value| value.to_str())
            .ok_or_else(|| anyhow::anyhow!("settings filename is invalid"))?;
        let temp = parent.join(format!(".{filename}.{}.tmp", std::process::id()));
        let serialized = toml::to_string_pretty(self)?;
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&temp)
            .or_else(|error| {
                if error.kind() == std::io::ErrorKind::AlreadyExists {
                    fs::remove_file(&temp)?;
                    OpenOptions::new().write(true).create_new(true).open(&temp)
                } else {
                    Err(error)
                }
            })?;
        let result = (|| -> anyhow::Result<()> {
            file.write_all(serialized.as_bytes())?;
            file.sync_all()?;
            drop(file);
            fs::rename(&temp, path)?;
            if let Ok(directory) = OpenOptions::new().read(true).open(parent) {
                let _ = directory.sync_all();
            }
            Ok(())
        })();
        if result.is_err() {
            let _ = fs::remove_file(&temp);
        }
        result
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default, PartialEq)]
#[serde(default)]
pub struct WindowInfo {
    pub id: u32,
    pub title: String,
    pub class: String,
    pub workspace: u32,
    #[serde(default)]
    pub monitor: String,
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
    pub focused: bool,
    pub floating: bool,
    pub fullscreen: bool,
    #[serde(default)]
    pub maximized_horz: bool,
    #[serde(default)]
    pub maximized_vert: bool,
    #[serde(default)]
    pub minimized: bool,
    #[serde(default)]
    pub above: bool,
    #[serde(default)]
    pub below: bool,
    /// ICCCM WM_TRANSIENT_FOR parent XID, or zero for an ordinary toplevel.
    #[serde(default)]
    pub transient_for: u32,
    /// EWMH modal-dialog state; modal descendants take focus over their parent.
    #[serde(default)]
    pub modal: bool,
    /// ICCCM WM_HINTS urgency bit; the client owns setting and clearing it.
    #[serde(default)]
    pub urgent: bool,
    /// EWMH dock/panel clients are sticky and excluded from workspace tiling.
    #[serde(default)]
    pub dock: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct WorkspaceInfo {
    pub id: u32,
    /// Monitor that owns this workspace instance. Workspace numbers are
    /// local to a monitor and may therefore repeat across outputs.
    #[serde(default)]
    pub monitor: String,
    pub name: String,
    pub active: bool,
    pub windows: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Snapshot {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sequence: Option<u64>,
    pub protocol_version: u32,
    pub compositor: String,
    pub active_workspace: u32,
    pub workspaces: Vec<WorkspaceInfo>,
    pub windows: Vec<WindowInfo>,
    pub settings: Settings,
    pub monitors: Vec<MonitorInfo>,
    #[serde(default)]
    pub notifications: Vec<notifications::Notification>,
    /// Latest keyboard request for the shell; `serial` changes on each press.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub shell_request: Option<ShellRequest>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ShellRequest {
    pub serial: u64,
    /// "launcher", "dashboard", "settings" or "clipboard".
    pub action: String,
    pub monitor: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default, PartialEq)]
pub struct MonitorInfo {
    pub name: String,
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
    pub focused: bool,
    /// Active workspace local to this monitor. Defaults to workspace 1 for
    /// snapshots produced by earlier protocol-v2 MRX builds.
    #[serde(default = "default_monitor_workspace")]
    pub active_workspace: u32,
}

fn default_monitor_workspace() -> u32 {
    1
}

/// Versioned IPC request envelope. IDs correlate each response with its
/// originating request, even when clients pipeline or retry operations.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct RequestEnvelope {
    pub protocol_version: u32,
    pub request_id: u64,
    pub request: Request,
}

impl RequestEnvelope {
    pub fn validate(&self) -> anyhow::Result<()> {
        anyhow::ensure!(
            self.protocol_version == IPC_PROTOCOL_VERSION,
            "unsupported IPC protocol version {}; expected {}",
            self.protocol_version,
            IPC_PROTOCOL_VERSION
        );
        if let Request::SearchApplications { query, .. } = &self.request {
            anyhow::ensure!(
                query.len() <= 256,
                "application search query exceeds 256 bytes"
            );
        }
        if let Request::LaunchApplication { desktop_file_id } = &self.request {
            anyhow::ensure!(
                !desktop_file_id.is_empty()
                    && desktop_file_id.len() <= 255
                    && !desktop_file_id.contains('/')
                    && !desktop_file_id.contains('\\')
                    && !desktop_file_id.chars().any(char::is_control),
                "invalid desktop-file ID"
            );
        }
        Ok(())
    }
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum PowerAction {
    Suspend,
    Reboot,
    Poweroff,
}

impl PowerAction {
    /// The `systemctl` verb. Fixed strings only; nothing comes from the client.
    pub fn verb(self) -> &'static str {
        match self {
            Self::Suspend => "suspend",
            Self::Reboot => "reboot",
            Self::Poweroff => "poweroff",
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "command", rename_all = "snake_case")]
pub enum Request {
    Snapshot,
    Subscribe,
    /// Replies are paged to stay within the frame limit; follow `next_offset`.
    ListApplications {
        #[serde(default)]
        offset: u32,
    },
    SearchApplications {
        query: String,
        #[serde(default)]
        offset: u32,
    },
    LaunchApplication {
        desktop_file_id: String,
    },
    ListProcesses,
    SwitchWorkspace {
        id: u32,
    },
    SwitchWorkspaceOnMonitor {
        monitor: String,
        id: u32,
    },
    SwitchRelative {
        direction: String,
    },
    FocusWindow {
        id: u32,
    },
    CloseWindow {
        id: u32,
    },
    DismissNotification {
        id: u32,
    },
    /// Press one of a notification's action buttons (announced to the sender).
    InvokeNotificationAction {
        id: u32,
        key: String,
    },
    /// Ask systemd-logind to suspend, restart or power off. Logging out is `shutdown`.
    Power {
        action: PowerAction,
    },
    /// Readings for the dashboard; polled only while it is open.
    SystemStatus,
    Control {
        control: system::Control,
        #[serde(default)]
        value: Option<u8>,
    },
    MoveWindow {
        id: u32,
        workspace: u32,
    },
    MoveWindowToMonitor {
        id: u32,
        monitor: String,
        workspace: u32,
    },
    SetSetting {
        key: String,
        value: serde_json::Value,
    },
    ReloadSettings,
    Ping,
    GetOperation {
        id: u64,
    },
    UndoSettings,
    ResetSettings,
    ExportSettingsProfile {
        name: String,
    },
    ImportSettingsProfile {
        name: String,
    },
    Health,
    Shutdown,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Response {
    pub protocol_version: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub request_id: Option<u64>,
    pub ok: bool,
    pub message: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub snapshot: Option<Snapshot>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub settings: Option<Settings>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub data: Option<BTreeMap<String, serde_json::Value>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub applications: Option<Vec<applications::ApplicationSummary>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub processes: Option<Vec<ProcessInfo>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub operation: Option<OperationResult>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<OperationError>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub health: Option<HealthReport>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sequence: Option<u64>,
    /// Present when more application records follow this page.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub next_offset: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ProcessInfo {
    pub pid: u32,
    pub desktop_file_id: String,
    pub name: String,
    pub started_at_unix_ms: u64,
    /// One of: running, exited, or error.
    pub status: String,
    pub exit_code: Option<i32>,
    pub error: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct HealthReport {
    pub pid: u32,
    pub uptime_ms: u64,
    pub managed_windows: usize,
    pub monitor_count: usize,
    pub active_ipc_clients: usize,
    pub active_subscriptions: usize,
    pub subscription_events_sent: u64,
    pub subscription_bytes_sent: u64,
    pub subscription_disconnects: u64,
    pub subscription_slow_clients_dropped: u64,
    pub subscription_write_timeouts: u64,
    pub subscription_max_write_latency_ms: u64,
    pub operations_queued: usize,
    pub operations_succeeded: usize,
    pub operations_failed: usize,
    /// Cumulative internal snapshot publication diagnostics (additive to IPC v3).
    #[serde(default)]
    pub snapshot_signal_generation: u64,
    #[serde(default)]
    pub snapshot_builds: u64,
    #[serde(default)]
    pub snapshot_build_time_us_total: u64,
    #[serde(default)]
    pub snapshot_build_time_us_max: u64,
    #[serde(default)]
    pub snapshot_serializations: u64,
    #[serde(default)]
    pub snapshot_serialization_bytes: u64,
    #[serde(default)]
    pub snapshot_serialization_time_us_total: u64,
    #[serde(default)]
    pub snapshot_wait_timeouts: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum OperationStatus {
    Queued,
    Succeeded,
    Failed,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct OperationError {
    pub code: String,
    pub message: String,
    pub retryable: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct OperationResult {
    pub id: u64,
    pub kind: String,
    pub status: OperationStatus,
    pub message: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<OperationError>,
}

impl Response {
    pub fn ok(message: impl Into<String>) -> Self {
        Self {
            protocol_version: IPC_PROTOCOL_VERSION,
            request_id: None,
            ok: true,
            message: message.into(),
            snapshot: None,
            settings: None,
            data: None,
            applications: None,
            processes: None,
            operation: None,
            error: None,
            health: None,
            sequence: None,
            next_offset: None,
        }
    }

    pub fn err(message: impl Into<String>) -> Self {
        Self {
            protocol_version: IPC_PROTOCOL_VERSION,
            request_id: None,
            ok: false,
            message: message.into(),
            snapshot: None,
            settings: None,
            data: None,
            applications: None,
            processes: None,
            operation: None,
            error: None,
            health: None,
            sequence: None,
            next_offset: None,
        }
    }

    pub fn err_code(code: impl Into<String>, message: impl Into<String>, retryable: bool) -> Self {
        let error = OperationError {
            code: code.into(),
            message: message.into(),
            retryable,
        };
        let mut response = Self::err(error.message.clone());
        response.error = Some(error);
        response
    }

    pub fn with_processes(processes: Vec<ProcessInfo>) -> Self {
        let mut response = Self::ok("processes");
        response.processes = Some(processes);
        response
    }

    pub fn with_applications(applications: Vec<applications::ApplicationSummary>) -> Self {
        let mut response = Self::ok("applications");
        response.applications = Some(applications);
        response
    }

    /// One page of application records starting at `offset`, sized to fit an
    /// IPC frame. Over-long descriptive fields are shortened so that every
    /// page makes progress.
    pub fn application_page(
        all: impl IntoIterator<Item = applications::ApplicationSummary>,
        offset: u32,
    ) -> Self {
        let mut page = Vec::new();
        let mut used = 0;
        let mut next_offset = None;
        for (index, mut entry) in all.into_iter().enumerate().skip(offset as usize) {
            clamp_text(&mut entry.name);
            for text in [&mut entry.generic_name, &mut entry.comment, &mut entry.icon]
                .into_iter()
                .flatten()
            {
                clamp_text(text);
            }
            entry.categories.truncate(16);
            entry.categories.iter_mut().for_each(clamp_text);
            let size = serde_json::to_vec(&entry).map_or(0, |bytes| bytes.len() + 1);
            if !page.is_empty() && used + size > APPLICATION_PAGE_BYTES {
                next_offset = u32::try_from(index).ok();
                break;
            }
            used += size;
            page.push(entry);
        }
        let mut response = Self::with_applications(page);
        response.next_offset = next_offset;
        response
    }

    pub fn with_operation(operation: OperationResult) -> Self {
        let mut response = Self::ok(operation.message.clone());
        response.operation = Some(operation);
        response
    }

    pub fn with_health(health: HealthReport) -> Self {
        let mut response = Self::ok("healthy");
        response.health = Some(health);
        response
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn ipc_request_envelope_round_trips_and_validates_version() {
        let envelope = RequestEnvelope {
            protocol_version: IPC_PROTOCOL_VERSION,
            request_id: 42,
            request: Request::Ping,
        };
        envelope.validate().unwrap();
        let encoded = serde_json::to_string(&envelope).unwrap();
        let decoded: RequestEnvelope = serde_json::from_str(&encoded).unwrap();
        assert_eq!(decoded, envelope);
    }

    #[test]
    fn ipc_request_envelope_rejects_unknown_protocol_versions() {
        let envelope = RequestEnvelope {
            protocol_version: IPC_PROTOCOL_VERSION + 1,
            request_id: 99,
            request: Request::Ping,
        };
        assert!(envelope.validate().is_err());
    }

    #[test]
    fn operation_result_round_trips_structured_status_and_error() {
        let operation = OperationResult {
            id: 17,
            kind: "move_window".into(),
            status: OperationStatus::Failed,
            message: "window 999 is not managed".into(),
            error: Some(OperationError {
                code: "window_not_found".into(),
                message: "window 999 is not managed".into(),
                retryable: false,
            }),
        };
        let encoded = serde_json::to_string(&operation).unwrap();
        assert!(encoded.contains("\"status\":\"failed\""));
        let decoded: OperationResult = serde_json::from_str(&encoded).unwrap();
        assert_eq!(decoded, operation);
    }

    #[test]
    fn get_operation_request_round_trips() {
        let request = Request::GetOperation { id: 123 };
        let encoded = serde_json::to_string(&request).unwrap();
        let decoded: Request = serde_json::from_str(&encoded).unwrap();
        assert_eq!(decoded, request);
    }

    #[test]
    fn response_includes_optional_operation_and_error_details() {
        let operation = OperationResult {
            id: 1,
            kind: "reload_settings".into(),
            status: OperationStatus::Queued,
            message: "operation queued".into(),
            error: None,
        };
        let response = Response::with_operation(operation.clone());
        assert!(response.ok);
        assert_eq!(response.operation, Some(operation));
        let error = Response::err_code("invalid_workspace", "workspace out of range", false);
        assert_eq!(error.error.unwrap().code, "invalid_workspace");
    }

    #[test]
    fn health_and_shutdown_requests_round_trip() {
        for request in [Request::Health, Request::Shutdown] {
            let encoded = serde_json::to_string(&request).unwrap();
            let decoded: Request = serde_json::from_str(&encoded).unwrap();
            assert_eq!(decoded, request);
        }
    }

    #[test]
    fn snapshot_carries_optional_subscription_sequence() {
        let snapshot = Snapshot {
            shell_request: None,
            notifications: Vec::new(),
            sequence: Some(4),
            protocol_version: IPC_PROTOCOL_VERSION,
            compositor: "mrx-x11".into(),
            active_workspace: 1,
            workspaces: vec![],
            windows: vec![],
            settings: Settings::default(),
            monitors: vec![],
        };
        let encoded = serde_json::to_string(&snapshot).unwrap();
        let decoded: Snapshot = serde_json::from_str(&encoded).unwrap();
        assert_eq!(decoded.sequence, Some(4));
    }

    #[test]
    fn snapshot_sequence_is_optional_and_serialized_when_present() {
        let mut response = Response::ok("snapshot event");
        response.sequence = Some(9);
        let encoded = serde_json::to_string(&response).unwrap();
        let decoded: Response = serde_json::from_str(&encoded).unwrap();
        assert_eq!(decoded.sequence, Some(9));
    }

    #[test]
    fn health_report_serializes_process_and_service_metrics() {
        let health = HealthReport {
            pid: 42,
            uptime_ms: 1234,
            managed_windows: 3,
            monitor_count: 2,
            active_ipc_clients: 1,
            active_subscriptions: 1,
            subscription_events_sent: 7,
            subscription_bytes_sent: 2048,
            subscription_disconnects: 1,
            subscription_slow_clients_dropped: 0,
            subscription_write_timeouts: 0,
            subscription_max_write_latency_ms: 4,
            operations_queued: 1,
            operations_succeeded: 4,
            operations_failed: 2,
            snapshot_signal_generation: 5,
            snapshot_builds: 8,
            snapshot_build_time_us_total: 120,
            snapshot_build_time_us_max: 40,
            snapshot_serializations: 6,
            snapshot_serialization_bytes: 4096,
            snapshot_serialization_time_us_total: 75,
            snapshot_wait_timeouts: 12,
        };
        let response = Response::with_health(health.clone());
        assert!(response.ok);
        assert_eq!(response.health, Some(health));
    }

    #[test]
    fn settings_profile_names_reject_path_traversal_and_unsafe_characters() {
        assert!(Settings::validate_profile_name("amber-gold").is_ok());
        assert!(Settings::validate_profile_name("work_2026").is_ok());
        assert!(Settings::validate_profile_name("../settings").is_err());
        assert!(Settings::validate_profile_name("name/child").is_err());
        assert!(Settings::validate_profile_name("").is_err());
        assert!(Settings::validate_profile_name(&"x".repeat(49)).is_err());
    }

    #[test]
    fn settings_profile_requests_round_trip() {
        for request in [
            Request::UndoSettings,
            Request::ResetSettings,
            Request::ExportSettingsProfile {
                name: "amber-gold".into(),
            },
            Request::ImportSettingsProfile {
                name: "work_2026".into(),
            },
        ] {
            let encoded = serde_json::to_string(&request).unwrap();
            let decoded: Request = serde_json::from_str(&encoded).unwrap();
            assert_eq!(decoded, request);
        }
    }

    #[test]
    fn old_workspace_snapshots_default_missing_monitor_fields() {
        let workspace: WorkspaceInfo =
            serde_json::from_str(r#"{"id":1,"name":"1","active":true,"windows":0}"#).unwrap();
        assert_eq!(workspace.monitor, "");
    }

    #[test]
    fn old_window_snapshots_default_missing_monitor_fields() {
        let window: WindowInfo = serde_json::from_str(r#"{"id":42,"workspace":1}"#).unwrap();
        assert_eq!(window.id, 42);
        assert_eq!(window.monitor, "");
        assert!(!window.urgent);
    }

    #[test]
    fn monitor_workspace_defaults_for_older_snapshots() {
        let monitor: MonitorInfo = serde_json::from_str(
            r#"{"name":"DP-1","x":0,"y":0,"width":1920,"height":1080,"focused":true}"#,
        )
        .unwrap();
        assert_eq!(monitor.active_workspace, 1);
    }

    #[test]
    fn application_catalog_requests_round_trip_and_validate_bounds() {
        for request in [
            Request::ListApplications { offset: 0 },
            Request::SearchApplications {
                query: "browser".into(),
                offset: 7,
            },
            Request::LaunchApplication {
                desktop_file_id: "org.example.Editor.desktop".into(),
            },
            Request::ListProcesses,
        ] {
            let envelope = RequestEnvelope {
                protocol_version: IPC_PROTOCOL_VERSION,
                request_id: 812,
                request,
            };
            envelope.validate().unwrap();
            let encoded = serde_json::to_string(&envelope).unwrap();
            let decoded: RequestEnvelope = serde_json::from_str(&encoded).unwrap();
            assert_eq!(decoded, envelope);
        }
        let oversized = RequestEnvelope {
            protocol_version: IPC_PROTOCOL_VERSION,
            request_id: 813,
            request: Request::SearchApplications {
                query: "x".repeat(257),
                offset: 0,
            },
        };
        assert!(oversized.validate().is_err());
        let invalid_id = RequestEnvelope {
            protocol_version: IPC_PROTOCOL_VERSION,
            request_id: 814,
            request: Request::LaunchApplication {
                desktop_file_id: "../escape.desktop".into(),
            },
        };
        assert!(invalid_id.validate().is_err());
    }

    #[test]
    fn application_pages_fit_a_frame_and_cover_the_catalog() {
        let all: Vec<_> = (0..900)
            .map(|n| applications::ApplicationSummary {
                desktop_file_id: format!("app-{n}.desktop"),
                name: format!("Application {n}"),
                generic_name: None,
                comment: Some("\u{e9}".repeat(if n == 5 { 100_000 } else { 120 })),
                icon: None,
                categories: vec!["Utility".into()],
            })
            .collect();
        let mut offset = 0;
        let mut ids = Vec::new();
        loop {
            let page = Response::application_page(all.clone(), offset);
            assert!(serde_json::to_vec(&page).unwrap().len() < 65_536);
            ids.extend(
                page.applications
                    .unwrap()
                    .into_iter()
                    .map(|a| a.desktop_file_id),
            );
            match page.next_offset {
                Some(next) => {
                    assert!(next > offset);
                    offset = next;
                }
                None => break,
            }
        }
        assert_eq!(
            ids,
            all.iter()
                .map(|a| a.desktop_file_id.clone())
                .collect::<Vec<_>>()
        );
    }

    #[test]
    fn application_requests_without_offset_still_parse() {
        let request: Request = serde_json::from_str(r#"{"command":"list_applications"}"#).unwrap();
        assert_eq!(request, Request::ListApplications { offset: 0 });
    }

    #[test]
    fn subscribe_request_round_trips() {
        let envelope = RequestEnvelope {
            protocol_version: IPC_PROTOCOL_VERSION,
            request_id: 77,
            request: Request::Subscribe,
        };
        envelope.validate().unwrap();
        let encoded = serde_json::to_string(&envelope).unwrap();
        let decoded: RequestEnvelope = serde_json::from_str(&encoded).unwrap();
        assert_eq!(decoded, envelope);
    }

    #[test]
    fn monitor_workspace_switch_request_round_trips() {
        let request = Request::SwitchWorkspaceOnMonitor {
            monitor: "HDMI-1".into(),
            id: 3,
        };
        let encoded = serde_json::to_string(&request).unwrap();
        let decoded: Request = serde_json::from_str(&encoded).unwrap();
        assert!(
            matches!(decoded, Request::SwitchWorkspaceOnMonitor { monitor, id: 3 } if monitor == "HDMI-1")
        );
    }

    #[test]
    fn monitor_targeted_window_move_request_round_trips() {
        let request = Request::MoveWindowToMonitor {
            id: 42,
            monitor: "DP-2".into(),
            workspace: 3,
        };
        let encoded = serde_json::to_string(&request).unwrap();
        let decoded: Request = serde_json::from_str(&encoded).unwrap();
        assert!(matches!(
            decoded,
            Request::MoveWindowToMonitor { id: 42, monitor, workspace: 3 } if monitor == "DP-2"
        ));
    }

    #[test]
    fn defaults_are_safe_for_kepler_baseline() {
        let settings = Settings::default();
        assert_eq!(settings.workspace.count, 9);
        assert_eq!(settings.appearance.theme, "amber-gold");
        assert_eq!(settings.animation.workspace_duration_ms, 280);
        assert!(settings.validate().is_ok());
    }

    #[test]
    fn settings_round_trip_toml() {
        let settings = Settings::default();
        let encoded = toml::to_string(&settings).unwrap();
        let decoded: Settings = toml::from_str(&encoded).unwrap();
        assert_eq!(decoded, settings);
    }

    #[test]
    fn old_partial_settings_receive_defaults() {
        let decoded: Settings = toml::from_str("[workspace]\ncount = 5\n").unwrap();
        assert_eq!(decoded.workspace.count, 5);
        assert_eq!(decoded.appearance.theme, "amber-gold");
        assert!(decoded.validate().is_ok());
    }

    #[test]
    fn missing_settings_file_returns_first_run_defaults() {
        let path = std::env::temp_dir().join(format!(
            "mrx-settings-missing-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        assert_eq!(
            Settings::load_from_path(&path).unwrap(),
            Settings::default()
        );
    }

    #[test]
    fn malformed_settings_are_rejected_without_rewriting_the_file() {
        let dir = std::env::temp_dir().join(format!(
            "mrx-settings-invalid-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("settings.toml");
        let original = b"[workspace\ncount = 0\n";
        fs::write(&path, original).unwrap();

        let error = Settings::load_from_path(&path).unwrap_err();
        assert!(error.to_string().contains("failed to parse settings file"));
        assert_eq!(fs::read(&path).unwrap(), original);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn semantically_invalid_settings_are_rejected() {
        let dir = std::env::temp_dir().join(format!(
            "mrx-settings-invalid-values-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("settings.toml");
        fs::write(&path, "[workspace]\ncount = 0\n").unwrap();
        let error = Settings::load_from_path(&path).unwrap_err();
        assert!(error.to_string().contains("contains invalid values"));
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn invalid_values_are_rejected() {
        let mut settings = Settings::default();
        settings.workspace.count = 0;
        assert!(settings.validate().is_err());
        settings = Settings::default();
        settings.appearance.accent = "not-a-color".into();
        assert!(settings.validate().is_err());
    }
}

#[cfg(test)]
mod wallpaper_tests {
    use super::*;

    #[test]
    fn wallpaper_accepts_builtins_and_absolute_paths_only() {
        let mut settings = Settings::default();
        for value in ["manga-dark", "manga-light", "none", "/home/user/wall.png"] {
            settings.appearance.wallpaper = value.into();
            assert!(settings.validate().is_ok(), "{value}");
        }
        for value in ["", "wall.png", "https://example.invalid/wall.png"] {
            settings.appearance.wallpaper = value.into();
            assert!(settings.validate().is_err(), "{value}");
        }
    }
}

#[cfg(test)]
mod limit_tests {
    use super::*;

    #[test]
    fn long_workspace_names_are_cut_on_load() {
        let path = std::env::temp_dir().join(format!("mrx-names-{}.toml", std::process::id()));
        let long = "é".repeat(9_000);
        fs::write(&path, format!("[workspace]\nnames = [\"{long}\"]\n")).unwrap();
        let loaded = Settings::load_from_path(&path);
        fs::remove_file(&path).unwrap();
        assert_eq!(
            loaded.unwrap().workspace.names[0].chars().count(),
            MAX_WORKSPACE_NAME_CHARS
        );
    }

    #[test]
    fn huge_gaps_and_borders_are_refused_on_set_and_clamped_on_load() {
        let mut settings = Settings::default();
        settings.appearance.gaps = 4_000_000_000;
        assert!(settings.validate().is_err());
        settings.appearance.gaps = 8;
        settings.appearance.border_width = 5_000;
        assert!(settings.validate().is_err());

        let path = std::env::temp_dir().join(format!("mrx-limits-{}.toml", std::process::id()));
        fs::write(
            &path,
            "[appearance]\ngaps = 4000000000\nborder_width = 5000\n",
        )
        .unwrap();
        let loaded = Settings::load_from_path(&path);
        fs::remove_file(&path).unwrap();
        let loaded = loaded.unwrap();
        assert_eq!(loaded.appearance.gaps, MAX_GAPS);
        assert_eq!(loaded.appearance.border_width, MAX_BORDER_WIDTH);
    }
}
