use anyhow::{Context, Result};
mod compositor;
mod fx;
mod input;
mod notifications;
mod shortcuts;
mod stats;
mod wait;
use mrx_core::{
    HealthReport, MonitorInfo, OperationError, OperationResult, OperationStatus, Request,
    RequestEnvelope, Response, Settings, Snapshot, WindowInfo, WorkspaceInfo, IPC_PROTOCOL_VERSION,
};
use std::{
    collections::BTreeMap,
    ffi::OsString,
    io::{BufRead, BufReader, Read, Write},
    os::unix::{
        fs::{FileTypeExt, PermissionsExt},
        net::{UnixListener, UnixStream},
    },
    path::PathBuf,
    process::{Child, Command},
    sync::{
        atomic::{AtomicUsize, Ordering},
        mpsc, Arc, Mutex,
    },
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use tracing::{debug, info, warn};
use x11rb::{
    connection::{Connection, RequestConnection},
    properties::{WmHints, WmSizeHints},
    protocol::{
        randr::{self, ConnectionExt as RandrConnectionExt, NotifyMask},
        xproto::{
            self, AtomEnum, ChangeWindowAttributesAux, ConfigureWindowAux,
            ConnectionExt as XprotoConnectionExt, EventMask, GrabMode, InputFocus, ModMask, Window,
        },
        Event,
    },
    rust_connection::RustConnection,
    wrapper::ConnectionExt as WrapperConnectionExt,
    CURRENT_TIME,
};

#[derive(Default)]
struct State {
    active: u32,
    clients: BTreeMap<u32, WindowInfo>,
    client_order: Vec<u32>,
    settings: Settings,
    monitors: Vec<MonitorInfo>,
    size_hints: BTreeMap<u32, WmSizeHints>,
    /// Tile order override: dragging a tile onto another swaps their slots.
    slots: BTreeMap<u32, u64>,
    /// Dwindle's split tree per (monitor, workspace). `arrange` only has `&State`, so this is
    /// interior-mutable: the tree is brought in line with the open windows each time.
    bsp: std::cell::RefCell<BTreeMap<(String, u32), mrx_core::layout::Bsp>>,
    /// The window that had focus when the newest window was mapped; the new tile halves it.
    bsp_hint: std::cell::Cell<Option<u32>>,
    /// Opening order for tiles. Starts above any window id, so windows already open when the
    /// WM started (ordered by id) stay before the ones opened later.
    next_slot: u64,
    restore_geometry: BTreeMap<u32, (mrx_core::layout::Rect, bool)>,
    active_by_monitor: BTreeMap<String, u32>,
    focused_monitor: String,
    docks: BTreeMap<u32, DockStrut>,
    root_width: u32,
    root_height: u32,
    operations: BTreeMap<u64, OperationResult>,
    next_operation_id: u64,
    processes: BTreeMap<u32, mrx_core::ProcessInfo>,
    process_children: BTreeMap<u32, Child>,
    settings_history: Vec<Settings>,
    started_at: Option<Instant>,
    active_subscriptions: usize,
    subscription_events_sent: u64,
    subscription_bytes_sent: u64,
    subscription_disconnects: u64,
    subscription_slow_clients_dropped: u64,
    subscription_write_timeouts: u64,
    subscription_max_write_latency_ms: u64,
    snapshot_sequence: u64,
    notifications: Arc<Mutex<mrx_core::notifications::NotificationStore>>,
    shell_request: Option<mrx_core::ShellRequest>,
    compositor: Option<compositor::Handle>,
}
#[derive(Clone, Copy)]
struct WorkspaceAtoms {
    current: u32,
    wm_state: u32,
    net_wm_state: u32,
    net_wm_state_hidden: u32,
    net_active_window: u32,
}

#[derive(Debug)]
enum Action {
    Switch(u32),
    SwitchMonitor(String, u32),
    Relative(i32),
    Focus(u32),
    Close(u32),
    Move(u32, u32),
    MoveMonitor(u32, String, u32),
    Set(String, serde_json::Value),
    Reload,
    UndoSettings,
    ResetSettings,
    ExportProfile(String),
    ImportProfile(String),
    FocusStep(i32),
    ToggleFloating(u32),
    CycleLayout,
    LaunchApplication {
        desktop_file_id: String,
        name: String,
        argv: Vec<OsString>,
    },
    Shutdown,
    Operation(u64, Box<Action>),
}
// Runs systemctl as the session user; logind and polkit decide whether it is allowed.
// MRX_SYSTEMCTL exists for tests.
fn power(action: mrx_core::PowerAction) -> Response {
    let program = std::env::var_os("MRX_SYSTEMCTL").unwrap_or_else(|| "systemctl".into());
    match Command::new(program).arg(action.verb()).spawn() {
        Ok(mut child) => {
            std::thread::spawn(move || match child.wait() {
                Ok(status) if !status.success() => {
                    warn!(action=action.verb(),%status,"power request was refused")
                }
                Err(error) => warn!(%error,"could not wait for the power request"),
                _ => {}
            });
            Response::ok("power request sent")
        }
        Err(error) => Response::err_code(
            "power_failed",
            format!("could not run systemctl: {error}"),
            false,
        ),
    }
}

// The screen locker is MRX's own `mrx-lock`; MRX_LOCK_COMMAND replaces it.
// MRX_LOCK_COMMAND overrides the default. It is run directly, without a shell.
fn lock_program() -> Option<PathBuf> {
    if let Some(path) = std::env::var_os("MRX_LOCK_COMMAND") {
        return (!path.is_empty()).then(|| PathBuf::from(path));
    }
    // MRX's own full-screen locker, found on PATH.
    Some(PathBuf::from("mrx-lock"))
}

// `mrx-lock` keeps this marker file while the screen is locked and removes it
// only after the password is accepted.
fn lock_marker_exists() -> bool {
    std::env::var_os("XDG_RUNTIME_DIR")
        .map(|dir| PathBuf::from(dir).join("mrx").join("locked").exists())
        .unwrap_or(false)
}

// A locker started by someone else (xss-lock on idle) is not our child, so the
// pid it recorded is the only way to know it is still alive. Starting another one
// every half second would spawn and kill a client on the grabbed display.
const BAR_SHADOW_PX: u32 = 6;

/// A Super+mouse move or resize in progress.
struct PointerDrag {
    window: u32,
    button: u8,
    tiled: bool,
    start_x: i16,
    start_y: i16,
    origin: (i16, i16, u16, u16),
    ratio: f32,
    /// Dwindle: the window's split tree as it was when the drag began, and which tree it is.
    bsp_before: Option<((String, u32), mrx_core::layout::Bsp)>,
}

fn locker_process_alive() -> bool {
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

fn should_restart_locker(marker_present: bool, since_last_start: Duration) -> bool {
    marker_present && since_last_start >= Duration::from_millis(500)
}

fn clear_lock_marker() {
    if let Some(dir) = std::env::var_os("XDG_RUNTIME_DIR") {
        let _ = std::fs::remove_file(PathBuf::from(dir).join("mrx").join("locked"));
    }
}

/// Short name of an X event, for the slow-event log.
fn event_kind(event: &Event) -> &'static str {
    match event {
        Event::MapRequest(_) => "MapRequest",
        Event::ConfigureRequest(_) => "ConfigureRequest",
        Event::KeyPress(_) => "KeyPress",
        Event::UnmapNotify(_) => "UnmapNotify",
        Event::DestroyNotify(_) => "DestroyNotify",
        Event::PropertyNotify(_) => "PropertyNotify",
        Event::EnterNotify(_) => "EnterNotify",
        Event::RandrNotify(_) | Event::RandrScreenChangeNotify(_) => "Randr",
        _ => "other",
    }
}

fn lock_screen(running: &mut Option<Child>) {
    if locker_process_alive() {
        return;
    }
    if let Some(child) = running {
        if matches!(child.try_wait(), Ok(None)) {
            return;
        }
    }
    let Some(program) = lock_program() else {
        warn!("screen locking is disabled: MRX_LOCK_COMMAND is empty or HOME is unset");
        return;
    };
    match Command::new(&program).spawn() {
        Ok(child) => *running = Some(child),
        Err(error) => warn!(program=%program.display(),%error,"could not start the screen locker"),
    }
}

// X key grabs match modifiers exactly, so Num Lock and Caps Lock need their own grabs.
/// Plain Space is grabbed only while the pointer is inside the open right rail.
/// Returns whether the grab is now active.
fn rearm_rail(
    conn: &RustConnection,
    root: Window,
    keymap: &input::Keymap,
    rail: Window,
    inside: bool,
    armed: bool,
) -> bool {
    let open = inside
        && conn
            .get_geometry(rail)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
            .is_some_and(|geometry| geometry.width > 40);
    if open && !armed {
        for code in keymap.space_codes() {
            grab_key_with(conn, root, ModMask::from(0u16), *code);
        }
    } else if !open && armed {
        for code in keymap.space_codes() {
            let _ = conn.ungrab_key(*code, root, ModMask::ANY);
        }
    }
    open
}

fn grab_key_with(conn: &RustConnection, root: Window, modifiers: ModMask, key: u8) {
    for locks in [
        ModMask::from(0u16),
        ModMask::LOCK,
        ModMask::M2,
        ModMask::LOCK | ModMask::M2,
    ] {
        let _ = conn.grab_key(
            false,
            root,
            modifiers | locks,
            key,
            GrabMode::ASYNC,
            GrabMode::ASYNC,
        );
    }
}

fn request_shell(state: &Arc<Mutex<State>>, action: &str) {
    let mut s = state.lock().unwrap();
    let serial = s.shell_request.as_ref().map_or(1, |r| r.serial + 1);
    let monitor = focused_monitor_name(&s);
    s.shell_request = Some(mrx_core::ShellRequest {
        serial,
        action: action.into(),
        monitor,
    });
}

fn runtime_dir() -> PathBuf {
    std::env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(format!(
                "/tmp/mrx-{}",
                std::env::var("USER").unwrap_or_else(|_| "user".into())
            ))
        })
}

/// Queue an asynchronous WM operation and return its stable operation ID.
/// Results are retained in a bounded history for polling by IPC clients.
fn enqueue_operation(
    state: &Arc<Mutex<State>>,
    tx: &mpsc::Sender<Action>,
    kind: &str,
    action: Action,
) -> Response {
    let queued = {
        let mut state = state.lock().unwrap();
        let id = state.next_operation_id.max(1);
        state.next_operation_id = id.wrapping_add(1).max(1);
        let result = OperationResult {
            id,
            kind: kind.into(),
            status: OperationStatus::Queued,
            message: "operation queued".into(),
            error: None,
        };
        state.operations.insert(id, result.clone());
        while state.operations.len() > 128 {
            if let Some(oldest) = state.operations.keys().next().copied() {
                state.operations.remove(&oldest);
            } else {
                break;
            }
        }
        result
    };
    let sent = tx.send(Action::Operation(queued.id, Box::new(action)));
    wait::wake();
    if sent.is_err() {
        let error = OperationError {
            code: "event_loop_unavailable".into(),
            message: "WM event loop is unavailable".into(),
            retryable: true,
        };
        let mut state = state.lock().unwrap();
        if let Some(result) = state.operations.get_mut(&queued.id) {
            result.status = OperationStatus::Failed;
            result.message = error.message.clone();
            result.error = Some(error);
        }
    }
    let result = state
        .lock()
        .unwrap()
        .operations
        .get(&queued.id)
        .cloned()
        .unwrap_or(queued);
    Response::with_operation(result)
}

/// Keep a bounded in-memory undo history; never grow with every setting edit.
fn push_settings_history(state: &mut State, settings: Settings) {
    const MAX_SETTINGS_HISTORY: usize = 20;
    state.settings_history.push(settings);
    if state.settings_history.len() > MAX_SETTINGS_HISTORY {
        let excess = state.settings_history.len() - MAX_SETTINGS_HISTORY;
        state.settings_history.drain(0..excess);
    }
}

fn finish_operation(state: &mut State, id: u64, error: Option<OperationError>) {
    if let Some(operation) = state.operations.get_mut(&id) {
        if let Some(error) = error {
            operation.status = OperationStatus::Failed;
            operation.message = error.message.clone();
            operation.error = Some(error);
        } else {
            operation.status = OperationStatus::Succeeded;
            operation.message = "operation completed".into();
            operation.error = None;
        }
    }
}

fn active_workspace_for(s: &State, monitor: &str) -> u32 {
    s.active_by_monitor
        .get(monitor)
        .copied()
        .unwrap_or(1)
        .clamp(1, s.settings.workspace.count as u32)
}

fn focused_monitor_name(s: &State) -> String {
    if s.monitors.iter().any(|m| m.name == s.focused_monitor) {
        return s.focused_monitor.clone();
    }
    s.monitors
        .iter()
        .find(|m| m.focused)
        .or_else(|| s.monitors.first())
        .map(|m| m.name.clone())
        .unwrap_or_default()
}

fn set_focused_monitor(s: &mut State, name: &str) {
    if !s.monitors.iter().any(|m| m.name == name) {
        return;
    }
    s.focused_monitor = name.to_owned();
    for monitor in &mut s.monitors {
        monitor.focused = monitor.name == name;
    }
    s.active = active_workspace_for(s, name);
}

fn snapshot(s: &State) -> Snapshot {
    let focused = focused_monitor_name(s);
    let active = active_workspace_for(s, &focused);
    let mut workspaces = Vec::new();
    for monitor in &s.monitors {
        let monitor_active = active_workspace_for(s, &monitor.name);
        for id in 1..=s.settings.workspace.count as u32 {
            workspaces.push(WorkspaceInfo {
                id,
                monitor: monitor.name.clone(),
                name: s
                    .settings
                    .workspace
                    .names
                    .get((id - 1) as usize)
                    .cloned()
                    .unwrap_or_else(|| id.to_string()),
                active: id == monitor_active,
                windows: s
                    .clients
                    .values()
                    .filter(|w| w.workspace == id && w.monitor == monitor.name && !w.dock)
                    .count(),
            });
        }
    }
    let mut monitors = s.monitors.clone();
    for monitor in &mut monitors {
        monitor.active_workspace = active_workspace_for(s, &monitor.name);
        monitor.focused = monitor.name == focused;
    }
    Snapshot {
        sequence: None,
        protocol_version: mrx_core::IPC_PROTOCOL_VERSION,
        compositor: "mrx-x11".into(),
        active_workspace: active,
        workspaces,
        windows: s.clients.values().cloned().collect(),
        settings: s.settings.clone(),
        monitors,
        notifications: s.notifications.lock().unwrap().list(),
        shell_request: s.shell_request.clone(),
    }
}
fn monitor_for_geometry(
    monitors: &[MonitorInfo],
    x: i32,
    y: i32,
    width: u32,
    height: u32,
) -> String {
    let center_x = x + (width / 2) as i32;
    let center_y = y + (height / 2) as i32;
    monitors
        .iter()
        .find(|m| {
            center_x >= m.x
                && center_x < m.x + m.width as i32
                && center_y >= m.y
                && center_y < m.y + m.height as i32
        })
        .or_else(|| monitors.iter().find(|m| m.focused))
        .or_else(|| monitors.first())
        .map(|m| m.name.clone())
        .unwrap_or_default()
}

struct SubscriptionGuard {
    state: Arc<Mutex<State>>,
}
impl Drop for SubscriptionGuard {
    fn drop(&mut self) {
        let mut state = self.state.lock().unwrap();
        state.active_subscriptions = state.active_subscriptions.saturating_sub(1);
        state.subscription_disconnects = state.subscription_disconnects.saturating_add(1);
    }
}

fn record_subscription_write(
    state: &mut State,
    bytes: usize,
    elapsed: Duration,
    error: Option<std::io::ErrorKind>,
) {
    let latency = elapsed.as_millis().min(u64::MAX as u128) as u64;
    state.subscription_max_write_latency_ms = state.subscription_max_write_latency_ms.max(latency);
    match error {
        None => {
            state.subscription_events_sent = state.subscription_events_sent.saturating_add(1);
            state.subscription_bytes_sent =
                state.subscription_bytes_sent.saturating_add(bytes as u64);
        }
        Some(kind) => {
            if matches!(
                kind,
                std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock
            ) {
                state.subscription_write_timeouts =
                    state.subscription_write_timeouts.saturating_add(1);
                state.subscription_slow_clients_dropped =
                    state.subscription_slow_clients_dropped.saturating_add(1);
            }
        }
    }
}

fn stream_ipc_snapshots(
    mut stream: UnixStream,
    state: &Arc<Mutex<State>>,
    request_id: u64,
) -> Result<()> {
    // A subscription owns one bounded IPC worker. Slow readers are disconnected
    // on write timeout; event sequence numbers make coalescing/gaps observable.
    stream.set_write_timeout(Some(Duration::from_secs(2)))?;

    // Confirm subscription establishment before streaming the first snapshot.
    // Both the Qt client and mrxctl correlate this acknowledgement by request ID.
    let mut acknowledgement = Response::ok("subscription started");
    acknowledgement.request_id = Some(request_id);
    let mut acknowledgement_frame = serde_json::to_vec(&acknowledgement)?;
    acknowledgement_frame.push(b'\n');
    stream.write_all(&acknowledgement_frame)?;
    stream.flush()?;

    let _subscription = {
        let mut state_guard = state.lock().unwrap();
        state_guard.active_subscriptions = state_guard.active_subscriptions.saturating_add(1);
        SubscriptionGuard {
            state: Arc::clone(state),
        }
    };
    let mut probe = stream.try_clone()?;
    probe.set_read_timeout(Some(Duration::from_millis(100)))?;
    let mut previous = String::new();
    loop {
        let (current, encoded, sequence) = {
            let mut state = state.lock().unwrap();
            let current = snapshot(&state);
            let encoded = serde_json::to_string(&current)?;
            if encoded == previous {
                (None, encoded, None)
            } else {
                state.snapshot_sequence = state.snapshot_sequence.saturating_add(1);
                (Some(current), encoded, Some(state.snapshot_sequence))
            }
        };
        if let (Some(current), Some(sequence)) = (current, sequence) {
            let mut event = Response::ok("snapshot event");
            event.request_id = Some(request_id);
            event.snapshot = Some(current);
            event.sequence = Some(sequence);
            let mut frame = serde_json::to_vec(&event)?;
            frame.push(b'\n');
            let started = Instant::now();
            let result = stream.write_all(&frame).and_then(|_| stream.flush());
            let elapsed = started.elapsed();
            let error = result.as_ref().err().map(|error| error.kind());
            record_subscription_write(&mut state.lock().unwrap(), frame.len(), elapsed, error);
            if let Err(error) = result {
                return Err(error.into());
            }
            previous = encoded;
        }

        // Probe for disconnects even when no state changes occur.
        let mut incoming = [0u8; 1];
        match probe.read(&mut incoming) {
            Ok(0) => return Ok(()),
            Ok(_) => anyhow::bail!("unexpected client data on snapshot subscription"),
            // A signal (such as a child exiting) interrupts the read; that is not a disconnect.
            Err(error)
                if matches!(
                    error.kind(),
                    std::io::ErrorKind::WouldBlock
                        | std::io::ErrorKind::TimedOut
                        | std::io::ErrorKind::Interrupted
                ) => {}
            Err(error) => return Err(error.into()),
        }
    }
}

fn handle_ipc_connection(
    mut stream: UnixStream,
    state: &Arc<Mutex<State>>,
    tx: &mpsc::Sender<Action>,
    active_clients: &Arc<AtomicUsize>,
) -> Result<()> {
    stream.set_read_timeout(Some(Duration::from_secs(2)))?;
    stream.set_write_timeout(Some(Duration::from_secs(2)))?;

    let mut line = String::new();
    let mut reader = BufReader::new(stream.try_clone()?);
    let bytes = reader.by_ref().take(65_537).read_line(&mut line)?;
    if bytes == 0 {
        anyhow::bail!("empty IPC request");
    }
    if bytes > 65_536 || !line.ends_with('\n') {
        anyhow::bail!("IPC request exceeds 64 KiB or is not newline-terminated");
    }

    let request: Result<RequestEnvelope, _> = serde_json::from_str(&line);
    if let Ok(envelope) = request.as_ref() {
        if envelope.validate().is_ok() && matches!(&envelope.request, Request::Subscribe) {
            return stream_ipc_snapshots(stream, state, envelope.request_id);
        }
    }
    let response = match request {
        Err(error) => Response::err_code(
            "invalid_request",
            format!("invalid request envelope: {error}"),
            false,
        ),
        Ok(envelope) => {
            let request_id = envelope.request_id;
            let mut response = if let Err(error) = envelope.validate() {
                Response::err_code("unsupported_protocol_version", error.to_string(), false)
            } else {
                match envelope.request {
                    Request::Ping => Response::ok("pong"),
                    Request::GetOperation { id } => {
                        match state.lock().unwrap().operations.get(&id).cloned() {
                            Some(operation) => Response::with_operation(operation),
                            None => Response::err_code(
                                "operation_not_found",
                                format!("operation {id} was not found or has expired"),
                                false,
                            ),
                        }
                    }
                    Request::UndoSettings => {
                        enqueue_operation(state, tx, "undo_settings", Action::UndoSettings)
                    }
                    Request::ResetSettings => {
                        enqueue_operation(state, tx, "reset_settings", Action::ResetSettings)
                    }
                    Request::ExportSettingsProfile { name } => enqueue_operation(
                        state,
                        tx,
                        "export_settings_profile",
                        Action::ExportProfile(name),
                    ),
                    Request::ImportSettingsProfile { name } => enqueue_operation(
                        state,
                        tx,
                        "import_settings_profile",
                        Action::ImportProfile(name),
                    ),
                    Request::Health => {
                        let state = state.lock().unwrap();
                        let operations_queued = state
                            .operations
                            .values()
                            .filter(|op| op.status == OperationStatus::Queued)
                            .count();
                        let operations_succeeded = state
                            .operations
                            .values()
                            .filter(|op| op.status == OperationStatus::Succeeded)
                            .count();
                        let operations_failed = state
                            .operations
                            .values()
                            .filter(|op| op.status == OperationStatus::Failed)
                            .count();
                        Response::with_health(HealthReport {
                            pid: std::process::id(),
                            uptime_ms: state
                                .started_at
                                .map(|started| {
                                    started.elapsed().as_millis().min(u64::MAX as u128) as u64
                                })
                                .unwrap_or(0),
                            managed_windows: state.clients.len(),
                            monitor_count: state.monitors.len(),
                            active_ipc_clients: active_clients.load(Ordering::Relaxed),
                            active_subscriptions: state.active_subscriptions,
                            subscription_events_sent: state.subscription_events_sent,
                            subscription_bytes_sent: state.subscription_bytes_sent,
                            subscription_disconnects: state.subscription_disconnects,
                            subscription_slow_clients_dropped: state
                                .subscription_slow_clients_dropped,
                            subscription_write_timeouts: state.subscription_write_timeouts,
                            subscription_max_write_latency_ms: state
                                .subscription_max_write_latency_ms,
                            operations_queued,
                            operations_succeeded,
                            operations_failed,
                        })
                    }
                    Request::Shutdown => enqueue_operation(state, tx, "shutdown", Action::Shutdown),
                    Request::ListApplications { offset } => {
                        let catalog = mrx_core::applications::discover_applications();
                        Response::application_page(
                            catalog.entries.iter().map(|entry| entry.summary()),
                            offset,
                        )
                    }
                    Request::SearchApplications { query, offset } => {
                        let catalog = mrx_core::applications::discover_applications();
                        let matches = catalog
                            .entries
                            .iter()
                            .filter(|entry| entry.matches_query(&query))
                            .map(|entry| entry.summary());
                        Response::application_page(matches, offset)
                    }
                    Request::LaunchApplication { desktop_file_id } => {
                        let catalog = mrx_core::applications::discover_applications();
                        match catalog.entries.into_iter().find(|entry| entry.desktop_file_id == desktop_file_id) {
                            None => Response::err_code(
                                "application_not_found",
                                format!("application '{desktop_file_id}' is not available"),
                                false,
                            ),
                            Some(entry) if entry.terminal => Response::err_code(
                                "terminal_application_unsupported",
                                "this application requires a terminal emulator, which is not configured yet",
                                false,
                            ),
                            Some(entry) if entry.dbus_activatable => Response::err_code(
                                "dbus_activation_unsupported",
                                "this application requires D-Bus activation, which is not implemented yet",
                                false,
                            ),
                            Some(entry) => {
                                let context = mrx_core::desktop_exec::ExecContext {
                                    application_name: &entry.name,
                                    icon: entry.icon.as_deref(),
                                    desktop_file: &entry.desktop_file,
                                    files: &[],
                                    urls: &[],
                                };
                                match mrx_core::desktop_exec::expand_exec(&entry.exec, &context) {
                                    Ok(argv) => enqueue_operation(
                                        state,
                                        tx,
                                        "launch_application",
                                        Action::LaunchApplication {
                                            desktop_file_id: entry.desktop_file_id,
                                            name: entry.name,
                                            argv,
                                        },
                                    ),
                                    Err(error) => Response::err_code(
                                        "invalid_desktop_exec",
                                        error.to_string(),
                                        false,
                                    ),
                                }
                            }
                        }
                    }
                    Request::ListProcesses => {
                        let state = state.lock().unwrap();
                        Response::with_processes(state.processes.values().cloned().collect())
                    }
                    Request::Snapshot => {
                        let mut response = Response::ok("snapshot");
                        response.snapshot = Some(snapshot(&state.lock().unwrap()));
                        response
                    }
                    Request::Subscribe => Response::ok("subscription started"),
                    Request::ReloadSettings => {
                        enqueue_operation(state, tx, "reload_settings", Action::Reload)
                    }
                    Request::SetSetting { key, value } => {
                        enqueue_operation(state, tx, "set_setting", Action::Set(key, value))
                    }
                    Request::SwitchWorkspace { id } => {
                        enqueue_operation(state, tx, "switch_workspace", Action::Switch(id))
                    }
                    Request::SwitchWorkspaceOnMonitor { monitor, id } => enqueue_operation(
                        state,
                        tx,
                        "switch_monitor_workspace",
                        Action::SwitchMonitor(monitor, id),
                    ),
                    Request::SwitchRelative { direction } => {
                        if direction != "next" && direction != "previous" {
                            Response::err_code(
                                "invalid_direction",
                                "direction must be 'next' or 'previous'",
                                false,
                            )
                        } else {
                            let delta = if direction == "next" { 1 } else { -1 };
                            enqueue_operation(state, tx, "switch_relative", Action::Relative(delta))
                        }
                    }
                    Request::FocusWindow { id } => {
                        enqueue_operation(state, tx, "focus_window", Action::Focus(id))
                    }
                    Request::Power { action } => power(action),
                    Request::SystemStatus => match serde_json::to_value(mrx_core::system::status())
                    {
                        Ok(value) => {
                            let mut response = Response::ok("system status");
                            response.data = Some(BTreeMap::from([("system".to_string(), value)]));
                            response
                        }
                        Err(error) => {
                            Response::err_code("system_status_failed", error.to_string(), false)
                        }
                    },
                    Request::Control { control, value } => {
                        match mrx_core::system::apply(control, value) {
                            Ok(()) => Response::ok("control applied"),
                            Err(error) => Response::err_code("control_failed", error, false),
                        }
                    }
                    Request::DismissNotification { id } => {
                        let store = Arc::clone(&state.lock().unwrap().notifications);
                        let closed = store
                            .lock()
                            .unwrap()
                            .close(id, mrx_core::notifications::CLOSED_DISMISSED);
                        if closed {
                            Response::ok("notification dismissed")
                        } else {
                            Response::err_code(
                                "unknown_notification",
                                "no such notification",
                                false,
                            )
                        }
                    }
                    Request::InvokeNotificationAction { id, key } => {
                        let store = Arc::clone(&state.lock().unwrap().notifications);
                        let ok = store.lock().unwrap().invoke(id, &key);
                        if ok {
                            Response::ok("notification action sent")
                        } else {
                            Response::err_code("unknown_notification", "no such action", false)
                        }
                    }
                    Request::CloseWindow { id } => {
                        enqueue_operation(state, tx, "close_window", Action::Close(id))
                    }
                    Request::MoveWindow { id, workspace } => {
                        enqueue_operation(state, tx, "move_window", Action::Move(id, workspace))
                    }
                    Request::MoveWindowToMonitor {
                        id,
                        monitor,
                        workspace,
                    } => enqueue_operation(
                        state,
                        tx,
                        "move_window_to_monitor",
                        Action::MoveMonitor(id, monitor, workspace),
                    ),
                }
            };
            response.protocol_version = IPC_PROTOCOL_VERSION;
            response.request_id = Some(request_id);
            response
        }
    };

    writeln!(stream, "{}", serde_json::to_string(&response)?)?;
    Ok(())
}

fn serve_ipc(state: Arc<Mutex<State>>, tx: mpsc::Sender<Action>) -> Result<()> {
    let dir = runtime_dir();
    std::fs::create_dir_all(&dir)?;
    // Only chmod the private fallback directory; never change the caller's
    // existing XDG_RUNTIME_DIR permissions.
    if std::env::var_os("XDG_RUNTIME_DIR").is_none() {
        std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700))?;
    }

    let path = dir.join("mrx.sock");
    match std::fs::symlink_metadata(&path) {
        Ok(metadata) if metadata.file_type().is_socket() => std::fs::remove_file(&path)?,
        Ok(_) => anyhow::bail!(
            "refusing to replace non-socket IPC path: {}",
            path.display()
        ),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(error.into()),
    }

    let listener = UnixListener::bind(&path)?;
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
    info!(socket = %path.display(), "IPC listening");

    // Bound concurrent clients while keeping slow IPC clients from blocking
    // unrelated requests. The cap prevents unbounded local thread creation.
    const MAX_IPC_CLIENTS: usize = 32;
    let active_clients = Arc::new(AtomicUsize::new(0));
    for incoming in listener.incoming() {
        match incoming {
            Ok(stream) => {
                let mut current = active_clients.load(Ordering::Relaxed);
                loop {
                    if current >= MAX_IPC_CLIENTS {
                        warn!("IPC client limit reached; rejecting connection");
                        drop(stream);
                        break;
                    }
                    match active_clients.compare_exchange_weak(
                        current,
                        current + 1,
                        Ordering::AcqRel,
                        Ordering::Relaxed,
                    ) {
                        Ok(_) => {
                            let client_state = Arc::clone(&state);
                            let client_tx = tx.clone();
                            let client_count = Arc::clone(&active_clients);
                            let spawn = thread::Builder::new().name("mrx-ipc-client".into()).spawn(
                                move || {
                                    if let Err(error) = handle_ipc_connection(
                                        stream,
                                        &client_state,
                                        &client_tx,
                                        &client_count,
                                    ) {
                                        warn!(error = %error, "IPC client request failed");
                                    }
                                    client_count.fetch_sub(1, Ordering::AcqRel);
                                },
                            );
                            if let Err(error) = spawn {
                                active_clients.fetch_sub(1, Ordering::AcqRel);
                                warn!(error = %error, "failed to start IPC worker");
                            }
                            break;
                        }
                        Err(observed) => current = observed,
                    }
                }
            }
            Err(error) => warn!(error = %error, "IPC accept failed"),
        }
    }
    Ok(())
}
fn intern(conn: &RustConnection, name: &str) -> Result<u32> {
    Ok(conn.intern_atom(false, name.as_bytes())?.reply()?.atom)
}

/// Query RandR 1.5 monitor objects. Fall back to the X screen geometry when
/// RandR is unavailable or the server does not expose monitor objects.
fn include_randr_monitor_object(automatic: bool, has_explicit_monitors: bool) -> bool {
    // RandR servers may expose an automatic root/output fallback alongside
    // user-defined monitor objects. Once explicit monitor objects exist, they
    // define the layout and the overlapping automatic fallback must be ignored.
    !has_explicit_monitors || !automatic
}

fn discard_synthetic_screen_monitor(monitors: &mut Vec<MonitorInfo>) {
    // Some RandR servers expose the root framebuffer as a synthetic
    // "screen" monitor alongside explicitly configured output monitors.
    // Drop that overlapping fallback once real monitor objects are present.
    if monitors.iter().any(|monitor| monitor.name != "screen") {
        monitors.retain(|monitor| monitor.name != "screen");
    }
}

fn discover_monitors(
    conn: &RustConnection,
    root: Window,
    width: u16,
    height: u16,
) -> Vec<MonitorInfo> {
    let mut monitors = Vec::new();
    // RandR 1.5 exposes monitor objects independently from physical outputs.
    // Probe the server version first: some X servers advertise the extension
    // but do not implement GetMonitors (notably minimal/virtual servers).
    let randr_available = conn
        .extension_information(randr::X11_EXTENSION_NAME)
        .ok()
        .flatten()
        .is_some();
    let randr_version = if randr_available {
        conn.randr_query_version(1, 5)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
    } else {
        None
    };
    let supports_monitor_objects = randr_version
        .as_ref()
        .is_some_and(|version| (version.major_version, version.minor_version) >= (1, 5));
    if supports_monitor_objects {
        match conn.randr_get_monitors(root, false) {
            Ok(cookie) => match cookie.reply() {
                Ok(reply) => {
                    let has_explicit_monitors =
                        reply.monitors.iter().any(|monitor| !monitor.automatic);
                    for monitor in reply.monitors {
                        if !include_randr_monitor_object(monitor.automatic, has_explicit_monitors) {
                            continue;
                        }
                        if monitor.width == 0 || monitor.height == 0 {
                            continue;
                        }
                        let name = conn
                            .get_atom_name(monitor.name)
                            .ok()
                            .and_then(|cookie| cookie.reply().ok())
                            .map(|atom| String::from_utf8_lossy(&atom.name).into_owned())
                            .unwrap_or_else(|| format!("monitor-{}", monitor.name));
                        monitors.push(MonitorInfo {
                            name,
                            x: monitor.x as i32,
                            y: monitor.y as i32,
                            width: monitor.width as u32,
                            height: monitor.height as u32,
                            focused: monitor.primary,
                            active_workspace: 1,
                        });
                    }
                }
                Err(error) => {
                    warn!(%error, "RandR GetMonitors reply failed; using active CRTC outputs")
                }
            },
            Err(error) => {
                warn!(%error, "RandR GetMonitors request failed; using active CRTC outputs")
            }
        }
    }

    discard_synthetic_screen_monitor(&mut monitors);

    // Compatibility fallback: construct monitor rectangles from active CRTCs.
    // This still supports legacy RandR 1.2 servers and Xvfb configurations
    // where a root-screen has several attached output regions.
    if monitors.is_empty() && randr_available {
        if let Ok(resources_cookie) = conn.randr_get_screen_resources_current(root) {
            if let Ok(resources) = resources_cookie.reply() {
                let mut crtcs = Vec::new();
                for crtc_id in resources.crtcs {
                    let Ok(info_cookie) =
                        conn.randr_get_crtc_info(crtc_id, resources.config_timestamp)
                    else {
                        continue;
                    };
                    let Ok(info) = info_cookie.reply() else {
                        continue;
                    };
                    if info.mode == 0 || info.width == 0 || info.height == 0 {
                        continue;
                    }
                    let names = info
                        .outputs
                        .iter()
                        .filter_map(|output_id| {
                            conn.randr_get_output_info(*output_id, resources.config_timestamp)
                                .ok()
                                .and_then(|cookie| cookie.reply().ok())
                                .map(|output| String::from_utf8_lossy(&output.name).into_owned())
                        })
                        .filter(|name| !name.is_empty())
                        .collect::<Vec<_>>();
                    let name = if names.is_empty() {
                        format!("CRTC-{crtc_id}")
                    } else {
                        names.join("+")
                    };
                    crtcs.push(MonitorInfo {
                        name,
                        x: info.x as i32,
                        y: info.y as i32,
                        width: info.width as u32,
                        height: info.height as u32,
                        focused: false,
                        active_workspace: 1,
                    });
                }
                crtcs.sort_by(|a, b| (a.x, a.y, &a.name).cmp(&(b.x, b.y, &b.name)));
                monitors = crtcs;
            }
        }
    }
    if monitors.is_empty() {
        monitors.push(MonitorInfo {
            name: "screen-0".into(),
            x: 0,
            y: 0,
            width: width as u32,
            height: height as u32,
            focused: true,
            active_workspace: 1,
        });
    } else if !monitors.iter().any(|monitor| monitor.focused) {
        monitors[0].focused = true;
    }
    monitors
}

/// Request a polite ICCCM close. Only force-kill clients that do not advertise
/// WM_DELETE_WINDOW; clients that support it must be allowed to save/confirm.
fn request_close(
    conn: &RustConnection,
    window: Window,
    wm_protocols: u32,
    wm_delete: u32,
) -> Result<()> {
    let reply = conn
        .get_property(false, window, wm_protocols, AtomEnum::ATOM, 0, 64)?
        .reply()?;
    let supports_delete = reply
        .value32()
        .map(|mut atoms| atoms.any(|atom| atom == wm_delete))
        .unwrap_or(false);
    info!(window, supports_delete, "processing ICCCM close request");
    if supports_delete {
        let event = xproto::ClientMessageEvent::new(
            32,
            window,
            wm_protocols,
            [wm_delete, CURRENT_TIME, 0, 0, 0],
        );
        conn.send_event(false, window, EventMask::NO_EVENT, event)?;
    } else {
        conn.kill_client(window)?;
    }
    Ok(())
}

/// Read WM_PROTOCOLS once and test whether a client implements a protocol.
fn read_size_hints(conn: &RustConnection, window: Window) -> Option<WmSizeHints> {
    WmSizeHints::get_normal_hints(conn, window)
        .ok()
        .and_then(|cookie| cookie.reply().ok())
        .flatten()
}

fn has_fixed_size(hints: Option<&WmSizeHints>) -> bool {
    hints
        .and_then(|h| h.min_size.zip(h.max_size))
        .is_some_and(|(min, max)| min == max && min.0 > 0 && min.1 > 0)
}

/// Fit one axis to ICCCM min/max/base/increment constraints without
/// introducing zero-sized client geometry.
fn fit_size_axis(
    available: u32,
    minimum: Option<i32>,
    maximum: Option<i32>,
    base: Option<i32>,
    increment: Option<i32>,
) -> u32 {
    let min = minimum.filter(|v| *v > 0).unwrap_or(1) as u32;
    let max = maximum
        .filter(|v| *v > 0)
        .map(|v| (v as u32).max(min))
        .unwrap_or(u32::MAX);
    let target = available.max(min).min(max);
    let step = increment.filter(|v| *v > 0).unwrap_or(1) as u32;
    let origin = base.filter(|v| *v >= 0).unwrap_or(min as i32) as u32;
    let quantized = if target >= origin {
        origin.saturating_add(((target - origin) / step).saturating_mul(step))
    } else {
        origin
    };
    quantized.clamp(min, max)
}

/// Apply ICCCM min/max/base/increment and aspect hints to a tiled cell.
/// The resulting client is centered in the original cell after constraints.
fn constrain_rect(
    rect: mrx_core::layout::Rect,
    hints: Option<&WmSizeHints>,
) -> mrx_core::layout::Rect {
    let Some(hints) = hints else {
        return rect;
    };
    // A tile always wins over a client's minimum size. Firefox and other toolkit windows ask for
    // 400-500 px minimums; honouring them in a small tile made the client spill over its
    // neighbours (the "windows overlap when many are open" bug). The client is told its tile
    // size and clips or scrolls its own content.
    let min = hints.min_size.unwrap_or((1, 1));
    let min = (
        min.0.min(rect.width.min(i32::MAX as u32) as i32),
        min.1.min(rect.height.min(i32::MAX as u32) as i32),
    );
    let max = hints.max_size.unwrap_or((0, 0));
    let base = hints.base_size.unwrap_or(min);
    let increment = hints.size_increment.unwrap_or((1, 1));
    let min_w = min.0.max(1) as u32;
    let min_h = min.1.max(1) as u32;
    let mut width = fit_size_axis(
        rect.width,
        Some(min.0),
        (max.0 > 0).then_some(max.0),
        Some(base.0),
        Some(increment.0),
    );
    let mut height = fit_size_axis(
        rect.height,
        Some(min.1),
        (max.1 > 0).then_some(max.1),
        Some(base.1),
        Some(increment.1),
    );

    if let Some((minimum_aspect, maximum_aspect)) = hints.aspect {
        if minimum_aspect.numerator > 0
            && minimum_aspect.denominator > 0
            && (width as i64) * (minimum_aspect.denominator as i64)
                < (height as i64) * (minimum_aspect.numerator as i64)
        {
            let candidate = ((width as i64) * (minimum_aspect.denominator as i64)
                / (minimum_aspect.numerator as i64))
                .max(1) as u32;
            if candidate >= min_h {
                height = candidate.min(height);
            } else {
                let candidate = ((height as i64) * (minimum_aspect.numerator as i64)
                    + minimum_aspect.denominator as i64
                    - 1)
                    / minimum_aspect.denominator as i64;
                width = width.max(candidate as u32);
            }
        }
        if maximum_aspect.numerator > 0
            && maximum_aspect.denominator > 0
            && (width as i64) * (maximum_aspect.denominator as i64)
                > (height as i64) * (maximum_aspect.numerator as i64)
        {
            let candidate = ((height as i64) * (maximum_aspect.numerator as i64)
                / (maximum_aspect.denominator as i64))
                .max(1) as u32;
            if candidate >= min_w {
                width = candidate.min(width);
            } else {
                let candidate = ((width as i64) * (maximum_aspect.denominator as i64)
                    + maximum_aspect.numerator as i64
                    - 1)
                    / maximum_aspect.numerator as i64;
                height = height.max(candidate as u32);
            }
        }
    }

    // Whatever the hints said, never leave the cell.
    width = width.min(rect.width.max(1));
    height = height.min(rect.height.max(1));
    let dx = (rect.width as i64 - width as i64) / 2;
    let dy = (rect.height as i64 - height as i64) / 2;
    let x = (rect.x as i64 + dx).clamp(i32::MIN as i64, i32::MAX as i64) as i32;
    let y = (rect.y as i64 + dy).clamp(i32::MIN as i64, i32::MAX as i64) as i32;
    mrx_core::layout::Rect {
        x,
        y,
        width,
        height,
    }
}

/// Compute an EWMH maximize rectangle from the pre-maximize geometry. Each
/// axis is independent so horizontal-only and vertical-only requests restore
/// the untouched axis exactly.
fn maximized_rect(
    original: mrx_core::layout::Rect,
    workarea: mrx_core::layout::Rect,
    horizontal: bool,
    vertical: bool,
) -> mrx_core::layout::Rect {
    mrx_core::layout::Rect {
        x: if horizontal { workarea.x } else { original.x },
        y: if vertical { workarea.y } else { original.y },
        width: if horizontal {
            workarea.width
        } else {
            original.width
        },
        height: if vertical {
            workarea.height
        } else {
            original.height
        },
    }
}

/// The window class from WM_CLASS ("instance\0class\0"). The class is used
/// to find the application's icon; the instance is the fallback.
/// Windows of these classes always float, centred at a comfortable size: the Super+B system
/// monitor behaves like a utility window instead of taking a tile.
/// Image viewers float too: a tile would resize every photo to a sliver or a strip.
const FLOATING_CLASSES: &[&str] = &[
    "mrx-btop",
    "mrx-mirror",
    "gthumb",
    "eog",
    "ristretto",
    "viewnior",
    "feh",
    "imv",
    "gwenview",
    "nomacs",
    "org.gnome.loupe",
    "loupe",
    "shotwell-viewer",
    "sxiv",
    "nsxiv",
];
/// The phone mirror (scrcpy started by MRX Connect). It keeps its own phone-shaped size and is
/// placed beside MRX Connect. scrcpy builds that ignore the window class still set this title.
const MIRROR_CLASS: &str = "mrx-mirror";
const MIRROR_TITLE_PREFIX: &str = "MRX Mirror - ";

fn is_floating_class(class: &str) -> bool {
    FLOATING_CLASSES
        .iter()
        .any(|c| c.eq_ignore_ascii_case(class))
}

/// Windows that float for a reason their X properties do not show (their class, a shell
/// window, or the user's float toggle). Later property changes must not tile them again.
static FORCED_FLOAT: std::sync::Mutex<std::collections::BTreeSet<u32>> =
    std::sync::Mutex::new(std::collections::BTreeSet::new());

fn force_float(window: u32, on: bool) {
    let mut set = FORCED_FLOAT.lock().unwrap();
    if on {
        set.insert(window);
    } else {
        set.remove(&window);
    }
}

fn float_forced(window: u32) -> bool {
    FORCED_FLOAT.lock().unwrap().contains(&window)
}

/// 58% x 64% of the work area, centred: a compact floating window.
fn centered_float_rect(area: mrx_core::layout::Rect) -> mrx_core::layout::Rect {
    let width = (area.width as u64 * 58 / 100).max(480) as u32;
    let height = (area.height as u64 * 64 / 100).max(320) as u32;
    let width = width.min(area.width.max(1));
    let height = height.min(area.height.max(1));
    mrx_core::layout::Rect {
        x: area.x + ((area.width - width) / 2) as i32,
        y: area.y + ((area.height - height) / 2) as i32,
        width,
        height,
    }
}

/// A window of its own size, centred in the work area (dialogs and pop-up windows).
fn centered_rect_of(
    area: mrx_core::layout::Rect,
    width: u32,
    height: u32,
) -> mrx_core::layout::Rect {
    let width = width.min(area.width.max(1));
    let height = height.min(area.height.max(1));
    mrx_core::layout::Rect {
        x: area.x + ((area.width - width) / 2) as i32,
        y: area.y + ((area.height - height) / 2) as i32,
        width,
        height,
    }
}

fn is_mirror(class: &str, title: &str) -> bool {
    class.eq_ignore_ascii_case(MIRROR_CLASS) || title.starts_with(MIRROR_TITLE_PREFIX)
}

fn is_mirror_window(conn: &RustConnection, window: Window) -> bool {
    let read = |property: u32, kind: u32| -> Option<String> {
        let reply = conn
            .get_property(false, window, property, kind, 0, 256)
            .ok()?
            .reply()
            .ok()?;
        (!reply.value.is_empty()).then(|| String::from_utf8_lossy(&reply.value).into_owned())
    };
    let atom = |name: &[u8]| Some(conn.intern_atom(false, name).ok()?.reply().ok()?.atom);
    let title = atom(b"_NET_WM_NAME")
        .zip(atom(b"UTF8_STRING"))
        .and_then(|(name, utf8)| read(name, utf8))
        .or_else(|| read(AtomEnum::WM_NAME.into(), AtomEnum::STRING.into()))
        .unwrap_or_default();
    is_mirror(&read_wm_class(conn, window), &title)
}

/// Where the mirror opens: at its own size (shrunk, keeping its shape, when taller or wider
/// than 95% of the work area) and, when MRX Connect is on screen, right beside it. The second
/// value is where MRX Connect has to move so that the two sit side by side.
fn mirror_placement(
    area: mrx_core::layout::Rect,
    width: u32,
    height: u32,
    beside: Option<mrx_core::layout::Rect>,
    gap: u32,
) -> (mrx_core::layout::Rect, Option<mrx_core::layout::Rect>) {
    let (mut w, mut h) = (u64::from(width.max(1)), u64::from(height.max(1)));
    let max_h = (u64::from(area.height) * 95 / 100).max(1);
    let max_w = (u64::from(area.width) * 95 / 100).max(1);
    if h > max_h {
        w = (w * max_h / h).max(1);
        h = max_h;
    }
    if w > max_w {
        h = (h * max_w / w).max(1);
        w = max_w;
    }
    let mut mirror = centered_rect_of(area, w as u32, h as u32);
    let Some(mut other) = beside else {
        return (mirror, None);
    };
    let right = area.x + area.width as i32 - gap as i32;
    let pair = other.width.saturating_add(gap).saturating_add(mirror.width);
    if pair.saturating_add(gap * 2) <= area.width {
        other.x = area.x + ((area.width - pair) / 2) as i32;
        mirror.x = other.x + (other.width + gap) as i32;
        (mirror, Some(other))
    } else {
        // Not enough room for both: MRX Connect goes to the left edge, the mirror to the right.
        other.x = area.x + gap as i32;
        mirror.x = right - mirror.width as i32;
        (mirror, Some(other))
    }
}

/// A size change asked for by the mirror itself (the phone rotated) keeps its centre. Its
/// position requests are ignored: the window manager has already placed it.
fn mirror_resized(
    area: mrx_core::layout::Rect,
    old: mrx_core::layout::Rect,
    width: u32,
    height: u32,
) -> mrx_core::layout::Rect {
    let (mut new, _) = mirror_placement(area, width, height, None, 0);
    let centre_x = old.x + old.width as i32 / 2;
    let centre_y = old.y + old.height as i32 / 2;
    let max_x = (area.x + area.width as i32 - new.width as i32).max(area.x);
    let max_y = (area.y + area.height as i32 - new.height as i32).max(area.y);
    new.x = (centre_x - new.width as i32 / 2).clamp(area.x, max_x);
    new.y = (centre_y - new.height as i32 / 2).clamp(area.y, max_y);
    new
}

fn read_wm_class(conn: &RustConnection, window: Window) -> String {
    let Ok(cookie) = conn.get_property(false, window, AtomEnum::WM_CLASS, AtomEnum::STRING, 0, 256)
    else {
        return String::new();
    };
    match cookie.reply() {
        Ok(reply) => parse_wm_class(&reply.value),
        Err(_) => String::new(),
    }
}

/// True when either the instance or the class half of WM_CLASS is a floating class, so
/// toolkits that only set one of the two (kitty --name/--class) still float.
static PENDING_FLOAT: std::sync::Mutex<Option<Instant>> = std::sync::Mutex::new(None);

/// A floating app was just started by a toggle key (Super+B): for a few seconds the terminal that
/// maps next floats too, even when the terminal did not honour --class (single-instance kitty).
fn expect_floating_window() {
    *PENDING_FLOAT.lock().unwrap() = Some(Instant::now());
}

fn float_expected_for(class_parts: &[String]) -> bool {
    let pending = *PENDING_FLOAT.lock().unwrap();
    pending.is_some_and(|at| at.elapsed() < Duration::from_secs(4))
        && class_parts
            .iter()
            .any(|part| part.eq_ignore_ascii_case("kitty"))
}

fn wm_class_floats(conn: &RustConnection, window: Window) -> bool {
    let Ok(cookie) = conn.get_property(false, window, AtomEnum::WM_CLASS, AtomEnum::STRING, 0, 256)
    else {
        return false;
    };
    match cookie.reply() {
        Ok(reply) => {
            let parts: Vec<String> = reply
                .value
                .split(|byte| *byte == 0)
                .map(|part| String::from_utf8_lossy(part).into_owned())
                .collect();
            parts.iter().any(|part| is_floating_class(part)) || float_expected_for(&parts)
        }
        Err(_) => false,
    }
}

/// Either half of WM_CLASS equals `name`.
fn has_class(conn: &RustConnection, window: Window, name: &str) -> bool {
    conn.get_property(false, window, AtomEnum::WM_CLASS, AtomEnum::STRING, 0, 256)
        .ok()
        .and_then(|cookie| cookie.reply().ok())
        .is_some_and(|reply| {
            reply
                .value
                .split(|byte| *byte == 0)
                .any(|part| part.eq_ignore_ascii_case(name.as_bytes()))
        })
}

fn parse_wm_class(raw: &[u8]) -> String {
    let mut parts = raw
        .split(|byte| *byte == 0)
        .map(|part| String::from_utf8_lossy(part).into_owned());
    let instance = parts.next().unwrap_or_default();
    let class = parts.next().unwrap_or_default();
    if class.is_empty() {
        instance
    } else {
        class
    }
}

/// Ask for every button press on a client, so a click anywhere in it can
/// focus and raise it. The press is replayed to the client afterwards.
fn grab_client_buttons(conn: &RustConnection, window: Window) {
    let _ = conn.grab_button(
        false,
        window,
        EventMask::BUTTON_PRESS,
        GrabMode::SYNC,
        GrabMode::ASYNC,
        x11rb::NONE,
        x11rb::NONE,
        xproto::ButtonIndex::ANY,
        ModMask::ANY,
    );
}

/// Give a client the keyboard focus and record it as the active window.
/// With `raise` it also moves to the top of its stacking layer.
#[allow(clippy::too_many_arguments)]
fn activate_client(
    conn: &RustConnection,
    root: Window,
    s: &mut State,
    target: u32,
    wm_protocols: u32,
    wm_take_focus: u32,
    net_active_window: u32,
    raise: bool,
) -> Result<()> {
    let monitor = s
        .clients
        .get(&target)
        .map(|window| window.monitor.clone())
        .context("window is not managed")?;
    focus_client(conn, target, wm_protocols, wm_take_focus)?;
    set_focused_monitor(s, &monitor);
    for window in s.clients.values_mut() {
        window.focused = window.id == target;
    }
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        net_active_window,
        AtomEnum::WINDOW,
        &[target],
    )?;
    if raise {
        s.client_order.retain(|id| *id != target);
        s.client_order.push(target);
        restack_managed_clients(conn, s);
    }
    Ok(())
}

fn focused_client_id(state: &State) -> Option<u32> {
    state
        .clients
        .values()
        .find(|window| window.focused && !window.dock && !window.minimized)
        .map(|window| window.id)
}

/// The workspace `delta` steps from the focused monitor's active one.
fn workspace_step_target(state: &State, delta: i32) -> u32 {
    let monitor = focused_monitor_name(state);
    let active = active_workspace_for(state, &monitor) as i32;
    let max = state.settings.workspace.count.max(1) as i32;
    let next = active + delta;
    if state.settings.workspace.wrap {
        (next - 1).rem_euclid(max) as u32 + 1
    } else {
        next.clamp(1, max) as u32
    }
}

/// Tell a client its real geometry when a request to change it was refused.
fn send_configure_notify(conn: &RustConnection, window: Window) {
    let Ok(cookie) = conn.get_geometry(window) else {
        return;
    };
    let Ok(geometry) = cookie.reply() else { return };
    let event = xproto::ConfigureNotifyEvent {
        response_type: xproto::CONFIGURE_NOTIFY_EVENT,
        sequence: 0,
        event: window,
        window,
        above_sibling: x11rb::NONE,
        x: geometry.x,
        y: geometry.y,
        width: geometry.width,
        height: geometry.height,
        border_width: geometry.border_width,
        override_redirect: false,
    };
    let _ = conn.send_event(false, window, EventMask::STRUCTURE_NOTIFY, event);
}

fn read_urgent_hint(conn: &RustConnection, window: Window) -> bool {
    WmHints::get(conn, window)
        .ok()
        .and_then(|cookie| cookie.reply().ok())
        .flatten()
        .is_some_and(|hints| hints.urgent)
}

fn supports_protocol(
    conn: &RustConnection,
    window: Window,
    wm_protocols: u32,
    protocol: u32,
) -> Result<bool> {
    let reply = conn
        .get_property(false, window, wm_protocols, AtomEnum::ATOM, 0, 64)?
        .reply()?;
    Ok(reply
        .value32()
        .map(|atoms| atoms.into_iter().any(|atom| atom == protocol))
        .unwrap_or(false))
}

/// Apply the ICCCM input model. Clients with InputHint=false may still request
/// focus through WM_TAKE_FOCUS; never send both mechanisms blindly.
fn focus_client(
    conn: &RustConnection,
    window: Window,
    wm_protocols: u32,
    wm_take_focus: u32,
) -> Result<()> {
    let hints = WmHints::get(conn, window)?.reply()?.unwrap_or_default();
    if hints.input.unwrap_or(true) {
        conn.set_input_focus(InputFocus::POINTER_ROOT, window, CURRENT_TIME)?;
    }
    if supports_protocol(conn, window, wm_protocols, wm_take_focus)? {
        let event = xproto::ClientMessageEvent::new(
            32,
            window,
            wm_protocols,
            [wm_take_focus, CURRENT_TIME, 0, 0, 0],
        );
        conn.send_event(false, window, EventMask::NO_EVENT, event)?;
    }
    Ok(())
}

/// Choose the most recently managed visible modal first, then the most recent
/// ordinary client on the focused monitor/workspace.
fn preferred_focus_client(state: &State) -> Option<u32> {
    let monitor = focused_monitor_name(state);
    let active = active_workspace_for(state, &monitor);
    let eligible = |id: &u32| {
        state.clients.get(id).is_some_and(|w| {
            !w.dock && !w.minimized && w.monitor == monitor && w.workspace == active
        })
    };
    state
        .client_order
        .iter()
        .rev()
        .find(|id| eligible(id) && state.clients.get(id).is_some_and(|w| w.modal))
        .copied()
        .or_else(|| {
            state
                .client_order
                .iter()
                .rev()
                .find(|id| eligible(id))
                .copied()
        })
}

/// Redirect a focus request to the deepest visible modal descendant of the
/// requested client. The bounded walk also protects against malformed cycles.
fn modal_focus_target(state: &State, requested: u32) -> u32 {
    let mut target = requested;
    for _ in 0..16 {
        let Some(parent) = state.clients.get(&target) else {
            break;
        };
        let next = state
            .client_order
            .iter()
            .rev()
            .find(|id| {
                state.clients.get(id).is_some_and(|w| {
                    w.modal
                        && !w.minimized
                        && !w.dock
                        && w.transient_for == target
                        && w.monitor == parent.monitor
                        && w.workspace == parent.workspace
                })
            })
            .copied();
        match next {
            Some(child) if child != target => target = child,
            _ => break,
        }
    }
    target
}

/// Resolve a pointer-enter focus request while respecting the configured
/// policy, workspace visibility, dock exclusion and modal descendants.
static LAST_LAYOUT_MS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

fn now_ms() -> u64 {
    static START: std::sync::OnceLock<std::time::Instant> = std::sync::OnceLock::new();
    START
        .get_or_init(std::time::Instant::now)
        .elapsed()
        .as_millis() as u64
        + 1_000
}

fn layout_age_ms() -> u64 {
    now_ms().saturating_sub(LAST_LAYOUT_MS.load(std::sync::atomic::Ordering::Relaxed))
}

fn pointer_focus_target(state: &State, requested: u32) -> Option<u32> {
    if !state.settings.window.focus_follows_pointer {
        return None;
    }
    // Windows slide and re-tile under a pointer that is not moving; those crossings are not
    // the user choosing a window, and following them makes focus (and repaints) jump around.
    if layout_age_ms() < 250 {
        return None;
    }
    let target = modal_focus_target(state, requested);
    let window = state.clients.get(&target)?;
    // A shell popup (control centre, calendar...) closes when it loses focus, so ordinary
    // windows never take focus from the pointer while one is on screen.
    let popup_open = state
        .clients
        .values()
        .any(|w| w.above && w.title.starts_with("MRX ") && w.title.contains("Popup"));
    if popup_open && !window.above {
        return None;
    }
    if window.dock
        || window.minimized
        || window.workspace != active_workspace_for(state, &window.monitor)
    {
        return None;
    }
    Some(target)
}

/// Restore focus to the most recently managed client on the active workspace.
fn focus_most_recent(
    conn: &RustConnection,
    root: Window,
    state: &mut State,
    wm_protocols: u32,
    wm_take_focus: u32,
    net_active_window: u32,
) {
    let candidate = preferred_focus_client(state);
    for window in state.clients.values_mut() {
        window.focused = Some(window.id) == candidate;
    }
    if let Some(id) = candidate {
        if let Err(error) = focus_client(conn, id, wm_protocols, wm_take_focus) {
            warn!(window = id, %error, "failed to restore client focus");
        }
        let _ = conn.change_property32(
            xproto::PropMode::REPLACE,
            root,
            net_active_window,
            AtomEnum::WINDOW,
            &[id],
        );
    } else {
        let _ = conn.delete_property(root, net_active_window);
    }
}

/// Set the ICCCM WM_STATE property (Withdrawn=0, Normal=1, Iconic=3).
fn set_wm_state(conn: &RustConnection, window: Window, wm_state: u32, state: u32) -> Result<()> {
    conn.change_property32(
        xproto::PropMode::REPLACE,
        window,
        wm_state,
        wm_state,
        &[state, 0],
    )?;
    Ok(())
}

/// Add or remove one atom from an EWMH state property without disturbing
/// other state atoms owned by clients or the window manager.
fn set_atom_state(
    conn: &RustConnection,
    window: Window,
    property: u32,
    atom: u32,
    enabled: bool,
) -> Result<()> {
    let reply = conn
        .get_property(false, window, property, AtomEnum::ATOM, 0, 64)?
        .reply()?;
    let mut atoms: Vec<u32> = reply
        .value32()
        .map(|values| values.collect())
        .unwrap_or_default();
    atoms.retain(|value| *value != atom);
    if enabled {
        atoms.push(atom);
    }
    if atoms.is_empty() {
        conn.delete_property(window, property)?;
    } else {
        conn.change_property32(
            xproto::PropMode::REPLACE,
            window,
            property,
            AtomEnum::ATOM,
            &atoms,
        )?;
    }
    Ok(())
}

/// Read an existing EWMH atom-list property. Missing or malformed properties
/// are treated as an empty list; the client remains manageable.
fn read_atom_list(conn: &RustConnection, window: Window, property: u32) -> Vec<u32> {
    conn.get_property(false, window, property, AtomEnum::ATOM, 0, 64)
        .ok()
        .and_then(|cookie| cookie.reply().ok())
        .and_then(|reply| reply.value32().map(|values| values.collect()))
        .unwrap_or_default()
}

/// Read the first CARDINAL from an ICCCM/EWMH property when its type matches.
fn read_cardinal(
    conn: &RustConnection,
    window: Window,
    property: u32,
    property_type: u32,
) -> Option<u32> {
    conn.get_property(false, window, property, property_type, 0, 1)
        .ok()?
        .reply()
        .ok()?
        .value32()?
        .next()
}

/// Publish EWMH client lists with their required ordering semantics.
/// `_NET_CLIENT_LIST` follows initial map order; `_NET_CLIENT_LIST_STACKING`
/// follows the X server's bottom-to-top child stacking order.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
struct DockStrut {
    left: u32,
    right: u32,
    top: u32,
    bottom: u32,
    left_start_y: u32,
    left_end_y: u32,
    right_start_y: u32,
    right_end_y: u32,
    top_start_x: u32,
    top_end_x: u32,
    bottom_start_x: u32,
    bottom_end_x: u32,
}

fn read_dock_strut(
    conn: &RustConnection,
    window: Window,
    partial_atom: u32,
    legacy_atom: u32,
) -> Option<DockStrut> {
    let partial = conn
        .get_property(false, window, partial_atom, AtomEnum::CARDINAL, 0, 12)
        .ok()?
        .reply()
        .ok()?;
    if let Some(values) = partial.value32() {
        let v: Vec<u32> = values.collect();
        if v.len() >= 12 {
            return Some(DockStrut {
                left: v[0],
                right: v[1],
                top: v[2],
                bottom: v[3],
                left_start_y: v[4],
                left_end_y: v[5],
                right_start_y: v[6],
                right_end_y: v[7],
                top_start_x: v[8],
                top_end_x: v[9],
                bottom_start_x: v[10],
                bottom_end_x: v[11],
            });
        }
    }
    let legacy = conn
        .get_property(false, window, legacy_atom, AtomEnum::CARDINAL, 0, 4)
        .ok()?
        .reply()
        .ok()?;
    let v: Vec<u32> = legacy.value32()?.collect();
    if v.len() < 4 {
        return None;
    }
    Some(DockStrut {
        left: v[0],
        right: v[1],
        top: v[2],
        bottom: v[3],
        ..Default::default()
    })
}

fn dock_strut_intersects_monitor(strut: &DockStrut, monitor: &MonitorInfo) -> bool {
    let mx0 = monitor.x.max(0) as u32;
    let my0 = monitor.y.max(0) as u32;
    let mx1 = mx0.saturating_add(monitor.width);
    let my1 = my0.saturating_add(monitor.height);
    let x_intersects = |start: u32, end: u32| end == 0 || (start < mx1 && end >= mx0);
    let y_intersects = |start: u32, end: u32| end == 0 || (start < my1 && end >= my0);
    (strut.left > 0 && y_intersects(strut.left_start_y, strut.left_end_y))
        || (strut.right > 0 && y_intersects(strut.right_start_y, strut.right_end_y))
        || (strut.top > 0 && x_intersects(strut.top_start_x, strut.top_end_x))
        || (strut.bottom > 0 && x_intersects(strut.bottom_start_x, strut.bottom_end_x))
}

fn monitor_workarea(
    monitor: &MonitorInfo,
    docks: &BTreeMap<u32, DockStrut>,
    root_width: u32,
    root_height: u32,
) -> mrx_core::layout::Rect {
    let mx0 = monitor.x.max(0) as u32;
    let my0 = monitor.y.max(0) as u32;
    let mx1 = mx0.saturating_add(monitor.width);
    let my1 = my0.saturating_add(monitor.height);
    let mut left = 0u32;
    let mut right = 0u32;
    let mut top = 0u32;
    let mut bottom = 0u32;
    for strut in docks
        .values()
        .filter(|s| dock_strut_intersects_monitor(s, monitor))
    {
        left = left.max(strut.left.saturating_sub(mx0).min(monitor.width));
        let right_edge = root_width.saturating_sub(strut.right);
        if right_edge < mx1 {
            right = right.max(mx1.saturating_sub(right_edge.max(mx0)));
        }
        top = top.max(strut.top.saturating_sub(my0).min(monitor.height));
        let bottom_edge = root_height.saturating_sub(strut.bottom);
        if bottom_edge < my1 {
            bottom = bottom.max(my1.saturating_sub(bottom_edge.max(my0)));
        }
    }
    left = left.min(monitor.width.saturating_sub(1));
    right = right.min(monitor.width.saturating_sub(left).saturating_sub(1));
    top = top.min(monitor.height.saturating_sub(1));
    bottom = bottom.min(monitor.height.saturating_sub(top).saturating_sub(1));
    mrx_core::layout::Rect {
        x: monitor.x.saturating_add(left as i32),
        y: monitor.y.saturating_add(top as i32),
        width: monitor
            .width
            .saturating_sub(left)
            .saturating_sub(right)
            .max(1),
        height: monitor
            .height
            .saturating_sub(top)
            .saturating_sub(bottom)
            .max(1),
    }
}

fn publish_workarea(
    conn: &RustConnection,
    root: Window,
    workarea_atom: u32,
    state: &State,
) -> Result<()> {
    let root_monitor = MonitorInfo {
        name: "root-workarea".into(),
        x: 0,
        y: 0,
        width: state.root_width,
        height: state.root_height,
        focused: true,
        active_workspace: 1,
    };
    let area = monitor_workarea(
        &root_monitor,
        &state.docks,
        state.root_width,
        state.root_height,
    );
    let values: Vec<u32> = (0..state.settings.workspace.count)
        .flat_map(|_| {
            [
                area.x.max(0) as u32,
                area.y.max(0) as u32,
                area.width,
                area.height,
            ]
        })
        .collect();
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        workarea_atom,
        AtomEnum::CARDINAL,
        &values,
    )?;
    Ok(())
}

fn publish_client_lists(
    conn: &RustConnection,
    root: Window,
    client_list: u32,
    client_list_stacking: u32,
    state: &State,
) -> Result<()> {
    let mapped_order: Vec<u32> = state
        .client_order
        .iter()
        .copied()
        .filter(|id| state.clients.contains_key(id))
        .collect();
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        client_list,
        AtomEnum::WINDOW,
        &mapped_order,
    )?;

    let tree = conn.query_tree(root)?.reply()?;
    let stacking: Vec<u32> = tree
        .children
        .into_iter()
        .filter(|id| state.clients.contains_key(id))
        .collect();
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        client_list_stacking,
        AtomEnum::WINDOW,
        &stacking,
    )?;
    Ok(())
}

/// Return a valid non-self ICCCM transient parent, if one is advertised.
fn read_transient_for(conn: &RustConnection, window: Window) -> Option<Window> {
    conn.get_property(
        false,
        window,
        AtomEnum::WM_TRANSIENT_FOR,
        AtomEnum::WINDOW,
        0,
        1,
    )
    .ok()?
    .reply()
    .ok()?
    .value32()?
    .next()
    .filter(|parent| *parent != window)
}

fn has_window_type(
    conn: &RustConnection,
    window: Window,
    window_type_atom: u32,
    wanted: u32,
) -> bool {
    conn.get_property(false, window, window_type_atom, AtomEnum::ATOM, 0, 16)
        .ok()
        .and_then(|cookie| cookie.reply().ok())
        .and_then(|reply| {
            reply
                .value32()
                .map(|mut atoms| atoms.any(|atom| atom == wanted))
        })
        .unwrap_or(false)
}
fn is_dock_window(
    conn: &RustConnection,
    window: Window,
    window_type_atom: u32,
    dock_atom: u32,
) -> bool {
    has_window_type(conn, window, window_type_atom, dock_atom)
}
fn lower_window(conn: &RustConnection, window: Window) {
    let _ = conn.configure_window(
        window,
        &ConfigureWindowAux::new().stack_mode(xproto::StackMode::BELOW),
    );
}
fn main() -> Result<()> {
    tracing_subscriber::fmt().with_env_filter("info").init();
    let (conn, screen_num) = x11rb::connect(None).context("cannot connect to X11 display")?;
    let screen = &conn.setup().roots[screen_num];
    let root = screen.root;
    conn.change_window_attributes(
        root,
        &ChangeWindowAttributesAux::new().event_mask(
            EventMask::SUBSTRUCTURE_REDIRECT
                | EventMask::SUBSTRUCTURE_NOTIFY
                | EventMask::PROPERTY_CHANGE
                | EventMask::BUTTON_PRESS,
        ),
    )
    .context("another window manager may already own SubstructureRedirect")?
    .check()?;
    let supported = intern(&conn, "_NET_SUPPORTED")?;
    let wmcheck = intern(&conn, "_NET_SUPPORTING_WM_CHECK")?;
    let name = intern(&conn, "_NET_WM_NAME")?;
    let utf8 = intern(&conn, "UTF8_STRING")?;
    let current = intern(&conn, "_NET_CURRENT_DESKTOP")?;
    let count = intern(&conn, "_NET_NUMBER_OF_DESKTOPS")?;
    let clientlist = intern(&conn, "_NET_CLIENT_LIST")?;
    let clientlist_stacking = intern(&conn, "_NET_CLIENT_LIST_STACKING")?;
    let desktop = intern(&conn, "_NET_WM_DESKTOP")?;
    let wm_protocols = intern(&conn, "WM_PROTOCOLS")?;
    let wm_hints = intern(&conn, "WM_HINTS")?;
    let wm_normal_hints = intern(&conn, "WM_NORMAL_HINTS")?;
    let net_wm_window_type = intern(&conn, "_NET_WM_WINDOW_TYPE")?;
    let net_wm_window_type_dock = intern(&conn, "_NET_WM_WINDOW_TYPE_DOCK")?;
    let net_wm_window_type_desktop = intern(&conn, "_NET_WM_WINDOW_TYPE_DESKTOP")?;
    let net_wm_strut = intern(&conn, "_NET_WM_STRUT")?;
    let net_wm_strut_partial = intern(&conn, "_NET_WM_STRUT_PARTIAL")?;
    let wm_delete = intern(&conn, "WM_DELETE_WINDOW")?;
    let wm_take_focus = intern(&conn, "WM_TAKE_FOCUS")?;
    let wm_state = intern(&conn, "WM_STATE")?;
    let net_close = intern(&conn, "_NET_CLOSE_WINDOW")?;
    let net_active = intern(&conn, "_NET_ACTIVE_WINDOW")?;
    let net_wm_state = intern(&conn, "_NET_WM_STATE")?;
    let net_wm_state_fullscreen = intern(&conn, "_NET_WM_STATE_FULLSCREEN")?;
    let net_wm_state_hidden = intern(&conn, "_NET_WM_STATE_HIDDEN")?;
    let wm_change_state = intern(&conn, "WM_CHANGE_STATE")?;
    let net_wm_state_maximized_horz = intern(&conn, "_NET_WM_STATE_MAXIMIZED_HORZ")?;
    let net_wm_state_maximized_vert = intern(&conn, "_NET_WM_STATE_MAXIMIZED_VERT")?;
    let net_wm_state_above = intern(&conn, "_NET_WM_STATE_ABOVE")?;
    let net_wm_state_below = intern(&conn, "_NET_WM_STATE_BELOW")?;
    let net_wm_state_modal = intern(&conn, "_NET_WM_STATE_MODAL")?;
    let wm_transient_for = intern(&conn, "WM_TRANSIENT_FOR")?;
    let net_desktop_names = intern(&conn, "_NET_DESKTOP_NAMES")?;
    let net_workarea = intern(&conn, "_NET_WORKAREA")?;
    let net_viewport = intern(&conn, "_NET_DESKTOP_VIEWPORT")?;
    let net_geometry = intern(&conn, "_NET_DESKTOP_GEOMETRY")?;
    let net_active_window = intern(&conn, "_NET_ACTIVE_WINDOW")?;
    let workspace_atoms = WorkspaceAtoms {
        current,
        wm_state,
        net_wm_state,
        net_wm_state_hidden,
        net_active_window,
    };
    let atoms = [
        net_active,
        net_close,
        desktop,
        current,
        count,
        clientlist,
        clientlist_stacking,
        net_wm_state,
        net_wm_state_fullscreen,
        net_wm_state_hidden,
        net_wm_state_maximized_horz,
        net_wm_state_maximized_vert,
        net_wm_state_above,
        net_wm_state_below,
        net_wm_state_modal,
        net_desktop_names,
        net_workarea,
        net_viewport,
        net_geometry,
        net_wm_window_type,
        net_wm_window_type_dock,
        net_wm_strut,
        net_wm_strut_partial,
    ];
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        supported,
        AtomEnum::ATOM,
        &atoms,
    )?;
    conn.change_property8(xproto::PropMode::REPLACE, root, name, utf8, b"MRX Desktop")?;
    let check = conn.generate_id()?;
    conn.create_window(
        x11rb::COPY_DEPTH_FROM_PARENT,
        check,
        root,
        0,
        0,
        1,
        1,
        0,
        xproto::WindowClass::INPUT_OUTPUT,
        0,
        &xproto::CreateWindowAux::new(),
    )?;
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        wmcheck,
        AtomEnum::WINDOW,
        &[check],
    )?;
    conn.change_property32(
        xproto::PropMode::REPLACE,
        check,
        wmcheck,
        AtomEnum::WINDOW,
        &[check],
    )?;
    conn.change_property8(xproto::PropMode::REPLACE, check, name, utf8, b"MRX Desktop")?;
    let mut monitors =
        discover_monitors(&conn, root, screen.width_in_pixels, screen.height_in_pixels);
    let primary = monitors
        .iter()
        .find(|m| m.focused)
        .or_else(|| monitors.first())
        .map(|m| m.name.clone())
        .unwrap_or_default();
    for monitor in &mut monitors {
        monitor.focused = monitor.name == primary;
        monitor.active_workspace = 1;
    }
    let active_by_monitor = monitors.iter().map(|m| (m.name.clone(), 1)).collect();
    let settings = Settings::load().context("failed to load MRX settings; refusing to start with defaults over an invalid configuration")?;
    let state = Arc::new(Mutex::new(State {
        active: 1,
        settings,
        monitors,
        active_by_monitor,
        focused_monitor: primary,
        root_width: screen.width_in_pixels as u32,
        root_height: screen.height_in_pixels as u32,
        started_at: Some(Instant::now()),
        ..Default::default()
    }));
    notifications::start(Arc::clone(&state.lock().unwrap().notifications));
    let (waker, wakeup) = wait::pair()?;
    wait::install(waker);
    {
        let settings = state.lock().unwrap().settings.clone();
        state.lock().unwrap().compositor = start_compositor(&settings);
    }
    let workspace_count = state.lock().unwrap().settings.workspace.count as u32;
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        count,
        AtomEnum::CARDINAL,
        &[workspace_count],
    )?;
    publish_workarea(&conn, root, net_workarea, &state.lock().unwrap())?;
    if conn
        .extension_information(randr::X11_EXTENSION_NAME)?
        .is_some()
    {
        let mask = NotifyMask::SCREEN_CHANGE
            | NotifyMask::CRTC_CHANGE
            | NotifyMask::OUTPUT_CHANGE
            | NotifyMask::RESOURCE_CHANGE;
        match conn.randr_select_input(root, mask) {
            Ok(cookie) => {
                if let Err(error) = cookie.check() {
                    warn!(%error, "RandR change notifications unavailable");
                }
            }
            Err(error) => warn!(%error, "RandR change notifications unavailable"),
        }
    }
    let settings_snapshot = state.lock().unwrap().settings.clone();
    let mut desktop_names = Vec::new();
    for index in 0..workspace_count as usize {
        let label = settings_snapshot
            .workspace
            .names
            .get(index)
            .cloned()
            .unwrap_or_else(|| (index + 1).to_string());
        desktop_names.extend_from_slice(label.as_bytes());
        desktop_names.push(0);
    }
    conn.change_property8(
        xproto::PropMode::REPLACE,
        root,
        net_desktop_names,
        utf8,
        &desktop_names,
    )?;
    publish_workarea(&conn, root, net_workarea, &state.lock().unwrap())?;
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        net_viewport,
        AtomEnum::CARDINAL,
        &(0..workspace_count)
            .flat_map(|_| [0u32, 0])
            .collect::<Vec<_>>(),
    )?;
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        net_geometry,
        AtomEnum::CARDINAL,
        &[
            screen.width_in_pixels as u32,
            screen.height_in_pixels as u32,
        ],
    )?;
    // Adopt already-viewable top-level clients when MRX starts. The X server's
    // child list is bottom-to-top stacking order; it is the best available order
    // when the WM starts after clients have already mapped.
    {
        let tree = conn.query_tree(root)?.reply()?;
        let mut s = state.lock().unwrap();
        for window in tree.children {
            if window == check {
                continue;
            }
            let attributes = match conn.get_window_attributes(window)?.reply() {
                Ok(value) => value,
                Err(_) => continue,
            };
            if attributes.override_redirect {
                continue;
            }
            if has_window_type(
                &conn,
                window,
                net_wm_window_type,
                net_wm_window_type_desktop,
            ) {
                lower_window(&conn, window);
                continue;
            }
            let geometry = match conn.get_geometry(window)?.reply() {
                Ok(value) => value,
                Err(_) => continue,
            };
            let title = conn
                .get_property(false, window, AtomEnum::WM_NAME, AtomEnum::STRING, 0, 1024)?
                .reply()?
                .value;
            let size_hints = read_size_hints(&conn, window);
            let dock = is_dock_window(&conn, window, net_wm_window_type, net_wm_window_type_dock);
            let transient_for = read_transient_for(&conn, window).unwrap_or(0);
            let class_floats = wm_class_floats(&conn, window) || is_mirror_window(&conn, window);
            let floating =
                dock || transient_for != 0 || has_fixed_size(size_hints.as_ref()) || class_floats;
            let title = String::from_utf8_lossy(&title).into_owned();
            let existing_states = read_atom_list(&conn, window, net_wm_state);
            let existing_wm_state = read_cardinal(&conn, window, wm_state, wm_state).unwrap_or(1);
            let desktop_index = read_cardinal(&conn, window, desktop, AtomEnum::CARDINAL.into())
                .filter(|value| *value != u32::MAX && *value < workspace_count)
                .map(|value| value + 1);
            // HIDDEN also marks clients on inactive desktops; only infer minimization
            // from HIDDEN alone when the client's desktop is currently active.
            let hidden = existing_states.contains(&net_wm_state_hidden);
            let minimized = existing_wm_state == 3
                || (hidden && desktop_index.is_none_or(|workspace| workspace == 1));
            let desktop_hidden = existing_wm_state == 1 && hidden && desktop_index.is_some();
            if attributes.map_state == xproto::MapState::UNMAPPED && !minimized && !desktop_hidden {
                continue;
            }
            let _ = conn.change_window_attributes(
                window,
                &ChangeWindowAttributesAux::new()
                    .event_mask(EventMask::PROPERTY_CHANGE | EventMask::ENTER_WINDOW),
            );
            if !dock {
                grab_client_buttons(&conn, window);
            }
            if dock {
                if let Some(strut) =
                    read_dock_strut(&conn, window, net_wm_strut_partial, net_wm_strut)
                {
                    s.docks.insert(window, strut);
                }
            }
            s.client_order.push(window);
            if let Some(hints) = size_hints {
                s.size_hints.insert(window, hints);
            }
            let assigned_monitor = monitor_for_geometry(
                &s.monitors,
                geometry.x as i32,
                geometry.y as i32,
                geometry.width as u32,
                geometry.height as u32,
            );
            let workspace =
                desktop_index.unwrap_or_else(|| active_workspace_for(&s, &assigned_monitor));
            let fullscreen = existing_states.contains(&net_wm_state_fullscreen);
            let maximized_horz = existing_states.contains(&net_wm_state_maximized_horz);
            let maximized_vert = existing_states.contains(&net_wm_state_maximized_vert);
            // Windows of the MRX shell (edge panels, popups) always float above clients.
            let shell_window = read_wm_class(&conn, window).contains("mrx-qtquick-probe");
            let above = existing_states.contains(&net_wm_state_above) || shell_window;
            let floating = floating || shell_window;
            force_float(window, class_floats || shell_window);
            let below = existing_states.contains(&net_wm_state_below) && !above;
            let modal = existing_states.contains(&net_wm_state_modal);
            s.clients.insert(
                window,
                WindowInfo {
                    id: window,
                    title,
                    class: read_wm_class(&conn, window),
                    workspace,
                    monitor: assigned_monitor,
                    x: geometry.x as i32,
                    y: geometry.y as i32,
                    width: geometry.width as u32,
                    height: geometry.height as u32,
                    focused: false,
                    floating,
                    dock,
                    minimized,
                    fullscreen,
                    maximized_horz,
                    maximized_vert,
                    above,
                    below,
                    transient_for,
                    modal,
                    urgent: read_urgent_hint(&conn, window),
                },
            );
            if fullscreen || maximized_horz || maximized_vert {
                let original = mrx_core::layout::Rect {
                    x: geometry.x as i32,
                    y: geometry.y as i32,
                    width: geometry.width as u32,
                    height: geometry.height as u32,
                };
                s.restore_geometry.insert(window, (original, floating));
                let area = s
                    .monitors
                    .iter()
                    .find(|monitor| monitor.name == s.clients[&window].monitor)
                    .map(|monitor| monitor_workarea(monitor, &s.docks, s.root_width, s.root_height))
                    .unwrap_or(mrx_core::layout::Rect {
                        x: 0,
                        y: 0,
                        width: s.root_width.max(1),
                        height: s.root_height.max(1),
                    });
                let target = if fullscreen {
                    area
                } else {
                    maximized_rect(original, area, maximized_horz, maximized_vert)
                };
                if let Some(client) = s.clients.get_mut(&window) {
                    client.floating = true;
                    client.x = target.x;
                    client.y = target.y;
                    client.width = target.width;
                    client.height = target.height;
                }
                let border = if fullscreen {
                    0
                } else {
                    s.settings.appearance.border_width
                };
                let _ = conn.configure_window(
                    window,
                    &ConfigureWindowAux::new()
                        .x(target.x)
                        .y(target.y)
                        .width(target.width)
                        .height(target.height)
                        .border_width(border),
                );
            }
            let _ = set_wm_state(&conn, window, wm_state, if minimized { 3 } else { 1 });
            let desktop_value = if dock {
                u32::MAX
            } else {
                workspace.saturating_sub(1)
            };
            let _ = conn.change_property32(
                xproto::PropMode::REPLACE,
                window,
                desktop,
                AtomEnum::CARDINAL,
                &[desktop_value],
            );
            let visible = !minimized
                && (dock || workspace == active_workspace_for(&s, &s.clients[&window].monitor));
            if visible {
                let _ = conn.map_window(window);
            } else {
                let _ = conn.unmap_window(window);
            }
            let _ = set_atom_state(
                &conn,
                window,
                net_wm_state,
                net_wm_state_hidden,
                minimized || (!dock && !visible),
            );
            let _ = set_atom_state(&conn, window, net_wm_state, net_wm_state_above, above);
            let _ = set_atom_state(&conn, window, net_wm_state, net_wm_state_below, below);
        }
        // Restore the requested EWMH layer ordering after adoption.
        restack_managed_clients(&conn, &s);
        if let Some(topmost) = preferred_focus_client(&s) {
            if let Some(monitor) = s.clients.get(&topmost).map(|client| client.monitor.clone()) {
                set_focused_monitor(&mut s, &monitor);
            }
            if let Some(client) = s.clients.get_mut(&topmost) {
                client.focused = true;
            }
            let _ = focus_client(&conn, topmost, wm_protocols, wm_take_focus);
            let _ = conn.change_property32(
                xproto::PropMode::REPLACE,
                root,
                net_active_window,
                AtomEnum::WINDOW,
                &[topmost],
            );
        }
        publish_workarea(&conn, root, net_workarea, &s)?;
        publish_client_lists(&conn, root, clientlist, clientlist_stacking, &s)?;
        arrange(&conn, root, &s);
    }
    let (tx, rx) = mpsc::channel();
    let key_tx = tx.clone();
    let ipc_state = state.clone();
    thread::spawn(move || {
        if let Err(e) = serve_ipc(ipc_state, tx) {
            warn!(error=%e,"IPC server stopped")
        }
    });
    // Bindings are resolved from the live keyboard map, so they follow the layout.
    let build_keymap = |conn: &RustConnection| -> Result<input::Keymap> {
        let setup = conn.setup();
        let (min, max) = (setup.min_keycode, setup.max_keycode);
        let mapping = conn.get_keyboard_mapping(min, max - min + 1)?.reply()?;
        Ok(input::Keymap::from_mapping(
            min,
            mapping.keysyms_per_keycode as usize,
            &mapping.keysyms,
            &input::effective_bindings(),
        ))
    };
    let mut keymap = build_keymap(&conn)?;
    let mut shortcuts_stamp = std::fs::metadata(input::shortcuts_path())
        .and_then(|m| m.modified())
        .ok();
    let mut last_shortcut_check = Instant::now();
    for (code, mods) in keymap.grabs() {
        grab_key_with(&conn, root, ModMask::from(mods), code);
    }
    // The Super key alone is a launcher tap; it is grabbed with no modifiers.
    for code in keymap.super_codes() {
        grab_key_with(&conn, root, ModMask::from(0u16), *code);
    }
    // Super + wheel steps through the workspaces, also over empty desktop.
    for button in [xproto::ButtonIndex::M4, xproto::ButtonIndex::M5] {
        for locks in [
            ModMask::from(0u16),
            ModMask::LOCK,
            ModMask::M2,
            ModMask::LOCK | ModMask::M2,
        ] {
            let _ = conn.grab_button(
                false,
                root,
                EventMask::BUTTON_PRESS,
                GrabMode::ASYNC,
                GrabMode::ASYNC,
                x11rb::NONE,
                x11rb::NONE,
                button,
                ModMask::from(input::SUPER) | locks,
            );
        }
    }
    // Resizing follows the pointer at about 70 updates a second: more only makes the client
    // repaint half-finished frames, which shows as flicker.
    let mut last_resize = Instant::now() - Duration::from_secs(1);
    let mut last_wheel = Instant::now() - Duration::from_secs(1);
    let mut super_tap = input::SuperTap::default();
    // Edge rail windows ("MRX Edge left/right"): while the pointer is over an open
    // one, plain Space is grabbed and toggles the music.
    let mut edge_windows: std::collections::HashSet<Window> = std::collections::HashSet::new();
    let mut rail_hover = false;
    let mut rail_inside = false;
    let mut drag: Option<PointerDrag> = None;
    let mut locker: Option<Child> = None;
    // A marker left by an earlier session must not lock this one.
    clear_lock_marker();
    let mut last_lock_start = Instant::now();
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        current,
        AtomEnum::CARDINAL,
        &[0],
    )?;
    // Client lists were already published after startup adoption; do not erase them here.
    conn.flush()?;
    info!("MRX X11 window manager started");
    let mut last_monitor_refresh = std::time::Instant::now();
    // Slow-event log: an event that keeps this single-threaded loop busy for a long time is
    // written to the (RAM) log once, with its kind. Nothing is written while the loop is fast.
    let mut handling: Option<(Instant, &'static str)> = None;
    loop {
        if let Some((started, kind)) = handling.take() {
            let took = started.elapsed();
            if took >= Duration::from_millis(250) {
                warn!(
                    kind,
                    took_ms = took.as_millis() as u64,
                    "slow window manager event"
                );
            }
        }
        let mut should_shutdown = false;
        while let Ok(received) = rx.try_recv() {
            let (operation_id, action) = match received {
                Action::Operation(id, action) => (Some(id), *action),
                action => (None, action),
            };
            let mut s = state.lock().unwrap();
            let mut failure: Option<OperationError> = None;
            let mut success_message: Option<String> = None;
            match action {
                Action::SwitchMonitor(name, id) => {
                    if id == 0 || id > s.settings.workspace.count as u32 {
                        failure = Some(OperationError {
                            code: "invalid_workspace".into(),
                            message: format!("workspace {id} is outside the configured range"),
                            retryable: false,
                        });
                    } else if !s.monitors.iter().any(|monitor| monitor.name == name) {
                        failure = Some(OperationError {
                            code: "monitor_not_found".into(),
                            message: format!("monitor '{name}' was not found"),
                            retryable: false,
                        });
                    } else {
                        switch_monitor_workspace(&conn, root, &mut s, &name, id, workspace_atoms);
                    }
                }
                Action::Switch(id) => {
                    if id == 0 || id > s.settings.workspace.count as u32 {
                        failure = Some(OperationError {
                            code: "invalid_workspace".into(),
                            message: format!("workspace {id} is outside the configured range"),
                            retryable: false,
                        });
                    } else {
                        switch_focused_workspace(&conn, root, &mut s, id, None, workspace_atoms);
                    }
                }
                Action::Relative(direction) => {
                    if direction != 1 && direction != -1 {
                        failure = Some(OperationError {
                            code: "invalid_direction".into(),
                            message: "relative workspace direction must be -1 or 1".into(),
                            retryable: false,
                        });
                    } else {
                        switch_focused_workspace(
                            &conn,
                            root,
                            &mut s,
                            0,
                            Some(direction),
                            workspace_atoms,
                        );
                    }
                }
                Action::Focus(requested) => {
                    let id = modal_focus_target(&s, requested);
                    let target_monitor = s.clients.get(&id).map(|window| window.monitor.clone());
                    match target_monitor {
                        None => {
                            failure = Some(OperationError {
                                code: "window_not_found".into(),
                                message: format!("window {requested} is not managed"),
                                retryable: false,
                            })
                        }
                        Some(monitor)
                            if s.clients.get(&id).is_some_and(|window| {
                                window.dock
                                    || window.minimized
                                    || window.workspace != active_workspace_for(&s, &monitor)
                            }) =>
                        {
                            failure = Some(OperationError {
                                code: "window_not_visible".into(),
                                message: format!(
                                    "window {id} is not focusable on the active workspace"
                                ),
                                retryable: false,
                            })
                        }
                        Some(monitor) => {
                            set_focused_monitor(&mut s, &monitor);
                            for window in s.clients.values_mut() {
                                window.focused = window.id == id;
                            }
                            s.client_order.retain(|w| *w != id);
                            s.client_order.push(id);
                            restack_managed_clients(&conn, &s);
                            if let Err(error) = focus_client(&conn, id, wm_protocols, wm_take_focus)
                            {
                                failure = Some(OperationError {
                                    code: "focus_failed".into(),
                                    message: error.to_string(),
                                    retryable: true,
                                });
                            } else {
                                let _ = conn.change_property32(
                                    xproto::PropMode::REPLACE,
                                    root,
                                    net_active_window,
                                    AtomEnum::WINDOW,
                                    &[id],
                                );
                            }
                        }
                    }
                }
                Action::Close(id) => {
                    if !s.clients.contains_key(&id) {
                        failure = Some(OperationError {
                            code: "window_not_found".into(),
                            message: format!("window {id} is not managed"),
                            retryable: false,
                        });
                    } else if let Err(error) = request_close(&conn, id, wm_protocols, wm_delete) {
                        failure = Some(OperationError {
                            code: "close_failed".into(),
                            message: error.to_string(),
                            retryable: true,
                        });
                    }
                }
                Action::Move(id, workspace) => {
                    if workspace == 0 || workspace > s.settings.workspace.count as u32 {
                        failure = Some(OperationError {
                            code: "invalid_workspace".into(),
                            message: format!(
                                "workspace {workspace} is outside the configured range"
                            ),
                            retryable: false,
                        });
                    } else if !s.clients.contains_key(&id) {
                        failure = Some(OperationError {
                            code: "window_not_found".into(),
                            message: format!("window {id} is not managed"),
                            retryable: false,
                        });
                    } else if s.clients.get(&id).is_some_and(|window| window.dock) {
                        failure = Some(OperationError {
                            code: "window_is_sticky".into(),
                            message:
                                "dock clients are sticky and cannot be moved between workspaces"
                                    .into(),
                            retryable: false,
                        });
                    } else {
                        let minimized = s.clients.get(&id).is_some_and(|window| window.minimized);
                        let visible = s.clients.get(&id).is_some_and(|window| {
                            !window.minimized
                                && workspace == active_workspace_for(&s, &window.monitor)
                        });
                        if let Some(window) = s.clients.get_mut(&id) {
                            window.workspace = workspace;
                            let _ = conn.change_property32(
                                xproto::PropMode::REPLACE,
                                id,
                                desktop,
                                AtomEnum::CARDINAL,
                                &[workspace - 1],
                            );
                            if minimized {
                                let _ = set_wm_state(&conn, id, wm_state, 3);
                                let _ = set_atom_state(
                                    &conn,
                                    id,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    true,
                                );
                            } else if visible {
                                let _ = conn.map_window(id);
                                let _ = set_wm_state(&conn, id, wm_state, 1);
                                let _ = set_atom_state(
                                    &conn,
                                    id,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    false,
                                );
                            } else {
                                let _ = conn.unmap_window(id);
                                let _ = set_wm_state(&conn, id, wm_state, 1);
                                let _ = set_atom_state(
                                    &conn,
                                    id,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    true,
                                );
                            }
                        }
                        let gone = s.clients.get(&id).is_some_and(|w| {
                            w.focused && w.workspace != active_workspace_for(&s, &w.monitor)
                        });
                        if gone {
                            if let Some(w) = s.clients.get_mut(&id) {
                                w.focused = false;
                            }
                            focus_most_recent(
                                &conn,
                                root,
                                &mut s,
                                wm_protocols,
                                wm_take_focus,
                                net_active_window,
                            );
                        }
                        arrange(&conn, root, &s);
                    }
                }
                Action::MoveMonitor(id, monitor_name, workspace) => {
                    if workspace == 0 || workspace > s.settings.workspace.count as u32 {
                        failure = Some(OperationError {
                            code: "invalid_workspace".into(),
                            message: format!(
                                "workspace {workspace} is outside the configured range"
                            ),
                            retryable: false,
                        });
                    } else if !s
                        .monitors
                        .iter()
                        .any(|monitor| monitor.name == monitor_name)
                    {
                        failure = Some(OperationError {
                            code: "monitor_not_found".into(),
                            message: format!("monitor '{monitor_name}' was not found"),
                            retryable: false,
                        });
                    } else if !s.clients.contains_key(&id) {
                        failure = Some(OperationError {
                            code: "window_not_found".into(),
                            message: format!("window {id} is not managed"),
                            retryable: false,
                        });
                    } else if s.clients.get(&id).is_some_and(|window| window.dock) {
                        failure = Some(OperationError {
                            code: "window_is_sticky".into(),
                            message: "dock clients are sticky and cannot be moved between monitors"
                                .into(),
                            retryable: false,
                        });
                    } else {
                        let source_name = s
                            .clients
                            .get(&id)
                            .map(|window| window.monitor.clone())
                            .unwrap_or_default();
                        if source_name == monitor_name {
                            // The same-monitor case intentionally shares the established move semantics.
                            let minimized =
                                s.clients.get(&id).is_some_and(|window| window.minimized);
                            let visible = s.clients.get(&id).is_some_and(|window| {
                                !window.minimized
                                    && workspace == active_workspace_for(&s, &monitor_name)
                            });
                            if let Some(window) = s.clients.get_mut(&id) {
                                window.workspace = workspace;
                            }
                            let _ = conn.change_property32(
                                xproto::PropMode::REPLACE,
                                id,
                                desktop,
                                AtomEnum::CARDINAL,
                                &[workspace - 1],
                            );
                            if minimized {
                                let _ = set_wm_state(&conn, id, wm_state, 3);
                                let _ = set_atom_state(
                                    &conn,
                                    id,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    true,
                                );
                            } else if visible {
                                let _ = conn.map_window(id);
                                let _ = set_wm_state(&conn, id, wm_state, 1);
                                let _ = set_atom_state(
                                    &conn,
                                    id,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    false,
                                );
                            } else {
                                let _ = conn.unmap_window(id);
                                let _ = set_wm_state(&conn, id, wm_state, 1);
                                let _ = set_atom_state(
                                    &conn,
                                    id,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    true,
                                );
                            }
                        } else {
                            let source = s
                                .monitors
                                .iter()
                                .find(|monitor| monitor.name == source_name)
                                .cloned();
                            let target = s
                                .monitors
                                .iter()
                                .find(|monitor| monitor.name == monitor_name)
                                .cloned();
                            let target = target.expect("target monitor was validated before move");
                            let was_focused =
                                s.clients.get(&id).is_some_and(|window| window.focused);
                            let minimized =
                                s.clients.get(&id).is_some_and(|window| window.minimized);
                            let floating = s.clients.get(&id).is_some_and(|window| window.floating);
                            if floating {
                                if let (Some(source), Some(window)) =
                                    (source.as_ref(), s.clients.get_mut(&id))
                                {
                                    let max_x = (target.x + target.width as i32
                                        - window.width as i32)
                                        .max(target.x);
                                    let max_y = (target.y + target.height as i32
                                        - window.height as i32)
                                        .max(target.y);
                                    window.x =
                                        (window.x + target.x - source.x).clamp(target.x, max_x);
                                    window.y =
                                        (window.y + target.y - source.y).clamp(target.y, max_y);
                                    let _ = conn.configure_window(
                                        id,
                                        &ConfigureWindowAux::new().x(window.x).y(window.y),
                                    );
                                }
                            }
                            if let Some(window) = s.clients.get_mut(&id) {
                                window.monitor = monitor_name.clone();
                                window.workspace = workspace;
                                window.focused = false;
                            }
                            let _ = conn.change_property32(
                                xproto::PropMode::REPLACE,
                                id,
                                desktop,
                                AtomEnum::CARDINAL,
                                &[workspace - 1],
                            );
                            let visible =
                                !minimized && workspace == active_workspace_for(&s, &monitor_name);
                            if minimized {
                                let _ = set_wm_state(&conn, id, wm_state, 3);
                                let _ = set_atom_state(
                                    &conn,
                                    id,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    true,
                                );
                            } else if visible {
                                let _ = conn.map_window(id);
                                let _ = set_wm_state(&conn, id, wm_state, 1);
                                let _ = set_atom_state(
                                    &conn,
                                    id,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    false,
                                );
                            } else {
                                let _ = conn.unmap_window(id);
                                let _ = set_wm_state(&conn, id, wm_state, 1);
                                let _ = set_atom_state(
                                    &conn,
                                    id,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    true,
                                );
                            }
                            if was_focused && visible {
                                set_focused_monitor(&mut s, &monitor_name);
                                if let Some(window) = s.clients.get_mut(&id) {
                                    window.focused = true;
                                }
                                if let Err(error) =
                                    focus_client(&conn, id, wm_protocols, wm_take_focus)
                                {
                                    failure = Some(OperationError {
                                        code: "focus_failed".into(),
                                        message: error.to_string(),
                                        retryable: true,
                                    });
                                } else {
                                    let _ = conn.change_property32(
                                        xproto::PropMode::REPLACE,
                                        root,
                                        net_active_window,
                                        AtomEnum::WINDOW,
                                        &[id],
                                    );
                                }
                            } else if was_focused {
                                focus_most_recent(
                                    &conn,
                                    root,
                                    &mut s,
                                    wm_protocols,
                                    wm_take_focus,
                                    net_active_window,
                                );
                            }
                        }
                        arrange(&conn, root, &s);
                    }
                }
                Action::Set(key, value) => {
                    let previous = s.settings.clone();
                    if let Err(error) = apply_setting(&mut s, &key, value) {
                        failure = Some(OperationError {
                            code: "invalid_setting".into(),
                            message: error.to_string(),
                            retryable: false,
                        });
                    } else {
                        push_settings_history(&mut s, previous);
                        sync_effects(&s);
                        for window in s.clients.values().filter(|w| {
                            !w.dock && !w.fullscreen && !w.class.contains("mrx-qtquick-probe")
                        }) {
                            let _ = conn.configure_window(
                                window.id,
                                &ConfigureWindowAux::new()
                                    .border_width(s.settings.appearance.border_width),
                            );
                        }
                        arrange(&conn, root, &s);
                    }
                }
                Action::UndoSettings => {
                    if let Some(previous) = s.settings_history.last().cloned() {
                        match previous.save_atomic() {
                            Ok(()) => {
                                s.settings_history.pop();
                                s.settings = previous;
                                sync_effects(&s);
                                arrange(&conn, root, &s);
                            }
                            Err(error) => {
                                failure = Some(OperationError {
                                    code: "settings_persist_failed".into(),
                                    message: error.to_string(),
                                    retryable: true,
                                })
                            }
                        }
                    } else {
                        failure = Some(OperationError {
                            code: "no_undo_available".into(),
                            message: "there are no previous settings to restore".into(),
                            retryable: false,
                        });
                    }
                }
                Action::ResetSettings => {
                    let defaults = Settings::default();
                    let previous = s.settings.clone();
                    match defaults.save_atomic() {
                        Ok(()) => {
                            if defaults != previous {
                                push_settings_history(&mut s, previous);
                            }
                            s.settings = defaults;
                            sync_effects(&s);
                            arrange(&conn, root, &s);
                        }
                        Err(error) => {
                            failure = Some(OperationError {
                                code: "settings_persist_failed".into(),
                                message: error.to_string(),
                                retryable: true,
                            })
                        }
                    }
                }
                Action::ExportProfile(name) => {
                    if let Err(error) = s.settings.save_profile_atomic(&name) {
                        failure = Some(OperationError {
                            code: "profile_export_failed".into(),
                            message: error.to_string(),
                            retryable: false,
                        });
                    }
                }
                Action::ImportProfile(name) => match Settings::load_profile(&name) {
                    Ok(imported) => match imported.save_atomic() {
                        Ok(()) => {
                            let previous = s.settings.clone();
                            push_settings_history(&mut s, previous);
                            s.settings = imported;
                            sync_effects(&s);
                            arrange(&conn, root, &s);
                        }
                        Err(error) => {
                            failure = Some(OperationError {
                                code: "settings_persist_failed".into(),
                                message: error.to_string(),
                                retryable: true,
                            })
                        }
                    },
                    Err(error) => {
                        failure = Some(OperationError {
                            code: "profile_import_failed".into(),
                            message: error.to_string(),
                            retryable: false,
                        })
                    }
                },
                Action::Reload => match Settings::load() {
                    Ok(settings) => {
                        s.settings = settings;
                        sync_effects(&s);
                        arrange(&conn, root, &s);
                    }
                    Err(error) => {
                        failure = Some(OperationError {
                            code: "settings_reload_failed".into(),
                            message: error.to_string(),
                            retryable: true,
                        })
                    }
                },
                Action::LaunchApplication {
                    desktop_file_id,
                    name,
                    argv,
                } => {
                    if s.process_children.len() >= 128 {
                        failure = Some(OperationError {
                            code: "process_limit_reached".into(),
                            message: "MRX is already supervising 128 launched applications".into(),
                            retryable: true,
                        });
                    } else if argv.is_empty() {
                        failure = Some(OperationError {
                            code: "empty_application_command".into(),
                            message: "application command resolved to an empty argv".into(),
                            retryable: false,
                        });
                    } else {
                        let mut command = Command::new(&argv[0]);
                        command.args(&argv[1..]);
                        match command.spawn() {
                            Ok(child) => {
                                let pid = child.id();
                                let started_at_unix_ms = SystemTime::now()
                                    .duration_since(UNIX_EPOCH)
                                    .unwrap_or_default()
                                    .as_millis()
                                    .min(u64::MAX as u128)
                                    as u64;
                                s.processes.insert(
                                    pid,
                                    mrx_core::ProcessInfo {
                                        pid,
                                        desktop_file_id,
                                        name: name.clone(),
                                        started_at_unix_ms,
                                        status: "running".into(),
                                        exit_code: None,
                                        error: None,
                                    },
                                );
                                s.process_children.insert(pid, child);
                                success_message = Some(format!("launched {name} (pid {pid})"));
                            }
                            Err(error) => {
                                failure = Some(OperationError {
                                    code: "application_launch_failed".into(),
                                    message: format!("failed to launch {name}: {error}"),
                                    retryable: false,
                                });
                            }
                        }
                    }
                }
                Action::FocusStep(delta) => {
                    let monitor = focused_monitor_name(&s);
                    let active = active_workspace_for(&s, &monitor);
                    let ids: Vec<u32> = s
                        .clients
                        .values()
                        .filter(|w| {
                            !w.dock && !w.minimized && w.monitor == monitor && w.workspace == active
                        })
                        .map(|w| w.id)
                        .collect();
                    if ids.len() > 1 {
                        let current = ids
                            .iter()
                            .position(|id| s.clients.get(id).is_some_and(|w| w.focused))
                            .unwrap_or(0);
                        let next =
                            ids[(current as i32 + delta).rem_euclid(ids.len() as i32) as usize];
                        match activate_client(
                            &conn,
                            root,
                            &mut s,
                            next,
                            wm_protocols,
                            wm_take_focus,
                            net_active_window,
                            true,
                        ) {
                            Ok(()) => {
                                let _ = publish_client_lists(
                                    &conn,
                                    root,
                                    clientlist,
                                    clientlist_stacking,
                                    &s,
                                );
                            }
                            Err(error) => {
                                failure = Some(OperationError {
                                    code: "focus_failed".into(),
                                    message: error.to_string(),
                                    retryable: true,
                                })
                            }
                        }
                    }
                }
                Action::ToggleFloating(id) => {
                    match s
                        .clients
                        .get(&id)
                        .map(|w| (w.floating, w.dock, w.fullscreen, w.monitor.clone()))
                    {
                        None => {
                            failure = Some(OperationError {
                                code: "window_not_found".into(),
                                message: format!("window {id} is not managed"),
                                retryable: false,
                            })
                        }
                        Some((_, true, _, _)) | Some((_, _, true, _)) => {
                            failure = Some(OperationError {
                                code: "invalid_window".into(),
                                message: "docks and fullscreen windows cannot be tiled or floated"
                                    .into(),
                                retryable: false,
                            })
                        }
                        Some((was_floating, _, _, monitor)) => {
                            if let Some(w) = s.clients.get_mut(&id) {
                                w.floating = !was_floating;
                            }
                            force_float(id, !was_floating);
                            if !was_floating {
                                // Floating windows start centred at about two thirds of the work area.
                                let area = s
                                    .monitors
                                    .iter()
                                    .find(|m| m.name == monitor)
                                    .map(|m| {
                                        monitor_workarea(m, &s.docks, s.root_width, s.root_height)
                                    })
                                    .unwrap_or(mrx_core::layout::Rect {
                                        x: 0,
                                        y: 0,
                                        width: s.root_width.max(1),
                                        height: s.root_height.max(1),
                                    });
                                let width = (area.width as f32 * 0.62) as u32;
                                let height = (area.height as f32 * 0.7) as u32;
                                let x = area.x + ((area.width - width) / 2) as i32;
                                let y = area.y + ((area.height - height) / 2) as i32;
                                if let Some(w) = s.clients.get_mut(&id) {
                                    w.x = x;
                                    w.y = y;
                                    w.width = width;
                                    w.height = height;
                                }
                                let _ = conn.configure_window(
                                    id,
                                    &ConfigureWindowAux::new()
                                        .x(x)
                                        .y(y)
                                        .width(width)
                                        .height(height),
                                );
                            }
                            s.client_order.retain(|w| *w != id);
                            s.client_order.push(id);
                            restack_managed_clients(&conn, &s);
                            arrange(&conn, root, &s);
                            let _ = publish_client_lists(
                                &conn,
                                root,
                                clientlist,
                                clientlist_stacking,
                                &s,
                            );
                        }
                    }
                }
                Action::CycleLayout => {
                    let order = ["dwindle", "master-stack", "columns", "monocle"];
                    let current = order
                        .iter()
                        .position(|name| *name == s.settings.window.layout)
                        .unwrap_or(0);
                    let next = order[(current + 1) % order.len()];
                    match apply_setting(&mut s, "window.layout", serde_json::json!(next)) {
                        Ok(()) => arrange(&conn, root, &s),
                        Err(error) => {
                            failure = Some(OperationError {
                                code: "setting_failed".into(),
                                message: error.to_string(),
                                retryable: false,
                            })
                        }
                    }
                }
                Action::Shutdown => {
                    should_shutdown = true;
                }
                Action::Operation(_, _) => {
                    failure = Some(OperationError {
                        code: "invalid_operation".into(),
                        message: "nested operation envelopes are not supported".into(),
                        retryable: false,
                    })
                }
            }
            if let Some(id) = operation_id {
                finish_operation(&mut s, id, failure);
                if let Some(message) = success_message {
                    if let Some(operation) = s.operations.get_mut(&id) {
                        operation.message = message;
                    }
                }
            }
        }
        if should_shutdown {
            info!("orderly shutdown requested over IPC");
            break;
        }
        let polled = conn.poll_for_event()?;
        if let Some(event) = &polled {
            handling = Some((Instant::now(), event_kind(event)));
        }
        match polled {
            Some(Event::RandrNotify(_)) => {
                let mut s = state.lock().unwrap();
                let width = s.root_width.min(u16::MAX as u32) as u16;
                let height = s.root_height.min(u16::MAX as u32) as u16;
                refresh_monitor_state(&conn, root, &mut s, width, height);
                if let Err(error) = publish_workarea(&conn, root, net_workarea, &s) {
                    warn!(%error,"failed to refresh workarea after RandR resource change");
                }
            }
            Some(Event::RandrScreenChangeNotify(event)) => {
                let mut s = state.lock().unwrap();
                refresh_monitor_state(&conn, root, &mut s, event.width, event.height);
                if let Err(error) = publish_workarea(&conn, root, net_workarea, &s) {
                    warn!(%error,"failed to refresh workarea after screen resize");
                }
            }
            Some(Event::PropertyNotify(e)) => {
                if e.atom == u32::from(AtomEnum::WM_CLASS) {
                    let class = read_wm_class(&conn, e.window);
                    let mut s = state.lock().unwrap();
                    if let Some(window) = s.clients.get_mut(&e.window) {
                        window.class = class;
                    }
                }
                if e.atom == wm_hints
                    || e.atom == wm_normal_hints
                    || e.atom == net_wm_strut
                    || e.atom == net_wm_strut_partial
                    || e.atom == net_wm_window_type
                    || e.atom == wm_transient_for
                    || e.atom == net_wm_state
                {
                    let urgent = if e.atom == wm_hints {
                        Some(read_urgent_hint(&conn, e.window))
                    } else {
                        None
                    };
                    let size_hints = if e.atom == wm_normal_hints {
                        Some(read_size_hints(&conn, e.window))
                    } else {
                        None
                    };
                    let transient_for = if e.atom == wm_transient_for {
                        Some(read_transient_for(&conn, e.window).unwrap_or(0))
                    } else {
                        None
                    };
                    let modal = if e.atom == net_wm_state {
                        Some(
                            read_atom_list(&conn, e.window, net_wm_state)
                                .contains(&net_wm_state_modal),
                        )
                    } else {
                        None
                    };
                    let mut s = state.lock().unwrap();
                    if let Some(urgent) = urgent {
                        if let Some(window) = s.clients.get_mut(&e.window) {
                            window.urgent = urgent;
                        }
                    }
                    if let Some(size_hints_value) = size_hints.as_ref() {
                        if let Some(hints) = size_hints_value.as_ref() {
                            s.size_hints.insert(e.window, *hints);
                        } else {
                            s.size_hints.remove(&e.window);
                        }
                    }
                    if let Some(parent) = transient_for {
                        if let Some(window) = s.clients.get_mut(&e.window) {
                            window.transient_for = parent;
                        }
                    }
                    if let Some(is_modal) = modal {
                        if let Some(window) = s.clients.get_mut(&e.window) {
                            window.modal = is_modal;
                        }
                    }
                    if transient_for.is_some() || size_hints.is_some() {
                        let fixed = s
                            .size_hints
                            .get(&e.window)
                            .is_some_and(|h| has_fixed_size(Some(h)));
                        let parent = s
                            .clients
                            .get(&e.window)
                            .is_some_and(|w| w.transient_for != 0);
                        if let Some(window) = s.clients.get_mut(&e.window) {
                            window.floating = window.dock
                                || parent
                                || fixed
                                || float_forced(window.id)
                                || window.fullscreen
                                || window.maximized_horz
                                || window.maximized_vert;
                        }
                    }
                    if modal == Some(true) {
                        for window in s.clients.values_mut() {
                            window.focused = false;
                        }
                        if let Some(target) = preferred_focus_client(&s) {
                            if let Err(error) =
                                focus_client(&conn, target, wm_protocols, wm_take_focus)
                            {
                                warn!(window=target,%error,"modal dialog focus negotiation failed");
                            }
                            let _ = conn.change_property32(
                                xproto::PropMode::REPLACE,
                                root,
                                net_active_window,
                                AtomEnum::WINDOW,
                                &[target],
                            );
                        }
                    }
                    if e.atom == net_wm_strut
                        || e.atom == net_wm_strut_partial
                        || e.atom == net_wm_window_type
                    {
                        let dock = is_dock_window(
                            &conn,
                            e.window,
                            net_wm_window_type,
                            net_wm_window_type_dock,
                        );
                        if dock {
                            if let Some(strut) =
                                read_dock_strut(&conn, e.window, net_wm_strut_partial, net_wm_strut)
                            {
                                s.docks.insert(e.window, strut);
                            } else {
                                s.docks.remove(&e.window);
                            }
                        } else {
                            s.docks.remove(&e.window);
                        }
                        let fixed = s
                            .size_hints
                            .get(&e.window)
                            .is_some_and(|h| has_fixed_size(Some(h)));
                        let transient = s
                            .clients
                            .get(&e.window)
                            .is_some_and(|window| window.transient_for != 0);
                        let was_focused = s
                            .clients
                            .get(&e.window)
                            .is_some_and(|window| window.focused);
                        if let Some(window) = s.clients.get_mut(&e.window) {
                            window.dock = dock;
                            window.floating = dock
                                || transient
                                || fixed
                                || float_forced(window.id)
                                || window.fullscreen
                                || window.maximized_horz
                                || window.maximized_vert;
                            if dock {
                                window.focused = false;
                            }
                        }
                        if let Some(window) = s.clients.get(&e.window) {
                            let desktop_value = if window.dock {
                                u32::MAX
                            } else {
                                window.workspace.saturating_sub(1)
                            };
                            let _ = conn.change_property32(
                                xproto::PropMode::REPLACE,
                                e.window,
                                desktop,
                                AtomEnum::CARDINAL,
                                &[desktop_value],
                            );
                        }
                        if dock && was_focused {
                            focus_most_recent(
                                &conn,
                                root,
                                &mut s,
                                wm_protocols,
                                wm_take_focus,
                                net_active_window,
                            );
                        }
                        if let Err(error) = publish_workarea(&conn, root, net_workarea, &s) {
                            warn!(%error,"failed to update EWMH workarea after dock change");
                        }
                    }
                    arrange(&conn, root, &s);
                }
            }
            Some(Event::EnterNotify(e)) if !edge_windows.contains(&e.event) => {
                // Only normal pointer crossings should trigger focus. Inferior crossings
                // are movement into a child window, not entry into another toplevel.
                if e.mode == xproto::NotifyMode::NORMAL
                    && e.detail != xproto::NotifyDetail::INFERIOR
                {
                    let mut s = state.lock().unwrap();
                    if s.settings.window.focus_follows_pointer {
                        debug!(window=e.event, mode=?e.mode, detail=?e.detail, "focus-follows-pointer received X11 EnterNotify");
                    }
                    if let Some(target) = pointer_focus_target(&s, e.event) {
                        if !s.clients.get(&target).is_some_and(|window| window.focused) {
                            if let Some(monitor) =
                                s.clients.get(&target).map(|window| window.monitor.clone())
                            {
                                if let Err(error) =
                                    focus_client(&conn, target, wm_protocols, wm_take_focus)
                                {
                                    warn!(window=target, %error, "focus-follows-pointer negotiation failed");
                                } else {
                                    set_focused_monitor(&mut s, &monitor);
                                    for window in s.clients.values_mut() {
                                        window.focused = window.id == target;
                                    }
                                    let _ = conn.change_property32(
                                        xproto::PropMode::REPLACE,
                                        root,
                                        net_active_window,
                                        AtomEnum::WINDOW,
                                        &[target],
                                    );
                                }
                            }
                        }
                    }
                }
            }
            Some(Event::MapRequest(e)) => {
                info!(window = e.window, "received X11 MapRequest");
                // Desktop windows (the wallpaper) stay at the bottom and are not managed clients.
                if has_window_type(
                    &conn,
                    e.window,
                    net_wm_window_type,
                    net_wm_window_type_desktop,
                ) {
                    lower_window(&conn, e.window);
                    if let Err(error) = conn.map_window(e.window) {
                        warn!(window=e.window,%error,"failed to map desktop window");
                    }
                    continue;
                }
                let mut s = state.lock().unwrap();
                // The window is mapped after it has been given its tile (below), so it never
                // shows for a moment at the size and place it asked for.
                let _ = conn.configure_window(
                    e.window,
                    &ConfigureWindowAux::new().border_width(s.settings.appearance.border_width),
                );
                let g = match conn.get_geometry(e.window) {
                    Ok(cookie) => match cookie.reply() {
                        Ok(geometry) => geometry,
                        Err(error) => {
                            warn!(window=e.window,%error,"failed to query requested client geometry");
                            let _ = conn.map_window(e.window);
                            continue;
                        }
                    },
                    Err(error) => {
                        warn!(window=e.window,%error,"failed to request client geometry");
                        let _ = conn.map_window(e.window);
                        continue;
                    }
                };
                let size_hints = read_size_hints(&conn, e.window);
                let dock =
                    is_dock_window(&conn, e.window, net_wm_window_type, net_wm_window_type_dock);
                let transient_for = read_transient_for(&conn, e.window).unwrap_or(0);
                let initial_states = read_atom_list(&conn, e.window, net_wm_state);
                let modal = initial_states.contains(&net_wm_state_modal);
                let shell_window = read_wm_class(&conn, e.window).contains("mrx-qtquick-probe");
                let mirror = !dock && !shell_window && is_mirror_window(&conn, e.window);
                let class_floats = mirror || wm_class_floats(&conn, e.window);
                force_float(e.window, class_floats || shell_window);
                let mut floating = dock
                    || shell_window
                    || transient_for != 0
                    || has_fixed_size(size_hints.as_ref())
                    || class_floats;
                let title = conn
                    .get_property(
                        false,
                        e.window,
                        AtomEnum::WM_NAME,
                        AtomEnum::STRING,
                        0,
                        1024,
                    )
                    .ok()
                    .and_then(|cookie| cookie.reply().ok())
                    .map(|reply| String::from_utf8_lossy(&reply.value).to_string())
                    .unwrap_or_default();
                let previous_focus = s
                    .clients
                    .values()
                    .find(|c| c.focused && !c.dock && !c.floating)
                    .map(|c| c.id);
                if !dock {
                    for client in s.clients.values_mut() {
                        client.focused = false;
                    }
                }
                if !s.clients.contains_key(&e.window) {
                    s.client_order.push(e.window);
                }
                if let Some(hints) = size_hints {
                    s.size_hints.insert(e.window, hints);
                }
                let assigned_monitor = conn
                    .query_pointer(root)
                    .ok()
                    .and_then(|cookie| cookie.reply().ok())
                    .map(|pointer| {
                        monitor_for_geometry(
                            &s.monitors,
                            pointer.root_x as i32,
                            pointer.root_y as i32,
                            1,
                            1,
                        )
                    })
                    .unwrap_or_else(|| {
                        monitor_for_geometry(
                            &s.monitors,
                            g.x as i32,
                            g.y as i32,
                            g.width as u32,
                            g.height as u32,
                        )
                    });
                if !dock {
                    set_focused_monitor(&mut s, &assigned_monitor);
                }
                let ws = active_workspace_for(&s, &assigned_monitor);
                // MRX Connect fills an empty workspace like a full-screen app; on a workspace that
                // already has windows it opens as a floating window instead.
                let connect_floats = !dock
                    && !shell_window
                    && has_class(&conn, e.window, "mrx-connect")
                    // Its send and transfer dialog has a fixed size and keeps it.
                    && !has_fixed_size(size_hints.as_ref())
                    && s.clients.values().any(|c| {
                        c.id != e.window
                            && !c.dock
                            && !c.above
                            && !c.minimized
                            && c.workspace == ws
                            && c.monitor == assigned_monitor
                    });
                if connect_floats {
                    force_float(e.window, true);
                    floating = true;
                }
                let class_floats =
                    connect_floats || (!dock && !shell_window && wm_class_floats(&conn, e.window));
                let placed = if mirror {
                    let area = s
                        .monitors
                        .iter()
                        .find(|m| m.name == assigned_monitor)
                        .map(|m| monitor_workarea(m, &s.docks, s.root_width, s.root_height));
                    let connect = s
                        .clients
                        .values()
                        .find(|c| {
                            has_class(&conn, c.id, "mrx-connect")
                                && c.floating
                                && !c.minimized
                                && !c.fullscreen
                                && c.workspace == ws
                                && c.monitor == assigned_monitor
                        })
                        .map(|c| {
                            let rect = mrx_core::layout::Rect {
                                x: c.x,
                                y: c.y,
                                width: c.width,
                                height: c.height,
                            };
                            (c.id, rect)
                        });
                    area.map(|area| {
                        let (rect, moved) = mirror_placement(
                            area,
                            u32::from(g.width),
                            u32::from(g.height),
                            connect.map(|(_, rect)| rect),
                            s.settings.appearance.gaps,
                        );
                        if let (Some((id, _)), Some(to)) = (connect, moved) {
                            let _ = conn.configure_window(id, &ConfigureWindowAux::new().x(to.x));
                            if let Some(client) = s.clients.get_mut(&id) {
                                client.x = to.x;
                            }
                        }
                        rect
                    })
                } else if class_floats {
                    s.monitors
                        .iter()
                        .find(|m| m.name == assigned_monitor)
                        .map(|m| monitor_workarea(m, &s.docks, s.root_width, s.root_height))
                        .map(centered_float_rect)
                } else if floating
                    && !dock
                    && !shell_window
                    && (transient_for != 0 || (g.x < 48 && g.y < 48))
                {
                    // Dialogs and fixed-size pop-ups open in the middle of the screen, not
                    // wherever the toolkit left them (often the top-left corner).
                    s.monitors
                        .iter()
                        .find(|m| m.name == assigned_monitor)
                        .map(|m| monitor_workarea(m, &s.docks, s.root_width, s.root_height))
                        .map(|area| centered_rect_of(area, g.width as u32, g.height as u32))
                } else {
                    None
                };
                if let Some(rect) = placed {
                    let _ = conn.configure_window(
                        e.window,
                        &ConfigureWindowAux::new()
                            .x(rect.x)
                            .y(rect.y)
                            .width(rect.width)
                            .height(rect.height),
                    );
                }
                let initial = placed.unwrap_or(mrx_core::layout::Rect {
                    x: g.x as i32,
                    y: g.y as i32,
                    width: g.width as u32,
                    height: g.height as u32,
                });
                s.clients.insert(
                    e.window,
                    WindowInfo {
                        id: e.window,
                        title,
                        class: read_wm_class(&conn, e.window),
                        workspace: ws,
                        monitor: assigned_monitor,
                        x: initial.x,
                        y: initial.y,
                        width: initial.width,
                        height: initial.height,
                        focused: !dock,
                        floating,
                        urgent: read_urgent_hint(&conn, e.window),
                        dock,
                        above: shell_window,
                        transient_for,
                        modal,
                        ..Default::default()
                    },
                );
                if s.next_slot == 0 {
                    s.next_slot = 1 << 32;
                }
                s.next_slot += 1;
                let slot = s.next_slot;
                s.slots.insert(e.window, slot);
                s.bsp_hint.set(previous_focus);
                // Dwindle splits the focused window's tile: the new window is placed right
                // after it in the order, so its tile is the one that gets halved.
                if !dock
                    && !floating
                    && s.settings.window.layout == "dwindle"
                    && previous_focus.is_some_and(|id| s.slots.contains_key(&id))
                {
                    let focus = previous_focus.unwrap_or_default();
                    let (workspace, monitor) = (ws, s.clients[&e.window].monitor.clone());
                    let mut order: Vec<Window> = s
                        .clients
                        .values()
                        .filter(|c| {
                            c.id != e.window
                                && !c.dock
                                && !c.floating
                                && c.workspace == workspace
                                && c.monitor == monitor
                        })
                        .map(|c| c.id)
                        .collect();
                    order.sort_by_key(|id| {
                        (s.slots.get(id).copied().unwrap_or(u64::from(*id)), *id)
                    });
                    let at = order
                        .iter()
                        .position(|id| *id == focus)
                        .map_or(order.len(), |i| i + 1);
                    order.insert(at, e.window);
                    for (index, id) in order.iter().enumerate() {
                        s.slots
                            .insert(*id, (1u64 << 32) + 1024 + (index as u64) * 1024);
                    }
                    s.next_slot = s
                        .next_slot
                        .max((1u64 << 32) + 1024 + (order.len() as u64) * 1024);
                }
                let _ = conn.change_window_attributes(
                    e.window,
                    &ChangeWindowAttributesAux::new()
                        .event_mask(EventMask::PROPERTY_CHANGE | EventMask::ENTER_WINDOW),
                );
                if !dock {
                    grab_client_buttons(&conn, e.window);
                }
                if is_dock_window(&conn, e.window, net_wm_window_type, net_wm_window_type_dock) {
                    if let Some(strut) =
                        read_dock_strut(&conn, e.window, net_wm_strut_partial, net_wm_strut)
                    {
                        s.docks.insert(e.window, strut);
                    }
                }
                if !dock {
                    let focus_target = modal_focus_target(&s, e.window);
                    for client in s.clients.values_mut() {
                        client.focused = client.id == focus_target;
                    }
                    if let Err(error) =
                        focus_client(&conn, focus_target, wm_protocols, wm_take_focus)
                    {
                        warn!(window=focus_target,%error,"ICCCM focus negotiation failed");
                    }
                    let _ = conn.change_property32(
                        xproto::PropMode::REPLACE,
                        root,
                        net_active_window,
                        AtomEnum::WINDOW,
                        &[focus_target],
                    );
                } else {
                    let _ = conn.change_property32(
                        xproto::PropMode::REPLACE,
                        e.window,
                        desktop,
                        AtomEnum::CARDINAL,
                        &[u32::MAX],
                    );
                    if let Err(error) = publish_workarea(&conn, root, net_workarea, &s) {
                        warn!(%error,"failed to publish workarea for mapped dock");
                    }
                }
                let _ = set_wm_state(&conn, e.window, wm_state, 1);
                if !dock {
                    let _ = conn.change_property32(
                        xproto::PropMode::REPLACE,
                        e.window,
                        desktop,
                        AtomEnum::CARDINAL,
                        &[ws - 1],
                    );
                }
                restack_managed_clients(&conn, &s);
                if let Err(error) =
                    publish_client_lists(&conn, root, clientlist, clientlist_stacking, &s)
                {
                    warn!(%error,"failed to publish EWMH client lists");
                }
                arrange(&conn, root, &s);
                if let Err(error) = conn.map_window(e.window) {
                    warn!(window=e.window,%error,"failed to map requested client");
                }
            }
            Some(Event::MapNotify(e)) if e.override_redirect => {
                let is_edge = conn
                    .get_property(false, e.window, AtomEnum::WM_NAME, AtomEnum::ANY, 0, 16)
                    .ok()
                    .and_then(|cookie| cookie.reply().ok())
                    .is_some_and(|reply| reply.value.starts_with(b"MRX Edge "));
                if is_edge {
                    let _ = conn.change_window_attributes(
                        e.window,
                        &ChangeWindowAttributesAux::new().event_mask(
                            EventMask::ENTER_WINDOW
                                | EventMask::LEAVE_WINDOW
                                | EventMask::STRUCTURE_NOTIFY,
                        ),
                    );
                    edge_windows.insert(e.window);
                }
            }
            Some(Event::LeaveNotify(e)) if edge_windows.contains(&e.event) => {
                rail_inside = false;
                if rail_hover {
                    rail_hover = false;
                    for code in keymap.space_codes() {
                        let _ = conn.ungrab_key(*code, root, ModMask::ANY);
                    }
                }
            }
            Some(Event::EnterNotify(e)) if edge_windows.contains(&e.event) => {
                rail_inside = true;
                rail_hover = rearm_rail(&conn, root, &keymap, e.event, rail_inside, rail_hover);
            }
            Some(Event::ConfigureNotify(e)) if edge_windows.contains(&e.window) => {
                // The rail is a narrow trigger strip that widens into the panel while the pointer
                // stays where it is, so arming has to follow the size, not only the entry.
                rail_hover = rearm_rail(&conn, root, &keymap, e.window, rail_inside, rail_hover);
            }
            Some(Event::UnmapNotify(e)) if edge_windows.remove(&e.window) => {
                rail_inside = false;
                if rail_hover {
                    rail_hover = false;
                    for code in keymap.space_codes() {
                        let _ = conn.ungrab_key(*code, root, ModMask::ANY);
                    }
                }
            }
            Some(Event::UnmapNotify(e)) => {
                let mut s = state.lock().unwrap();
                let dock_removed = s.docks.remove(&e.window).is_some();
                // The WM hides windows itself when workspaces change. Those unmaps are reported back
                // later, possibly after the window was shown again (a quick switch, or a move that
                // follows the window). Only a window that is really unmapped now has withdrawn.
                let still_mapped = conn
                    .get_window_attributes(e.window)
                    .ok()
                    .and_then(|c| c.reply().ok())
                    .is_some_and(|a| a.map_state == xproto::MapState::VIEWABLE);
                // An application hiding its own window also sends a synthetic UnmapNotify
                // (ICCCM 4.1.4). That is a withdrawal on any workspace, so a window closed to
                // the tray does not come back when its workspace is shown again.
                let withdrawn = e.response_type & 0x80 != 0;
                let removed = !still_mapped
                    && s.clients.get(&e.window).is_some_and(|w| {
                        withdrawn
                            || (!w.minimized
                                && (w.dock || w.workspace == active_workspace_for(&s, &w.monitor)))
                    });
                if removed {
                    s.clients.remove(&e.window);
                    force_float(e.window, false);
                    s.slots.remove(&e.window);
                    s.size_hints.remove(&e.window);
                    s.restore_geometry.remove(&e.window);
                    s.client_order.retain(|id| *id != e.window);
                    let _ = set_wm_state(&conn, e.window, wm_state, 0);
                    if let Err(error) =
                        publish_client_lists(&conn, root, clientlist, clientlist_stacking, &s)
                    {
                        warn!(%error,"failed to publish EWMH client lists");
                    }
                    focus_most_recent(
                        &conn,
                        root,
                        &mut s,
                        wm_protocols,
                        wm_take_focus,
                        net_active_window,
                    );
                }
                restack_managed_clients(&conn, &s);
                if dock_removed {
                    let _ = publish_workarea(&conn, root, net_workarea, &s);
                }
                arrange(&conn, root, &s);
            }
            Some(Event::DestroyNotify(e)) => {
                info!(window = e.window, "received X11 DestroyNotify");
                let mut s = state.lock().unwrap();
                s.clients.remove(&e.window);
                s.slots.remove(&e.window);
                s.size_hints.remove(&e.window);
                s.restore_geometry.remove(&e.window);
                s.docks.remove(&e.window);
                s.client_order.retain(|id| *id != e.window);
                let _ = publish_workarea(&conn, root, net_workarea, &s);
                if let Err(error) =
                    publish_client_lists(&conn, root, clientlist, clientlist_stacking, &s)
                {
                    warn!(%error,"failed to publish EWMH client lists");
                }
                focus_most_recent(
                    &conn,
                    root,
                    &mut s,
                    wm_protocols,
                    wm_take_focus,
                    net_active_window,
                );
                restack_managed_clients(&conn, &s);
                arrange(&conn, root, &s);
            }
            Some(Event::ConfigureRequest(e)) => {
                let managed = state.lock().unwrap().clients.get(&e.window).cloned();
                if let Some(window) = managed {
                    if window.floating
                        && !window.fullscreen
                        && is_mirror(&window.class, &window.title)
                    {
                        let mut s = state.lock().unwrap();
                        let area = s
                            .monitors
                            .iter()
                            .find(|m| m.name == window.monitor)
                            .map(|m| monitor_workarea(m, &s.docks, s.root_width, s.root_height));
                        let old = mrx_core::layout::Rect {
                            x: window.x,
                            y: window.y,
                            width: window.width,
                            height: window.height,
                        };
                        let width = if e.value_mask.contains(xproto::ConfigWindow::WIDTH) {
                            u32::from(e.width)
                        } else {
                            window.width
                        };
                        let height = if e.value_mask.contains(xproto::ConfigWindow::HEIGHT) {
                            u32::from(e.height)
                        } else {
                            window.height
                        };
                        let rect = match area {
                            Some(area) if (width, height) != (old.width, old.height) => {
                                mirror_resized(area, old, width, height)
                            }
                            _ => old,
                        };
                        let _ = conn.configure_window(
                            e.window,
                            &ConfigureWindowAux::new()
                                .x(rect.x)
                                .y(rect.y)
                                .width(rect.width)
                                .height(rect.height),
                        );
                        if rect == old {
                            send_configure_notify(&conn, e.window);
                        }
                        if let Some(client) = s.clients.get_mut(&e.window) {
                            client.x = rect.x;
                            client.y = rect.y;
                            client.width = rect.width;
                            client.height = rect.height;
                        }
                        restack_managed_clients(&conn, &s);
                    } else if window.floating && !window.fullscreen {
                        let aux = ConfigureWindowAux::from_configure_request(&e);
                        let _ = conn.configure_window(e.window, &aux);
                        let mut s = state.lock().unwrap();
                        // Keep the stored geometry current so a later arrange does not undo the request.
                        if let Some(client) = s.clients.get_mut(&e.window) {
                            if e.value_mask.contains(xproto::ConfigWindow::X) {
                                client.x = e.x.into();
                            }
                            if e.value_mask.contains(xproto::ConfigWindow::Y) {
                                client.y = e.y.into();
                            }
                            if e.value_mask.contains(xproto::ConfigWindow::WIDTH) {
                                client.width = e.width.into();
                            }
                            if e.value_mask.contains(xproto::ConfigWindow::HEIGHT) {
                                client.height = e.height.into();
                            }
                        }
                        restack_managed_clients(&conn, &s);
                    } else {
                        send_configure_notify(&conn, e.window);
                        let s = state.lock().unwrap();
                        arrange(&conn, root, &s);
                    }
                } else {
                    let aux = ConfigureWindowAux::from_configure_request(&e);
                    let _ = conn.configure_window(e.window, &aux);
                }
            }
            Some(Event::KeyPress(e)) => {
                let key = e.detail;
                if rail_hover && keymap.space_codes().contains(&key) {
                    let _ = conn.ungrab_keyboard(CURRENT_TIME);
                    shortcuts::run_args("mrx-media", &["play-pause"]);
                } else if keymap.is_super(key) {
                    super_tap.press(Instant::now());
                } else {
                    super_tap.other_input();
                    if let Some(action) = keymap.lookup(key, u16::from(e.state)) {
                        use input::KeyAction;
                        // The grab lasts while keys are held and would stop a popup or
                        // region selector from taking the keyboard, so end it now.
                        if matches!(
                            action,
                            KeyAction::Launcher
                                | KeyAction::Shell(_)
                                | KeyAction::Screenshot { .. }
                                | KeyAction::Lock
                                | KeyAction::Run(_)
                                | KeyAction::Toggle(..)
                                | KeyAction::Terminal
                        ) {
                            let _ = conn.ungrab_keyboard(CURRENT_TIME);
                            let _ = conn.flush();
                        }
                        match action {
                            KeyAction::Terminal => shortcuts::open_terminal(),
                            KeyAction::Launcher => request_shell(&state, "launcher"),
                            KeyAction::Shell(name) => request_shell(&state, name),
                            KeyAction::Run(program) => shortcuts::run(program),
                            KeyAction::RunArgs(program, args) => shortcuts::run_args(program, args),
                            KeyAction::Toggle(class, program, args) => {
                                let open = {
                                    let s = state.lock().unwrap();
                                    s.clients
                                        .values()
                                        .find(|c| c.class.eq_ignore_ascii_case(class))
                                        .map(|c| c.id)
                                };
                                match open {
                                    Some(id) => {
                                        if let Err(e) =
                                            request_close(&conn, id, wm_protocols, wm_delete)
                                        {
                                            warn!(error=%e,"polite close failed")
                                        }
                                    }
                                    None => {
                                        if is_floating_class(class) {
                                            expect_floating_window();
                                        }
                                        shortcuts::run_args(program, args)
                                    }
                                }
                            }
                            KeyAction::Screenshot { region } => {
                                let flash = state.lock().unwrap().compositor.clone();
                                shortcuts::screenshot(region, move || {
                                    if let Some(handle) = flash {
                                        handle.flash();
                                    }
                                });
                            }
                            KeyAction::Lock => {
                                last_lock_start = Instant::now();
                                lock_screen(&mut locker)
                            }
                            KeyAction::Workspace(n) => {
                                let mut s = state.lock().unwrap();
                                for w in s.clients.values_mut() {
                                    w.focused = false;
                                }
                                switch_focused_workspace(
                                    &conn,
                                    root,
                                    &mut s,
                                    n,
                                    None,
                                    workspace_atoms,
                                );
                            }
                            KeyAction::WorkspaceStep(delta) => {
                                let mut s = state.lock().unwrap();
                                for w in s.clients.values_mut() {
                                    w.focused = false;
                                }
                                switch_focused_workspace(
                                    &conn,
                                    root,
                                    &mut s,
                                    0,
                                    Some(delta),
                                    workspace_atoms,
                                );
                            }
                            KeyAction::CloseWindow => {
                                let s = state.lock().unwrap();
                                if let Some(id) = focused_client_id(&s) {
                                    if let Err(e) =
                                        request_close(&conn, id, wm_protocols, wm_delete)
                                    {
                                        warn!(error=%e,"polite close failed")
                                    }
                                }
                            }
                            KeyAction::MoveToWorkspace(n) => {
                                let id = focused_client_id(&state.lock().unwrap());
                                // The view follows the window to its new workspace.
                                if let Some(id) = id {
                                    let _ = key_tx.send(Action::Move(id, n));
                                    wait::wake();
                                    let _ = key_tx.send(Action::Switch(n));
                                    wait::wake();
                                }
                            }
                            KeyAction::MoveStep(delta) => {
                                let (id, target) = {
                                    let s = state.lock().unwrap();
                                    (focused_client_id(&s), workspace_step_target(&s, delta))
                                };
                                if let Some(id) = id {
                                    let _ = key_tx.send(Action::Move(id, target));
                                    wait::wake();
                                    let _ = key_tx.send(Action::Switch(target));
                                    wait::wake();
                                }
                            }
                            KeyAction::FocusStep(delta) => {
                                let _ = key_tx.send(Action::FocusStep(delta));
                                wait::wake();
                            }
                            KeyAction::ToggleFloating => {
                                let id = focused_client_id(&state.lock().unwrap());
                                if let Some(id) = id {
                                    let _ = key_tx.send(Action::ToggleFloating(id));
                                    wait::wake();
                                }
                            }
                            KeyAction::CycleLayout => {
                                let _ = key_tx.send(Action::CycleLayout);
                                wait::wake();
                            }
                        }
                    }
                }
            }
            Some(Event::KeyRelease(e)) => {
                if keymap.is_super(e.detail) && super_tap.release(Instant::now()) {
                    let _ = conn.ungrab_keyboard(CURRENT_TIME);
                    let _ = conn.flush();
                    request_shell(&state, "launcher");
                    wait::wake();
                }
            }
            Some(Event::ButtonPress(e)) => {
                // Click to focus: raise and focus the client, then replay the click.
                super_tap.other_input();
                if u16::from(e.state) & input::SUPER != 0 && (e.detail == 4 || e.detail == 5) {
                    // Throttled so one burst of wheel notches moves one workspace.
                    if last_wheel.elapsed() >= Duration::from_millis(220) {
                        last_wheel = Instant::now();
                        let mut s = state.lock().unwrap();
                        for w in s.clients.values_mut() {
                            w.focused = false;
                        }
                        let delta = if e.detail == 4 { -1 } else { 1 };
                        switch_focused_workspace(
                            &conn,
                            root,
                            &mut s,
                            0,
                            Some(delta),
                            workspace_atoms,
                        );
                    }
                    let _ = conn.allow_events(xproto::Allow::ASYNC_POINTER, CURRENT_TIME);
                    let _ = conn.flush();
                    continue;
                }
                // Super + left button moves (a tile swaps places when dropped on another
                // tile); Super + right button resizes (a tile changes the split).
                if u16::from(e.state) & input::SUPER != 0 && (e.detail == 1 || e.detail == 3) {
                    let started = {
                        let mut s = state.lock().unwrap();
                        let target = modal_focus_target(&s, e.event);
                        let eligible = s.clients.get(&target).is_some_and(|w| {
                            !w.dock
                                && !w.minimized
                                && !w.fullscreen
                                && w.workspace == active_workspace_for(&s, &w.monitor)
                        });
                        if eligible {
                            let tiled = s.clients.get(&target).is_some_and(|w| !w.floating);
                            let geometry =
                                conn.get_geometry(target).ok().and_then(|c| c.reply().ok());
                            let _ = activate_client(
                                &conn,
                                root,
                                &mut s,
                                target,
                                wm_protocols,
                                wm_take_focus,
                                net_active_window,
                                true,
                            );
                            geometry.map(|g| PointerDrag {
                                window: target,
                                button: e.detail,
                                tiled,
                                start_x: e.root_x,
                                start_y: e.root_y,
                                origin: (g.x, g.y, g.width, g.height),
                                ratio: s.settings.window.master_ratio,
                                bsp_before: {
                                    let monitor = s
                                        .clients
                                        .get(&target)
                                        .map(|w| w.monitor.clone())
                                        .unwrap_or_default();
                                    let key = (monitor.clone(), active_workspace_for(&s, &monitor));
                                    s.bsp
                                        .borrow()
                                        .get(&key)
                                        .filter(|t| t.contains(target))
                                        .map(|t| (key, t.clone()))
                                },
                            })
                        } else {
                            None
                        }
                    };
                    if let Some(started) = started {
                        let grabbed = conn
                            .grab_pointer(
                                false,
                                root,
                                EventMask::BUTTON_RELEASE | EventMask::POINTER_MOTION,
                                GrabMode::ASYNC,
                                GrabMode::ASYNC,
                                x11rb::NONE,
                                x11rb::NONE,
                                CURRENT_TIME,
                            )
                            .ok()
                            .and_then(|c| c.reply().ok())
                            .is_some_and(|r| r.status == xproto::GrabStatus::SUCCESS);
                        // The click was consumed by the drag: nothing is replayed.
                        let _ = conn.allow_events(xproto::Allow::ASYNC_POINTER, CURRENT_TIME);
                        let _ = conn.flush();
                        if grabbed {
                            drag = Some(started);
                            continue;
                        }
                    }
                }
                {
                    let mut s = state.lock().unwrap();
                    let target = modal_focus_target(&s, e.event);
                    let eligible = s.clients.get(&target).is_some_and(|w| {
                        !w.dock
                            && !w.minimized
                            && w.workspace == active_workspace_for(&s, &w.monitor)
                    });
                    if eligible {
                        match activate_client(
                            &conn,
                            root,
                            &mut s,
                            target,
                            wm_protocols,
                            wm_take_focus,
                            net_active_window,
                            true,
                        ) {
                            Ok(()) => {
                                let _ = publish_client_lists(
                                    &conn,
                                    root,
                                    clientlist,
                                    clientlist_stacking,
                                    &s,
                                );
                            }
                            Err(error) => warn!(window=target,%error,"click-to-focus failed"),
                        }
                    }
                }
                let _ = conn.allow_events(xproto::Allow::REPLAY_POINTER, CURRENT_TIME);
                let _ = conn.flush();
            }
            Some(Event::MotionNotify(e)) if drag.is_some() => {
                let (px, py) = (e.root_x, e.root_y);
                let throttled = drag.as_ref().is_some_and(|d| d.button != 1)
                    && last_resize.elapsed() < Duration::from_millis(14);
                if !throttled {
                    last_resize = Instant::now();
                }
                if let Some(d) = drag.as_ref().filter(|_| !throttled) {
                    let (dx, dy) = (
                        i32::from(px) - i32::from(d.start_x),
                        i32::from(py) - i32::from(d.start_y),
                    );
                    let (ox, oy, ow, oh) = d.origin;
                    if d.button == 1 {
                        // Follow the pointer; a tile returns to its slot when dropped.
                        let _ = conn.configure_window(
                            d.window,
                            &ConfigureWindowAux::new()
                                .x(i32::from(ox) + dx)
                                .y(i32::from(oy) + dy)
                                .stack_mode(xproto::StackMode::ABOVE),
                        );
                    } else if d.tiled && d.bsp_before.is_some() {
                        // Dwindle: move just the edge(s) nearest to where the grab began.
                        let s = state.lock().unwrap();
                        if let Some((key, before)) = d.bsp_before.as_ref() {
                            let area = tiling_area_for(&s, &key.0);
                            let gap = s.settings.appearance.gaps;
                            let left = i32::from(d.start_x) < i32::from(ox) + i32::from(ow) / 2;
                            let top = i32::from(d.start_y) < i32::from(oy) + i32::from(oh) / 2;
                            let mut tree = before.clone();
                            tree.resize(d.window, bsp_area(area, gap), gap, (left, top), (dx, dy));
                            s.bsp.borrow_mut().insert(key.clone(), tree);
                        }
                        arrange(&conn, root, &s);
                    } else if d.tiled {
                        let mut s = state.lock().unwrap();
                        let width = s
                            .monitors
                            .iter()
                            .find(|m| m.focused)
                            .map_or(1920, |m| m.width)
                            .max(1) as f32;
                        s.settings.window.master_ratio =
                            (d.ratio + dx as f32 / width).clamp(0.2, 0.8);
                        arrange(&conn, root, &s);
                    } else {
                        let _ = conn.configure_window(
                            d.window,
                            &ConfigureWindowAux::new()
                                .width((i32::from(ow) + dx).max(80) as u32)
                                .height((i32::from(oh) + dy).max(60) as u32),
                        );
                    }
                    let _ = conn.flush();
                }
            }
            Some(Event::ButtonRelease(e)) if drag.is_some() => {
                let _ = conn.ungrab_pointer(CURRENT_TIME);
                if let Some(d) = drag.take() {
                    let mut s = state.lock().unwrap();
                    if d.button != 1 && !d.tiled {
                        // The last pointer position always lands, even if it was throttled.
                        let (_, _, ow, oh) = d.origin;
                        let _ = conn.configure_window(
                            d.window,
                            &ConfigureWindowAux::new()
                                .width(
                                    (i32::from(ow) + i32::from(e.root_x) - i32::from(d.start_x))
                                        .max(80) as u32,
                                )
                                .height(
                                    (i32::from(oh) + i32::from(e.root_y) - i32::from(d.start_y))
                                        .max(60) as u32,
                                ),
                        );
                    }
                    if d.button == 1 && d.tiled {
                        // The tile under the pointer, other than the dragged one.
                        let target = s
                            .clients
                            .values()
                            .filter(|w| {
                                w.id != d.window
                                    && !w.dock
                                    && !w.minimized
                                    && !w.floating
                                    && !w.fullscreen
                                    && w.workspace == active_workspace_for(&s, &w.monitor)
                            })
                            .map(|w| w.id)
                            .find(|id| {
                                conn.get_geometry(*id)
                                    .ok()
                                    .and_then(|c| c.reply().ok())
                                    .is_some_and(|g| {
                                        let (x, y) = (i32::from(e.root_x), i32::from(e.root_y));
                                        x >= i32::from(g.x)
                                            && x < i32::from(g.x) + i32::from(g.width)
                                            && y >= i32::from(g.y)
                                            && y < i32::from(g.y) + i32::from(g.height)
                                    })
                            });
                        if let Some(other) = target {
                            let a = s
                                .slots
                                .get(&d.window)
                                .copied()
                                .unwrap_or(u64::from(d.window));
                            let b = s.slots.get(&other).copied().unwrap_or(u64::from(other));
                            s.slots.insert(d.window, b);
                            s.slots.insert(other, a);
                            for tree in s.bsp.borrow_mut().values_mut() {
                                if tree.contains(d.window) && tree.contains(other) {
                                    tree.swap(d.window, other);
                                }
                            }
                        }
                    }
                    arrange(&conn, root, &s);
                    let _ = conn.flush();
                }
            }
            Some(Event::ClientMessage(e)) => {
                let data = e.data.as_data32();
                if e.type_ == net_close {
                    let target = e.window;
                    if target != 0 && target != root {
                        if let Err(err) = request_close(&conn, target, wm_protocols, wm_delete) {
                            warn!(window=target,error=%err,"EWMH close request failed");
                        }
                    }
                } else if e.type_ == net_active {
                    let requested = e.window;
                    let mut s = state.lock().unwrap();
                    let target = modal_focus_target(&s, requested);
                    let target_monitor = s.clients.get(&target).map(|w| w.monitor.clone());
                    if let Some(monitor) = target_monitor {
                        if s.clients.get(&target).is_some_and(|w| {
                            !w.dock && w.workspace == active_workspace_for(&s, &monitor)
                        }) {
                            if let Some(window) = s.clients.get_mut(&target) {
                                window.minimized = false;
                            }
                            let _ = set_wm_state(&conn, target, wm_state, 1);
                            let _ = set_atom_state(
                                &conn,
                                target,
                                net_wm_state,
                                net_wm_state_hidden,
                                false,
                            );
                            set_focused_monitor(&mut s, &monitor);
                            for w in s.clients.values_mut() {
                                w.focused = w.id == target;
                            }
                            let _ = conn.map_window(target);
                            s.client_order.retain(|id| *id != target);
                            s.client_order.push(target);
                            restack_managed_clients(&conn, &s);
                            if let Err(error) =
                                focus_client(&conn, target, wm_protocols, wm_take_focus)
                            {
                                warn!(window=target,%error,"ICCCM focus negotiation failed");
                            }
                            let _ = conn.change_property32(
                                xproto::PropMode::REPLACE,
                                root,
                                net_active_window,
                                AtomEnum::WINDOW,
                                &[target],
                            );
                        }
                    }
                } else if e.type_ == wm_change_state {
                    let target = e.window;
                    let minimize = data[0] == 3;
                    let mut s = state.lock().unwrap();
                    let visible = s.clients.get(&target).is_some_and(|w| {
                        !w.dock && w.workspace == active_workspace_for(&s, &w.monitor)
                    });
                    if let Some(window) = s.clients.get_mut(&target) {
                        window.minimized = minimize;
                        if minimize {
                            window.focused = false;
                        }
                    }
                    if minimize {
                        let _ = conn.unmap_window(target);
                        let _ = set_wm_state(&conn, target, wm_state, 3);
                        let _ =
                            set_atom_state(&conn, target, net_wm_state, net_wm_state_hidden, true);
                        focus_most_recent(
                            &conn,
                            root,
                            &mut s,
                            wm_protocols,
                            wm_take_focus,
                            net_active_window,
                        );
                    } else if visible {
                        let _ = conn.map_window(target);
                        let _ = set_wm_state(&conn, target, wm_state, 1);
                        let _ =
                            set_atom_state(&conn, target, net_wm_state, net_wm_state_hidden, false);
                    } else {
                        let _ = set_wm_state(&conn, target, wm_state, 1);
                        let _ =
                            set_atom_state(&conn, target, net_wm_state, net_wm_state_hidden, true);
                    }
                    arrange(&conn, root, &s);
                } else if e.type_ == net_wm_state {
                    // EWMH action: 0=remove, 1=add, 2=toggle. State atoms are adopted
                    // before mapping and then updated through this client-message path.
                    let action = data[0];
                    let first = data[1];
                    let second = data[2];
                    for atom in [first, second].into_iter().filter(|a| *a != 0) {
                        if atom == net_wm_state_maximized_horz
                            || atom == net_wm_state_maximized_vert
                        {
                            let mut s = state.lock().unwrap();
                            let Some(client) = s.clients.get(&e.window) else {
                                continue;
                            };
                            if client.fullscreen {
                                continue;
                            }
                            let old_h = client.maximized_horz;
                            let old_v = client.maximized_vert;
                            let was_floating = client.floating;
                            let monitor_name = client.monitor.clone();
                            let current = conn
                                .get_geometry(e.window)
                                .ok()
                                .and_then(|cookie| cookie.reply().ok());
                            let current_rect = current
                                .as_ref()
                                .map(|g| mrx_core::layout::Rect {
                                    x: g.x as i32,
                                    y: g.y as i32,
                                    width: g.width as u32,
                                    height: g.height as u32,
                                })
                                .unwrap_or(mrx_core::layout::Rect {
                                    x: client.x,
                                    y: client.y,
                                    width: client.width,
                                    height: client.height,
                                });
                            let area = s
                                .monitors
                                .iter()
                                .find(|m| m.name == monitor_name)
                                .map(|m| monitor_workarea(m, &s.docks, s.root_width, s.root_height))
                                .unwrap_or(mrx_core::layout::Rect {
                                    x: 0,
                                    y: 0,
                                    width: s.root_width.max(1),
                                    height: s.root_height.max(1),
                                });
                            let requested = if atom == net_wm_state_maximized_horz {
                                old_h
                            } else {
                                old_v
                            };
                            let enable = match action {
                                0 => false,
                                1 => true,
                                2 => !requested,
                                _ => requested,
                            };
                            let (next_h, next_v) = if atom == net_wm_state_maximized_horz {
                                (enable, old_v)
                            } else {
                                (old_h, enable)
                            };
                            if next_h || next_v {
                                s.restore_geometry
                                    .entry(e.window)
                                    .or_insert((current_rect, was_floating));
                                let (original, _) = s
                                    .restore_geometry
                                    .get(&e.window)
                                    .cloned()
                                    .unwrap_or((current_rect, was_floating));
                                let target = maximized_rect(original, area, next_h, next_v);
                                if let Some(window) = s.clients.get_mut(&e.window) {
                                    window.maximized_horz = next_h;
                                    window.maximized_vert = next_v;
                                    window.floating = true;
                                    window.x = target.x;
                                    window.y = target.y;
                                    window.width = target.width;
                                    window.height = target.height;
                                }
                                let _ = conn.configure_window(
                                    e.window,
                                    &ConfigureWindowAux::new()
                                        .x(target.x)
                                        .y(target.y)
                                        .width(target.width)
                                        .height(target.height),
                                );
                            } else {
                                let (original, original_floating) = s
                                    .restore_geometry
                                    .remove(&e.window)
                                    .unwrap_or((current_rect, was_floating));
                                if let Some(window) = s.clients.get_mut(&e.window) {
                                    window.maximized_horz = false;
                                    window.maximized_vert = false;
                                    window.floating = original_floating;
                                    window.x = original.x;
                                    window.y = original.y;
                                    window.width = original.width;
                                    window.height = original.height;
                                }
                                let _ = conn.configure_window(
                                    e.window,
                                    &ConfigureWindowAux::new()
                                        .x(original.x)
                                        .y(original.y)
                                        .width(original.width)
                                        .height(original.height)
                                        .border_width(s.settings.appearance.border_width),
                                );
                            }
                            let _ = set_atom_state(
                                &conn,
                                e.window,
                                net_wm_state,
                                net_wm_state_maximized_horz,
                                next_h,
                            );
                            let _ = set_atom_state(
                                &conn,
                                e.window,
                                net_wm_state,
                                net_wm_state_maximized_vert,
                                next_v,
                            );
                            arrange(&conn, root, &s);
                        } else if atom == net_wm_state_above || atom == net_wm_state_below {
                            let mut s = state.lock().unwrap();
                            let Some(client) = s.clients.get(&e.window) else {
                                continue;
                            };
                            let old_above = client.above;
                            let old_below = client.below;
                            let requested = if atom == net_wm_state_above {
                                old_above
                            } else {
                                old_below
                            };
                            let enable = match action {
                                0 => false,
                                1 => true,
                                2 => !requested,
                                _ => requested,
                            };
                            let (next_above, next_below) = if atom == net_wm_state_above {
                                (enable, if enable { false } else { old_below })
                            } else {
                                (if enable { false } else { old_above }, enable)
                            };
                            if let Some(window) = s.clients.get_mut(&e.window) {
                                window.above = next_above;
                                window.below = next_below;
                            }
                            let _ = set_atom_state(
                                &conn,
                                e.window,
                                net_wm_state,
                                net_wm_state_above,
                                next_above,
                            );
                            let _ = set_atom_state(
                                &conn,
                                e.window,
                                net_wm_state,
                                net_wm_state_below,
                                next_below,
                            );
                            if next_above {
                                let _ = conn.configure_window(
                                    e.window,
                                    &ConfigureWindowAux::new().stack_mode(xproto::StackMode::ABOVE),
                                );
                            } else if next_below {
                                let _ = conn.configure_window(
                                    e.window,
                                    &ConfigureWindowAux::new().stack_mode(xproto::StackMode::BELOW),
                                );
                            }
                            restack_managed_clients(&conn, &s);
                            let _ = publish_client_lists(
                                &conn,
                                root,
                                clientlist,
                                clientlist_stacking,
                                &s,
                            );
                        } else if atom == net_wm_state_modal {
                            let mut s = state.lock().unwrap();
                            let old = s.clients.get(&e.window).is_some_and(|client| client.modal);
                            let enable = match action {
                                0 => false,
                                1 => true,
                                2 => !old,
                                _ => old,
                            };
                            if let Some(client) = s.clients.get_mut(&e.window) {
                                client.modal = enable;
                            }
                            let _ = set_atom_state(
                                &conn,
                                e.window,
                                net_wm_state,
                                net_wm_state_modal,
                                enable,
                            );
                            if enable {
                                for client in s.clients.values_mut() {
                                    client.focused = false;
                                }
                                let target = modal_focus_target(&s, e.window);
                                if let Some(client) = s.clients.get_mut(&target) {
                                    client.focused = true;
                                }
                                if let Err(error) =
                                    focus_client(&conn, target, wm_protocols, wm_take_focus)
                                {
                                    warn!(window=target,%error,"modal dialog focus negotiation failed");
                                }
                                let _ = conn.change_property32(
                                    xproto::PropMode::REPLACE,
                                    root,
                                    net_active_window,
                                    AtomEnum::WINDOW,
                                    &[target],
                                );
                            } else {
                                focus_most_recent(
                                    &conn,
                                    root,
                                    &mut s,
                                    wm_protocols,
                                    wm_take_focus,
                                    net_active_window,
                                );
                            }
                        } else if atom == net_wm_state_hidden {
                            let mut s = state.lock().unwrap();
                            let Some(client) = s.clients.get(&e.window) else {
                                continue;
                            };
                            if client.dock {
                                continue;
                            }
                            let was_minimized = client.minimized;
                            let minimize = match action {
                                0 => false,
                                1 => true,
                                2 => !was_minimized,
                                _ => was_minimized,
                            };
                            let visible =
                                client.workspace == active_workspace_for(&s, &client.monitor);
                            if minimize != was_minimized {
                                if let Some(window) = s.clients.get_mut(&e.window) {
                                    window.minimized = minimize;
                                    if minimize {
                                        window.focused = false;
                                    }
                                }
                                if minimize {
                                    let _ = conn.unmap_window(e.window);
                                    let _ = set_wm_state(&conn, e.window, wm_state, 3);
                                    let _ = set_atom_state(
                                        &conn,
                                        e.window,
                                        net_wm_state,
                                        net_wm_state_hidden,
                                        true,
                                    );
                                    focus_most_recent(
                                        &conn,
                                        root,
                                        &mut s,
                                        wm_protocols,
                                        wm_take_focus,
                                        net_active_window,
                                    );
                                } else if visible {
                                    let _ = conn.map_window(e.window);
                                    let _ = set_wm_state(&conn, e.window, wm_state, 1);
                                    let _ = set_atom_state(
                                        &conn,
                                        e.window,
                                        net_wm_state,
                                        net_wm_state_hidden,
                                        false,
                                    );
                                } else {
                                    let _ = set_wm_state(&conn, e.window, wm_state, 1);
                                    let _ = set_atom_state(
                                        &conn,
                                        e.window,
                                        net_wm_state,
                                        net_wm_state_hidden,
                                        true,
                                    );
                                }
                                arrange(&conn, root, &s);
                            }
                        } else if atom == net_wm_state_fullscreen {
                            let geometry = conn
                                .get_geometry(e.window)
                                .ok()
                                .and_then(|cookie| cookie.reply().ok());
                            let mut s = state.lock().unwrap();
                            let monitor = s
                                .clients
                                .get(&e.window)
                                .and_then(|w| s.monitors.iter().find(|m| m.name == w.monitor))
                                .or_else(|| s.monitors.iter().find(|m| m.focused))
                                .or_else(|| s.monitors.first())
                                .map(|m| (m.x, m.y, m.width, m.height))
                                .unwrap_or((
                                    0,
                                    0,
                                    screen.width_in_pixels as u32,
                                    screen.height_in_pixels as u32,
                                ));
                            let border = s.settings.appearance.border_width;
                            if let Some(w) = s.clients.get_mut(&e.window) {
                                let enable = match action {
                                    0 => false,
                                    1 => true,
                                    2 => !w.fullscreen,
                                    _ => w.fullscreen,
                                };
                                if enable != w.fullscreen {
                                    if enable {
                                        if let Some(g) = geometry.as_ref() {
                                            w.x = g.x as i32;
                                            w.y = g.y as i32;
                                            w.width = g.width as u32;
                                            w.height = g.height as u32;
                                        }
                                    }
                                    w.fullscreen = enable;
                                    if enable {
                                        let aux = ConfigureWindowAux::new()
                                            .x(monitor.0)
                                            .y(monitor.1)
                                            .width(monitor.2)
                                            .height(monitor.3)
                                            .border_width(0);
                                        let _ = conn.configure_window(e.window, &aux);
                                    } else {
                                        let aux = ConfigureWindowAux::new()
                                            .x(w.x)
                                            .y(w.y)
                                            .width(w.width)
                                            .height(w.height)
                                            .border_width(border);
                                        let _ = conn.configure_window(e.window, &aux);
                                    }
                                    let _ = set_atom_state(
                                        &conn,
                                        e.window,
                                        net_wm_state,
                                        net_wm_state_fullscreen,
                                        enable,
                                    );
                                    restack_managed_clients(&conn, &s);
                                    arrange(&conn, root, &s);
                                }
                            }
                        }
                    }
                } else if e.type_ == desktop {
                    let target = e.window;
                    let requested = data[0];
                    // Source indication 1 is an application asking to move itself. Browsers
                    // remember the workspace of their last window and ask for it again, which
                    // sent a new Firefox back to workspace 1. Pagers (2) and tools still work.
                    if data[1] == 1 {
                        continue;
                    }
                    let mut s = state.lock().unwrap();
                    if requested != u32::MAX && requested < s.settings.workspace.count as u32 {
                        let ws = requested + 1;
                        let is_dock = s.clients.get(&target).is_some_and(|w| w.dock);
                        let minimized = s.clients.get(&target).is_some_and(|w| w.minimized);
                        let visible = s.clients.get(&target).is_some_and(|w| {
                            !w.dock && !w.minimized && ws == active_workspace_for(&s, &w.monitor)
                        });
                        if is_dock {
                            continue;
                        }
                        if let Some(w) = s.clients.get_mut(&target) {
                            w.workspace = ws;
                            let _ = conn.change_property32(
                                xproto::PropMode::REPLACE,
                                target,
                                desktop,
                                AtomEnum::CARDINAL,
                                &[requested],
                            );
                            if minimized {
                                let _ = set_wm_state(&conn, target, wm_state, 3);
                                let _ = set_atom_state(
                                    &conn,
                                    target,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    true,
                                );
                            } else if visible {
                                let _ = conn.map_window(target);
                                let _ = set_wm_state(&conn, target, wm_state, 1);
                                let _ = set_atom_state(
                                    &conn,
                                    target,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    false,
                                );
                            } else {
                                let _ = conn.unmap_window(target);
                                let _ = set_wm_state(&conn, target, wm_state, 1);
                                let _ = set_atom_state(
                                    &conn,
                                    target,
                                    net_wm_state,
                                    net_wm_state_hidden,
                                    true,
                                );
                            }
                        }
                        arrange(&conn, root, &s);
                    }
                } else if e.type_ == current {
                    let id = data[0].saturating_add(1);
                    let mut s = state.lock().unwrap();
                    if id >= 1 && id <= s.settings.workspace.count as u32 {
                        for w in s.clients.values_mut() {
                            w.focused = false;
                        }
                        switch_focused_workspace(&conn, root, &mut s, id, None, workspace_atoms);
                    }
                }
            }
            Some(_) => {}
            None => {
                // Sleep until X or an action wakes us; the timeout covers child
                // reaping, the locker check and the monitor safety-net refresh.
                conn.flush()?;
                wait::readable(
                    &[std::os::fd::AsRawFd::as_raw_fd(conn.stream()), wakeup.fd()],
                    Some(Duration::from_millis(100)),
                );
                wakeup.drain();
            }
        }
        if let Some(child) = locker.as_mut() {
            if !matches!(child.try_wait(), Ok(None)) {
                locker = None;
            }
        }
        // A locker that died while the marker file exists did not unlock: start it again.
        if locker.is_none()
            && should_restart_locker(lock_marker_exists(), last_lock_start.elapsed())
            && !locker_process_alive()
        {
            last_lock_start = Instant::now();
            lock_screen(&mut locker);
        }
        // Reap launched applications without blocking the WM event loop. Child
        // handles are polled alongside X11 events and completed records are bounded.
        {
            let mut s = state.lock().unwrap();
            let pids = s.process_children.keys().copied().collect::<Vec<_>>();
            for pid in pids {
                let result = match s.process_children.get_mut(&pid) {
                    Some(child) => child.try_wait(),
                    None => continue,
                };
                match result {
                    Ok(Some(status)) => {
                        s.process_children.remove(&pid);
                        if let Some(process) = s.processes.get_mut(&pid) {
                            process.status = "exited".into();
                            process.exit_code = status.code();
                        }
                    }
                    Ok(None) => {}
                    Err(error) => {
                        s.process_children.remove(&pid);
                        if let Some(process) = s.processes.get_mut(&pid) {
                            process.status = "error".into();
                            process.error = Some(error.to_string());
                        }
                    }
                }
            }
            while s.processes.len() > 128 {
                let oldest = s
                    .processes
                    .iter()
                    .filter(|(_, process)| process.status != "running")
                    .min_by_key(|(_, process)| process.started_at_unix_ms)
                    .map(|(pid, _)| *pid);
                if let Some(pid) = oldest {
                    s.processes.remove(&pid);
                } else {
                    break;
                }
            }
        }
        // Some X servers (including Xvfb) expose RandR 1.5 monitor-object changes
        // without delivering the expected notification to an already-running WM.
        // Reconcile at a low frequency as a safety net; only arrange when geometry
        // or monitor identity actually changes.
        // Shortcuts edited in Settings take effect without logging out.
        if last_shortcut_check.elapsed() >= Duration::from_secs(1) {
            last_shortcut_check = Instant::now();
            let stamp = std::fs::metadata(input::shortcuts_path())
                .and_then(|m| m.modified())
                .ok();
            if stamp != shortcuts_stamp {
                shortcuts_stamp = stamp;
                if let Ok(next) = build_keymap(&conn) {
                    for (code, mods) in keymap.grabs() {
                        for locks in [0u16, 2, 16, 18] {
                            let _ = conn.ungrab_key(code, root, ModMask::from(mods | locks));
                        }
                    }
                    for (code, mods) in next.grabs() {
                        grab_key_with(&conn, root, ModMask::from(mods), code);
                    }
                    keymap = next;
                    let _ = conn.flush();
                    info!("shortcuts reloaded");
                }
            }
        }
        if last_monitor_refresh.elapsed() >= Duration::from_millis(250) {
            let mut s = state.lock().unwrap();
            let width = s.root_width.min(u16::MAX as u32) as u16;
            let height = s.root_height.min(u16::MAX as u32) as u16;
            refresh_monitor_state(&conn, root, &mut s, width, height);
            last_monitor_refresh = std::time::Instant::now();
        }
        conn.flush()?;
    }
    // Remove WM-owned root properties before releasing SubstructureRedirect.
    // Check each request synchronously so the session supervisor cannot observe
    // a clean exit while the EWMH ownership marker is still queued on the server.
    for atom in [
        supported,
        current,
        count,
        clientlist,
        clientlist_stacking,
        net_active_window,
        net_workarea,
        net_desktop_names,
        net_viewport,
        net_geometry,
    ] {
        conn.delete_property(root, atom)?.check()?;
    }
    conn.destroy_window(check)?.check()?;
    // Delete the root marker after destroying its companion check window. This
    // ordering is important on nested X servers which may retain the old marker
    // while processing the window destruction and connection teardown.
    conn.delete_property(root, wmcheck)?.check()?;
    conn.flush()?;
    let _ = std::fs::remove_file(runtime_dir().join("mrx.sock"));
    info!("MRX X11 window manager stopped cleanly");
    Ok(())
}
fn refresh_monitor_state(
    conn: &RustConnection,
    root: Window,
    state: &mut State,
    width: u16,
    height: u16,
) {
    state.root_width = width as u32;
    state.root_height = height as u32;
    let discovered = discover_monitors(conn, root, width, height);
    let changed = discovered.len() != state.monitors.len()
        || discovered.iter().zip(&state.monitors).any(|(a, b)| {
            a.name != b.name
                || a.x != b.x
                || a.y != b.y
                || a.width != b.width
                || a.height != b.height
        });
    if !changed {
        return;
    }
    let old_focus = focused_monitor_name(state);
    let old_active = state.active_by_monitor.clone();
    let mut next = discovered;
    let mut active = BTreeMap::new();
    for monitor in &mut next {
        let id = old_active
            .get(&monitor.name)
            .copied()
            .unwrap_or(1)
            .clamp(1, state.settings.workspace.count.max(1) as u32);
        monitor.active_workspace = id;
        active.insert(monitor.name.clone(), id);
    }
    let names: std::collections::BTreeSet<String> = next.iter().map(|m| m.name.clone()).collect();
    let fallback = next
        .iter()
        .find(|m| m.name == old_focus)
        .or_else(|| next.iter().find(|m| m.focused))
        .or_else(|| next.first())
        .cloned()
        .unwrap_or_default();
    for window in state.clients.values_mut() {
        if !names.contains(&window.monitor) {
            window.monitor = fallback.name.clone();
            window.workspace = active.get(&fallback.name).copied().unwrap_or(1);
            if window.floating {
                let max_x = fallback.x + fallback.width.saturating_sub(window.width) as i32;
                let max_y = fallback.y + fallback.height.saturating_sub(window.height) as i32;
                window.x = window.x.clamp(fallback.x, max_x.max(fallback.x));
                window.y = window.y.clamp(fallback.y, max_y.max(fallback.y));
                let _ = conn.configure_window(
                    window.id,
                    &ConfigureWindowAux::new().x(window.x).y(window.y),
                );
            }
        }
    }
    state.monitors = next;
    state.active_by_monitor = active;
    let focus = if names.contains(&old_focus) {
        old_focus
    } else {
        fallback.name.clone()
    };
    set_focused_monitor(state, &focus);
    info!(count=state.monitors.len(),names=?state.monitors.iter().map(|m|m.name.as_str()).collect::<Vec<_>>(),"RandR monitor topology refreshed");
    arrange(conn, root, state);
}

fn switch_monitor_workspace(
    conn: &RustConnection,
    root: Window,
    state: &mut State,
    monitor: &str,
    requested: u32,
    atoms: WorkspaceAtoms,
) {
    let count = state.settings.workspace.count.max(1) as u32;
    if !state.monitors.iter().any(|m| m.name == monitor) {
        return;
    }
    let id = requested.clamp(1, count);
    // Queued before any unmap is sent, so the compositor never draws a gap.
    start_slide(state, monitor, id);
    state.active_by_monitor.insert(monitor.to_owned(), id);
    set_focused_monitor(state, monitor);
    for window in state
        .clients
        .values()
        .filter(|w| w.monitor == monitor && !w.dock)
    {
        if window.minimized {
            continue;
        }
        if window.workspace == id {
            let _ = conn.map_window(window.id);
            let _ = set_wm_state(conn, window.id, atoms.wm_state, 1);
            let _ = set_atom_state(
                conn,
                window.id,
                atoms.net_wm_state,
                atoms.net_wm_state_hidden,
                false,
            );
        } else {
            let _ = conn.unmap_window(window.id);
            let _ = set_wm_state(conn, window.id, atoms.wm_state, 1);
            let _ = set_atom_state(
                conn,
                window.id,
                atoms.net_wm_state,
                atoms.net_wm_state_hidden,
                true,
            );
        }
    }
    let _ = conn.delete_property(root, atoms.net_active_window);
    let _ = conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        atoms.current,
        AtomEnum::CARDINAL,
        &[id - 1],
    );
    arrange(conn, root, state);
    // Never leave a workspace with nothing focused (that is what made a click necessary):
    // the window under the pointer gets focus, otherwise the most recent one.
    let under = conn
        .query_pointer(root)
        .ok()
        .and_then(|cookie| cookie.reply().ok())
        .map(|reply| reply.child);
    let usable = |state: &State, window: u32| {
        state
            .clients
            .get(&window)
            .is_some_and(|w| !w.dock && !w.minimized && w.monitor == monitor && w.workspace == id)
    };
    let target = under
        .filter(|window| usable(state, *window))
        .or_else(|| preferred_focus_client(state));
    if let Some(target) = target {
        let protocols = conn
            .intern_atom(false, b"WM_PROTOCOLS")
            .ok()
            .and_then(|c| c.reply().ok())
            .map(|r| r.atom);
        let take_focus = conn
            .intern_atom(false, b"WM_TAKE_FOCUS")
            .ok()
            .and_then(|c| c.reply().ok())
            .map(|r| r.atom);
        if let (Some(protocols), Some(take_focus)) = (protocols, take_focus) {
            let _ = focus_client(conn, target, protocols, take_focus);
        }
        for window in state.clients.values_mut() {
            window.focused = window.id == target;
        }
        let _ = conn.change_property32(
            xproto::PropMode::REPLACE,
            root,
            atoms.net_active_window,
            AtomEnum::WINDOW,
            &[target],
        );
    }
}

fn start_slide(state: &State, monitor: &str, id: u32) {
    let Some(handle) = &state.compositor else {
        return;
    };
    let from = active_workspace_for(state, monitor);
    let animation = &state.settings.animation;
    if from == id || !animation.enabled || animation.workspace_duration_ms == 0 {
        return;
    }
    let Some(info) = state.monitors.iter().find(|m| m.name == monitor) else {
        return;
    };
    let on = |workspace: u32| -> Vec<u32> {
        state
            .clients
            .values()
            .filter(|w| w.monitor == monitor && !w.dock && !w.minimized && w.workspace == workspace)
            .map(|w| w.id)
            .collect()
    };
    handle.slide(compositor::Slide {
        area: compositor::Area::new(info.x, info.y, info.width as i32, info.height as i32),
        direction: if id > from { 1 } else { -1 },
        outgoing: on(from),
        incoming: on(id),
        above: state.docks.keys().copied().collect(),
        duration: Duration::from_millis(animation.workspace_duration_ms),
    });
}

fn compositor_marker() -> PathBuf {
    runtime_dir().join("mrx-compositor.active")
}

/// If the built-in compositor stops with an error the windows keep working, just without
/// effects; the marker is removed so the shell knows.
fn compositor_stopped() {
    let _ = std::fs::remove_file(compositor_marker());
}

/// The built-in compositor always runs, unless MRX_COMPOSITOR=off (for a test session).
fn start_compositor(settings: &Settings) -> Option<compositor::Handle> {
    let _ = std::fs::remove_file(compositor_marker());
    if std::env::var("MRX_COMPOSITOR").is_ok_and(|v| v == "off" || v == "none") {
        return None;
    }
    let effects = compositor::Effects {
        animations: settings.animation.enabled,
        radius: settings.compositor.corner_radius.min(32) as i32,
        shadows: settings.compositor.shadows,
        blur: settings.compositor.blur,
    };
    match compositor::start(effects, compositor_stopped) {
        Ok(handle) => {
            let _ = std::fs::create_dir_all(runtime_dir());
            if let Err(error) = std::fs::write(compositor_marker(), b"mrx\n") {
                warn!(%error, "could not record that the built-in compositor is active");
            }
            Some(handle)
        }
        Err(error) => {
            warn!(error = %format!("{error:#}"), "built-in compositor unavailable; windows are shown without effects");
            None
        }
    }
}

fn switch_focused_workspace(
    conn: &RustConnection,
    root: Window,
    state: &mut State,
    requested: u32,
    relative: Option<i32>,
    atoms: WorkspaceAtoms,
) {
    let monitor = focused_monitor_name(state);
    let max = state.settings.workspace.count.max(1) as u32;
    let active = active_workspace_for(state, &monitor);
    let id = if let Some(delta) = relative {
        let next = active as i32 + delta;
        if state.settings.workspace.wrap {
            ((next - 1).rem_euclid(max as i32) + 1) as u32
        } else {
            next.clamp(1, max as i32) as u32
        }
    } else {
        requested.clamp(1, max)
    };
    switch_monitor_workspace(conn, root, state, &monitor, id, atoms);
}

fn arrange(conn: &RustConnection, _root: Window, s: &State) {
    LAST_LAYOUT_MS.store(now_ms(), std::sync::atomic::Ordering::Relaxed);
    use mrx_core::layout::{arrange as calculate, LayoutKind};
    let layout = LayoutKind::parse(&s.settings.window.layout).unwrap_or(LayoutKind::Dwindle);
    let fallback = s
        .monitors
        .iter()
        .find(|m| m.focused)
        .or_else(|| s.monitors.first())
        .cloned()
        .unwrap_or_default();
    let monitors = if s.monitors.is_empty() {
        vec![fallback]
    } else {
        s.monitors.clone()
    };
    for monitor in &monitors {
        let visible: Vec<&WindowInfo> = s
            .clients
            .values()
            .filter(|w| {
                w.workspace == active_workspace_for(s, &monitor.name)
                    && !w.dock
                    && !w.minimized
                    && !w.floating
                    && !w.fullscreen
                    && !w.maximized_horz
                    && !w.maximized_vert
                    && (w.monitor == monitor.name || (w.monitor.is_empty() && monitor.focused))
            })
            .collect();
        if visible.is_empty() {
            continue;
        }
        let mut visible = visible;
        visible.sort_by_key(|w| (s.slots.get(&w.id).copied().unwrap_or(u64::from(w.id)), w.id));
        let mut area = monitor_workarea(monitor, &s.docks, s.root_width, s.root_height);
        // The bar window is taller than the islands drawn in it (they float 6 px below the
        // screen edge). Tile from the visible edge of the bar so the gap under it matches
        // the gap between tiles instead of doubling it.
        if area.y > monitor.y + BAR_SHADOW_PX as i32 {
            area.y -= BAR_SHADOW_PX as i32;
            area.height += BAR_SHADOW_PX;
        }
        let rects = if layout == LayoutKind::Dwindle {
            let gap = s.settings.appearance.gaps;
            let inner = bsp_area(area, gap);
            let ids: Vec<u32> = visible.iter().map(|w| w.id).collect();
            let key = (monitor.name.clone(), active_workspace_for(s, &monitor.name));
            let mut trees = s.bsp.borrow_mut();
            let tree = trees.entry(key).or_default();
            tree.sync(&ids, s.bsp_hint.get(), inner, gap);
            let placed: BTreeMap<u32, mrx_core::layout::Rect> =
                tree.rects(inner, gap).into_iter().collect();
            ids.iter()
                .map(|id| placed.get(id).copied().unwrap_or(inner))
                .collect()
        } else {
            calculate(
                area,
                visible.len(),
                layout,
                s.settings.window.master_ratio,
                s.settings.appearance.gaps,
            )
        };
        for (window, rect) in visible.iter().zip(rects.iter()) {
            let constrained = constrain_rect(*rect, s.size_hints.get(&window.id));
            let aux = ConfigureWindowAux::new()
                .x(constrained.x)
                .y(constrained.y)
                .width(constrained.width)
                .height(constrained.height)
                .border_width(s.settings.appearance.border_width);
            if let Err(error) = conn.configure_window(window.id, &aux) {
                warn!(window = window.id, %error, "failed to apply window geometry");
            }
        }
    }
}

/// The tiling area inside the outer gap, as the other layouts compute it.
fn bsp_area(area: mrx_core::layout::Rect, gap: u32) -> mrx_core::layout::Rect {
    let g = gap
        .min(area.width.saturating_sub(1) / 2)
        .min(area.height.saturating_sub(1) / 2);
    mrx_core::layout::Rect {
        x: area.x.saturating_add(g as i32),
        y: area.y.saturating_add(g as i32),
        width: area.width.saturating_sub(g * 2).max(1),
        height: area.height.saturating_sub(g * 2).max(1),
    }
}

/// The tiling work area of the monitor a window is on, before the outer gap.
fn tiling_area_for(s: &State, monitor_name: &str) -> mrx_core::layout::Rect {
    let monitor = s
        .monitors
        .iter()
        .find(|m| m.name == monitor_name)
        .or_else(|| s.monitors.iter().find(|m| m.focused))
        .or_else(|| s.monitors.first())
        .cloned()
        .unwrap_or_default();
    let mut area = monitor_workarea(&monitor, &s.docks, s.root_width, s.root_height);
    if area.y > monitor.y + BAR_SHADOW_PX as i32 {
        area.y -= BAR_SHADOW_PX as i32;
        area.height += BAR_SHADOW_PX;
    }
    area
}

/// Stable managed-client order with protocol layer precedence:
/// BELOW < normal < ABOVE < dock < fullscreen. Within each layer, retain
/// the WM's client insertion order.
fn stacking_order(state: &State) -> Vec<u32> {
    let layer = |id: &u32| -> u8 {
        let Some(window) = state.clients.get(id) else {
            return 1;
        };
        // Tiled windows sit under floating ones, so a clicked tiled window
        // (monocle) never covers a dialog.
        if window.fullscreen {
            5
        } else if window.dock {
            4
        } else if window.above {
            3
        } else if window.below {
            0
        } else if window.floating {
            2
        } else {
            1
        }
    };
    let mut ids: Vec<u32> = state
        .client_order
        .iter()
        .copied()
        .filter(|id| state.clients.contains_key(id))
        .collect();
    ids.sort_by_key(|id| layer(id));
    ids
}

/// Reconcile the X server's managed-client order with EWMH layer requests.
/// Sibling-relative operations preserve the first managed client's relation
/// to unmanaged/override-redirect windows while enforcing the managed order.
fn restack_managed_clients(conn: &RustConnection, state: &State) {
    let order = stacking_order(state);
    for pair in order.windows(2) {
        let below = pair[0];
        let above = pair[1];
        if let Err(error) = conn.configure_window(
            above,
            &ConfigureWindowAux::new()
                .sibling(below)
                .stack_mode(xproto::StackMode::ABOVE),
        ) {
            warn!(window=above,sibling=below,%error,"failed to reconcile managed window stacking");
        }
    }
}

fn sync_effects(s: &State) {
    if let Some(handle) = &s.compositor {
        handle.set_effects(compositor::Effects {
            animations: s.settings.animation.enabled,
            radius: s.settings.compositor.corner_radius.min(32) as i32,
            shadows: s.settings.compositor.shadows,
            blur: s.settings.compositor.blur,
        });
    }
}

fn apply_setting(s: &mut State, key: &str, value: serde_json::Value) -> Result<()> {
    // Apply to a candidate copy first. Invalid values must never poison the
    // in-memory runtime state if validation or persistence fails.
    let mut candidate = s.settings.clone();
    match key {
        "animation.workspace_duration_ms" => {
            candidate.animation.workspace_duration_ms =
                value.as_u64().context("expected unsigned integer")?
        }
        "compositor.backend" => {
            candidate.compositor.backend = value.as_str().context("expected string")?.to_owned()
        }
        "animation.enabled" => {
            candidate.animation.enabled = value.as_bool().context("expected boolean")?
        }
        "appearance.gaps" => {
            candidate.appearance.gaps =
                u32::try_from(value.as_u64().context("expected non-negative integer")?)
                    .context("gaps value is too large")?
        }
        "appearance.border_width" => {
            candidate.appearance.border_width =
                u32::try_from(value.as_u64().context("expected non-negative integer")?)
                    .context("border width is too large")?
        }
        "appearance.panel_opacity" => {
            candidate.appearance.panel_opacity = value.as_f64().context("expected number")? as f32
        }
        "appearance.theme" => {
            candidate.appearance.theme = value.as_str().context("expected string")?.to_owned()
        }
        "appearance.wallpaper" => {
            candidate.appearance.wallpaper = value.as_str().context("expected string")?.to_owned()
        }
        "appearance.accent" => {
            candidate.appearance.accent = value.as_str().context("expected string")?.to_owned()
        }
        "compositor.shadows" => {
            candidate.compositor.shadows = value.as_bool().context("expected boolean")?
        }
        "compositor.blur" => {
            candidate.compositor.blur = value.as_bool().context("expected boolean")?
        }
        "compositor.corner_radius" => {
            candidate.compositor.corner_radius =
                u32::try_from(value.as_u64().context("expected non-negative integer")?)
                    .context("corner radius is too large")?
                    .min(32)
        }
        "window.layout" => {
            candidate.window.layout = value.as_str().context("expected string")?.to_owned()
        }
        "window.focus_follows_pointer" => {
            candidate.window.focus_follows_pointer = value.as_bool().context("expected boolean")?
        }
        "window.master_ratio" => {
            candidate.window.master_ratio = value.as_f64().context("expected number")? as f32
        }
        _ => anyhow::bail!("unknown or unsupported setting key: {key}"),
    }
    candidate.validate()?;
    candidate.save_atomic()?;
    s.settings = candidate;
    Ok(())
}

#[cfg(test)]
mod monitor_tests {
    use super::*;

    fn focus_test_state(enabled: bool) -> State {
        State {
            settings: Settings {
                window: mrx_core::WindowSettings {
                    focus_follows_pointer: enabled,
                    ..Default::default()
                },
                ..Default::default()
            },
            monitors: monitors(),
            focused_monitor: "DP-1".into(),
            active_by_monitor: BTreeMap::from([("DP-1".into(), 1)]),
            ..Default::default()
        }
    }

    fn monitors() -> Vec<MonitorInfo> {
        vec![
            MonitorInfo {
                name: "DP-1".into(),
                x: 0,
                y: 0,
                width: 1920,
                height: 1080,
                focused: true,
                active_workspace: 1,
            },
            MonitorInfo {
                name: "HDMI-1".into(),
                x: 1920,
                y: 0,
                width: 2560,
                height: 1440,
                focused: false,
                active_workspace: 1,
            },
            MonitorInfo {
                name: "DP-2".into(),
                x: -1280,
                y: 0,
                width: 1280,
                height: 1024,
                focused: false,
                active_workspace: 1,
            },
        ]
    }

    #[test]
    fn focus_follows_pointer_can_be_disabled() {
        let mut state = focus_test_state(false);
        state.clients.insert(
            42,
            WindowInfo {
                id: 42,
                monitor: "DP-1".into(),
                workspace: 1,
                ..Default::default()
            },
        );
        assert_eq!(pointer_focus_target(&state, 42), None);
    }

    #[test]
    fn focus_follows_pointer_targets_visible_non_dock_windows() {
        let mut state = focus_test_state(true);
        state.clients.insert(
            42,
            WindowInfo {
                id: 42,
                monitor: "DP-1".into(),
                workspace: 1,
                ..Default::default()
            },
        );
        assert_eq!(pointer_focus_target(&state, 42), Some(42));
        state.clients.get_mut(&42).unwrap().dock = true;
        assert_eq!(pointer_focus_target(&state, 42), None);
        state.clients.get_mut(&42).unwrap().dock = false;
        state.clients.get_mut(&42).unwrap().minimized = true;
        assert_eq!(pointer_focus_target(&state, 42), None);
        state.clients.get_mut(&42).unwrap().minimized = false;
        state.clients.get_mut(&42).unwrap().workspace = 2;
        assert_eq!(pointer_focus_target(&state, 42), None);
    }

    #[test]
    fn focus_follows_pointer_redirects_parent_to_visible_modal_descendant() {
        let mut state = focus_test_state(true);
        state.clients.insert(
            42,
            WindowInfo {
                id: 42,
                monitor: "DP-1".into(),
                workspace: 1,
                ..Default::default()
            },
        );
        state.clients.insert(
            43,
            WindowInfo {
                id: 43,
                monitor: "DP-1".into(),
                workspace: 1,
                transient_for: 42,
                modal: true,
                ..Default::default()
            },
        );
        state.client_order = vec![42, 43];
        assert_eq!(pointer_focus_target(&state, 42), Some(43));
        state.clients.get_mut(&43).unwrap().minimized = true;
        assert_eq!(pointer_focus_target(&state, 42), Some(42));
    }

    #[test]
    fn window_center_selects_the_monitor_it_occupies() {
        let monitors = monitors();
        assert_eq!(
            monitor_for_geometry(&monitors, 2100, 100, 800, 600),
            "HDMI-1"
        );
        assert_eq!(
            monitor_for_geometry(&monitors, -1200, 100, 800, 600),
            "DP-2"
        );
    }

    #[test]
    fn offscreen_windows_fall_back_to_the_focused_monitor() {
        assert_eq!(
            monitor_for_geometry(&monitors(), 6000, 4000, 800, 600),
            "DP-1"
        );
    }

    #[test]
    fn normal_size_hints_apply_minimum_and_maximum_constraints() {
        let hints = WmSizeHints {
            min_size: Some((400, 300)),
            max_size: Some((900, 700)),
            ..Default::default()
        };
        let rect = constrain_rect(
            mrx_core::layout::Rect {
                x: 0,
                y: 0,
                width: 1200,
                height: 900,
            },
            Some(&hints),
        );
        assert_eq!((rect.width, rect.height), (900, 700));
    }

    #[test]
    fn the_system_monitor_class_floats_and_is_centred() {
        assert!(is_floating_class("mrx-btop"));
        assert!(is_floating_class("mrx-mirror"));
        assert!(is_mirror("SDL_App", "MRX Mirror - Moto"));
        assert!(!is_mirror("plain", "Mirror"));
        let screen = mrx_core::layout::Rect {
            x: 0,
            y: 0,
            width: 1920,
            height: 1040,
        };
        let connect = centered_float_rect(screen);
        let (mirror, moved) = mirror_placement(screen, 450, 1000, Some(connect), 10);
        let moved = moved.unwrap();
        assert_eq!(mirror.x, moved.x + moved.width as i32 + 10);
        assert_eq!(mirror.height, 988);
        assert!(mirror.x + mirror.width as i32 <= 1920);
        let turned = mirror_resized(screen, mirror, 1000, 450);
        assert_eq!((turned.width, turned.height), (1000, 450));
        assert!(!is_floating_class("kitty"));
        let area = mrx_core::layout::Rect {
            x: 0,
            y: 42,
            width: 1920,
            height: 1038,
        };
        let rect = centered_float_rect(area);
        assert!(rect.width < area.width && rect.height < area.height);
        assert!((rect.x as i64 * 2 + rect.width as i64 - area.width as i64).abs() <= 1);
    }

    #[test]
    fn a_tile_smaller_than_the_minimum_size_never_overflows_its_cell() {
        let hints = WmSizeHints {
            min_size: Some((500, 400)),
            ..Default::default()
        };
        let cell = mrx_core::layout::Rect {
            x: 100,
            y: 50,
            width: 300,
            height: 250,
        };
        let rect = constrain_rect(cell, Some(&hints));
        assert!(rect.width <= cell.width && rect.height <= cell.height);
        assert!(rect.x >= cell.x && rect.y >= cell.y);
    }

    #[test]
    fn normal_size_hints_apply_resize_increments() {
        let hints = WmSizeHints {
            min_size: Some((100, 80)),
            size_increment: Some((64, 32)),
            base_size: Some((0, 0)),
            ..Default::default()
        };
        let rect = constrain_rect(
            mrx_core::layout::Rect {
                x: 0,
                y: 0,
                width: 850,
                height: 650,
            },
            Some(&hints),
        );
        assert_eq!((rect.width, rect.height), (832, 640));
    }

    #[test]
    fn fixed_size_hints_are_detected_for_floating_policy() {
        let hints = WmSizeHints {
            min_size: Some((320, 200)),
            max_size: Some((320, 200)),
            ..Default::default()
        };
        assert!(has_fixed_size(Some(&hints)));
        assert!(!has_fixed_size(None));
    }

    #[test]
    fn normal_size_hints_apply_aspect_ratio_bounds() {
        use x11rb::properties::AspectRatio;
        let min_aspect = AspectRatio::new(4, 3);
        let max_aspect = AspectRatio::new(16, 9);
        let hints = WmSizeHints {
            aspect: Some((min_aspect, max_aspect)),
            ..Default::default()
        };
        let narrow = constrain_rect(
            mrx_core::layout::Rect {
                x: 0,
                y: 0,
                width: 400,
                height: 500,
            },
            Some(&hints),
        );
        assert_eq!((narrow.width, narrow.height), (400, 300));
        let wide = constrain_rect(
            mrx_core::layout::Rect {
                x: 0,
                y: 0,
                width: 1000,
                height: 400,
            },
            Some(&hints),
        );
        assert_eq!((wide.width, wide.height), (711, 400));
    }

    #[test]
    fn slow_subscription_socket_write_records_backpressure_and_latency() {
        let (mut writer, _reader) = UnixStream::pair().unwrap();
        writer
            .set_write_timeout(Some(Duration::from_millis(10)))
            .unwrap();
        let payload = vec![0u8; 4 * 1024 * 1024];
        let started = Instant::now();
        let result = writer.write_all(&payload);
        assert!(result.as_ref().is_err_and(|error| matches!(
            error.kind(),
            std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock
        )));
        let elapsed = started.elapsed();
        let error = result.err().map(|error| error.kind());
        let mut state = State::default();
        record_subscription_write(&mut state, 0, elapsed, error);
        assert_eq!(state.subscription_write_timeouts, 1);
        assert_eq!(state.subscription_slow_clients_dropped, 1);
        assert!(state.subscription_max_write_latency_ms > 0);
    }

    #[test]
    fn modal_focus_redirects_to_deepest_visible_transient_descendant() {
        let mut state = State {
            monitors: monitors(),
            focused_monitor: "DP-1".into(),
            ..Default::default()
        };
        state.client_order = vec![10, 11, 12];
        state.clients.insert(
            10,
            WindowInfo {
                id: 10,
                workspace: 1,
                monitor: "DP-1".into(),
                ..Default::default()
            },
        );
        state.clients.insert(
            11,
            WindowInfo {
                id: 11,
                workspace: 1,
                monitor: "DP-1".into(),
                transient_for: 10,
                modal: true,
                floating: true,
                ..Default::default()
            },
        );
        state.clients.insert(
            12,
            WindowInfo {
                id: 12,
                workspace: 1,
                monitor: "DP-1".into(),
                transient_for: 11,
                modal: true,
                floating: true,
                ..Default::default()
            },
        );
        assert_eq!(modal_focus_target(&state, 10), 12);
        assert_eq!(preferred_focus_client(&state), Some(12));
        state.clients.get_mut(&12).unwrap().minimized = true;
        assert_eq!(modal_focus_target(&state, 10), 11);
        assert_eq!(preferred_focus_client(&state), Some(11));
    }

    #[test]
    fn managed_stacking_order_respects_protocol_layers_and_stability() {
        let mut state = State {
            client_order: vec![1, 2, 3, 4, 5, 6],
            ..Default::default()
        };
        state.clients.insert(
            1,
            WindowInfo {
                id: 1,
                ..Default::default()
            },
        );
        state.clients.insert(
            2,
            WindowInfo {
                id: 2,
                above: true,
                ..Default::default()
            },
        );
        state.clients.insert(
            3,
            WindowInfo {
                id: 3,
                below: true,
                ..Default::default()
            },
        );
        state.clients.insert(
            4,
            WindowInfo {
                id: 4,
                dock: true,
                ..Default::default()
            },
        );
        state.clients.insert(
            5,
            WindowInfo {
                id: 5,
                fullscreen: true,
                ..Default::default()
            },
        );
        state.clients.insert(
            6,
            WindowInfo {
                id: 6,
                ..Default::default()
            },
        );
        assert_eq!(stacking_order(&state), vec![3, 1, 6, 2, 4, 5]);
    }

    #[test]
    fn explicit_randr_monitor_objects_replace_automatic_fallbacks() {
        assert!(!include_randr_monitor_object(true, true));
        assert!(include_randr_monitor_object(false, true));
        assert!(include_randr_monitor_object(true, false));
    }

    #[test]
    fn synthetic_screen_monitor_is_removed_when_real_outputs_exist() {
        let mut list = vec![
            MonitorInfo {
                name: "screen".into(),
                x: 0,
                y: 0,
                width: 1920,
                height: 1080,
                focused: true,
                active_workspace: 1,
            },
            MonitorInfo {
                name: "DP-1".into(),
                x: 0,
                y: 0,
                width: 960,
                height: 1080,
                focused: false,
                active_workspace: 1,
            },
            MonitorInfo {
                name: "HDMI-1".into(),
                x: 960,
                y: 0,
                width: 960,
                height: 1080,
                focused: false,
                active_workspace: 1,
            },
        ];
        discard_synthetic_screen_monitor(&mut list);
        assert_eq!(
            list.iter().map(|m| m.name.as_str()).collect::<Vec<_>>(),
            vec!["DP-1", "HDMI-1"]
        );
    }

    #[test]
    fn synthetic_screen_monitor_is_kept_as_the_only_fallback() {
        let mut list = vec![MonitorInfo {
            name: "screen".into(),
            x: 0,
            y: 0,
            width: 1920,
            height: 1080,
            focused: true,
            active_workspace: 1,
        }];
        discard_synthetic_screen_monitor(&mut list);
        assert_eq!(list.len(), 1);
        assert_eq!(list[0].name, "screen");
    }

    #[test]
    fn monitor_workspace_ids_are_independent() {
        let mut state = State {
            settings: Settings::default(),
            monitors: monitors(),
            ..Default::default()
        };
        state.active_by_monitor.insert("DP-1".into(), 2);
        state.active_by_monitor.insert("HDMI-1".into(), 3);
        set_focused_monitor(&mut state, "HDMI-1");
        assert_eq!(active_workspace_for(&state, "DP-1"), 2);
        assert_eq!(active_workspace_for(&state, "HDMI-1"), 3);
        assert_eq!(state.active, 3);
    }

    #[test]
    fn snapshot_emits_monitor_scoped_workspace_instances() {
        let mut state = State {
            settings: Settings::default(),
            monitors: monitors(),
            ..Default::default()
        };
        state.active_by_monitor.insert("DP-1".into(), 2);
        state.active_by_monitor.insert("HDMI-1".into(), 3);
        state.clients.insert(
            10,
            WindowInfo {
                id: 10,
                workspace: 2,
                monitor: "DP-1".into(),
                ..Default::default()
            },
        );
        state.clients.insert(
            11,
            WindowInfo {
                id: 11,
                workspace: 3,
                monitor: "HDMI-1".into(),
                ..Default::default()
            },
        );
        set_focused_monitor(&mut state, "DP-1");
        let initial_snapshot = snapshot(&state);
        assert_eq!(
            initial_snapshot.workspaces.len(),
            state.monitors.len() * state.settings.workspace.count
        );
        assert!(initial_snapshot
            .workspaces
            .iter()
            .any(|w| w.monitor == "DP-1" && w.id == 2 && w.active && w.windows == 1));
        assert!(initial_snapshot
            .workspaces
            .iter()
            .any(|w| w.monitor == "HDMI-1" && w.id == 3 && w.active && w.windows == 1));
        state.clients.insert(
            12,
            WindowInfo {
                id: 12,
                workspace: 2,
                monitor: "DP-1".into(),
                dock: true,
                ..Default::default()
            },
        );
        let dock_snapshot = snapshot(&state);
        assert!(dock_snapshot
            .windows
            .iter()
            .any(|window| window.id == 12 && window.dock));
        assert!(dock_snapshot
            .workspaces
            .iter()
            .any(|workspace| workspace.monitor == "DP-1"
                && workspace.id == 2
                && workspace.windows == 1));
        assert_eq!(initial_snapshot.active_workspace, 2);
    }

    #[test]
    fn dock_strut_reserves_top_edge_from_workarea() {
        let monitor = MonitorInfo {
            name: "DP-1".into(),
            x: 0,
            y: 0,
            width: 1920,
            height: 1080,
            focused: true,
            active_workspace: 1,
        };
        let strut = DockStrut {
            top: 48,
            top_start_x: 0,
            top_end_x: 1919,
            ..Default::default()
        };
        let docks = BTreeMap::from([(99, strut)]);
        let area = monitor_workarea(&monitor, &docks, 1920, 1080);
        assert_eq!(
            (area.x, area.y, area.width, area.height),
            (0, 48, 1920, 1032)
        );
    }

    #[test]
    fn adjacent_monitor_local_top_struts_reserve_each_monitor_independently() {
        let left = MonitorInfo {
            name: "MRX-LEFT".into(),
            x: 0,
            y: 0,
            width: 960,
            height: 1080,
            focused: true,
            active_workspace: 1,
        };
        let right = MonitorInfo {
            name: "MRX-RIGHT".into(),
            x: 960,
            y: 0,
            width: 960,
            height: 1080,
            focused: false,
            active_workspace: 1,
        };
        let docks = BTreeMap::from([
            (
                1,
                DockStrut {
                    top: 76,
                    top_start_x: 0,
                    top_end_x: 959,
                    ..Default::default()
                },
            ),
            (
                2,
                DockStrut {
                    top: 76,
                    top_start_x: 960,
                    top_end_x: 1919,
                    ..Default::default()
                },
            ),
        ]);
        let left_area = monitor_workarea(&left, &docks, 1920, 1080);
        let right_area = monitor_workarea(&right, &docks, 1920, 1080);
        assert_eq!(
            (left_area.x, left_area.y, left_area.width, left_area.height),
            (0, 76, 960, 1004)
        );
        assert_eq!(
            (
                right_area.x,
                right_area.y,
                right_area.width,
                right_area.height
            ),
            (960, 76, 960, 1004)
        );
    }

    #[test]
    fn multiple_docks_on_same_and_intersecting_edges_use_maximum_reservations() {
        let monitor = MonitorInfo {
            name: "DP-1".into(),
            x: 0,
            y: 0,
            width: 1920,
            height: 1080,
            focused: true,
            active_workspace: 1,
        };
        let docks = BTreeMap::from([
            (
                1,
                DockStrut {
                    top: 48,
                    top_start_x: 0,
                    top_end_x: 1919,
                    ..Default::default()
                },
            ),
            (
                2,
                DockStrut {
                    top: 64,
                    top_start_x: 0,
                    top_end_x: 1919,
                    ..Default::default()
                },
            ),
            (
                3,
                DockStrut {
                    left: 72,
                    left_start_y: 0,
                    left_end_y: 1079,
                    ..Default::default()
                },
            ),
            (
                4,
                DockStrut {
                    left: 56,
                    left_start_y: 0,
                    left_end_y: 1079,
                    ..Default::default()
                },
            ),
        ]);
        let area = monitor_workarea(&monitor, &docks, 1920, 1080);
        assert_eq!(
            (area.x, area.y, area.width, area.height),
            (72, 64, 1848, 1016)
        );
    }

    #[test]
    fn mixed_resolution_monitor_applies_only_intersecting_edge_struts() {
        let monitor = MonitorInfo {
            name: "HDMI-1".into(),
            x: 1920,
            y: 0,
            width: 1280,
            height: 1080,
            focused: false,
            active_workspace: 1,
        };
        let docks = BTreeMap::from([
            (
                1,
                DockStrut {
                    top: 48,
                    top_start_x: 0,
                    top_end_x: 3199,
                    ..Default::default()
                },
            ),
            (
                2,
                DockStrut {
                    bottom: 40,
                    bottom_start_x: 1920,
                    bottom_end_x: 3199,
                    ..Default::default()
                },
            ),
            (
                3,
                DockStrut {
                    left: 72,
                    left_start_y: 0,
                    left_end_y: 1079,
                    ..Default::default()
                },
            ),
            (
                4,
                DockStrut {
                    right: 80,
                    right_start_y: 0,
                    right_end_y: 1079,
                    ..Default::default()
                },
            ),
        ]);
        let area = monitor_workarea(&monitor, &docks, 3200, 1080);
        assert_eq!(
            (area.x, area.y, area.width, area.height),
            (1920, 48, 1200, 992)
        );
    }

    #[test]
    fn right_and_bottom_struts_use_root_edge_distances() {
        let monitor = MonitorInfo {
            name: "DP-2".into(),
            x: 1280,
            y: 0,
            width: 640,
            height: 1080,
            focused: false,
            active_workspace: 1,
        };
        let strut = DockStrut {
            right: 100,
            bottom: 80,
            right_start_y: 0,
            right_end_y: 1079,
            bottom_start_x: 0,
            bottom_end_x: 1919,
            ..Default::default()
        };
        let area = monitor_workarea(&monitor, &BTreeMap::from([(2, strut)]), 1920, 1080);
        assert_eq!(
            (area.x, area.y, area.width, area.height),
            (1280, 0, 540, 1000)
        );
    }

    #[test]
    fn right_strut_does_not_shrink_non_intersecting_left_monitor() {
        let monitor = MonitorInfo {
            name: "DP-1".into(),
            x: 0,
            y: 0,
            width: 1280,
            height: 720,
            focused: true,
            active_workspace: 1,
        };
        let strut = DockStrut {
            right: 100,
            right_start_y: 0,
            right_end_y: 719,
            ..Default::default()
        };
        let area = monitor_workarea(&monitor, &BTreeMap::from([(3, strut)]), 1920, 1080);
        assert_eq!((area.x, area.y, area.width, area.height), (0, 0, 1280, 720));
    }

    #[test]
    fn dock_strut_is_ignored_when_partial_range_misses_monitor() {
        let monitor = MonitorInfo {
            name: "HDMI-1".into(),
            x: 1920,
            y: 0,
            width: 1280,
            height: 720,
            focused: false,
            active_workspace: 1,
        };
        let strut = DockStrut {
            top: 50,
            top_start_x: 0,
            top_end_x: 1000,
            ..Default::default()
        };
        let docks = BTreeMap::from([(100, strut)]);
        let area = monitor_workarea(&monitor, &docks, 3200, 1080);
        assert_eq!(
            (area.x, area.y, area.width, area.height),
            (1920, 0, 1280, 720)
        );
    }

    #[test]
    fn oversized_dock_struts_never_make_empty_workareas() {
        let monitor = MonitorInfo {
            name: "DP-1".into(),
            x: 0,
            y: 0,
            width: 100,
            height: 80,
            focused: true,
            active_workspace: 1,
        };
        let strut = DockStrut {
            left: 500,
            top: 500,
            right: 500,
            bottom: 500,
            ..Default::default()
        };
        let area = monitor_workarea(&monitor, &BTreeMap::from([(1, strut)]), 100, 80);
        assert!(area.width >= 1 && area.height >= 1);
    }

    #[test]
    fn ewmh_maximize_axes_preserve_unrequested_geometry() {
        let original = mrx_core::layout::Rect {
            x: 120,
            y: 90,
            width: 800,
            height: 600,
        };
        let workarea = mrx_core::layout::Rect {
            x: 0,
            y: 48,
            width: 1920,
            height: 1032,
        };
        let horizontal = maximized_rect(original, workarea, true, false);
        assert_eq!(
            (
                horizontal.x,
                horizontal.y,
                horizontal.width,
                horizontal.height
            ),
            (0, 90, 1920, 600)
        );
        let vertical = maximized_rect(original, workarea, false, true);
        assert_eq!(
            (vertical.x, vertical.y, vertical.width, vertical.height),
            (120, 48, 800, 1032)
        );
        let both = maximized_rect(original, workarea, true, true);
        assert_eq!(both, workarea);
        let restored = maximized_rect(original, workarea, false, false);
        assert_eq!(restored, original);
    }

    #[test]
    fn empty_monitor_registry_is_safe() {
        assert_eq!(monitor_for_geometry(&[], 0, 0, 800, 600), "");
    }
}

#[cfg(test)]
mod input_and_stacking_tests {
    #[test]
    fn locker_is_restarted_only_while_locked_and_not_in_a_tight_loop() {
        use std::time::Duration;
        assert!(super::should_restart_locker(true, Duration::from_secs(2)));
        assert!(!super::should_restart_locker(false, Duration::from_secs(2)));
        assert!(!super::should_restart_locker(
            true,
            Duration::from_millis(100)
        ));
    }
    use super::*;

    #[test]
    fn wm_class_prefers_the_class_over_the_instance() {
        assert_eq!(parse_wm_class(b"alacritty\0Alacritty\0"), "Alacritty");
        assert_eq!(parse_wm_class(b"kitty\0kitty\0"), "kitty");
        assert_eq!(parse_wm_class(b"only-instance\0"), "only-instance");
        assert_eq!(parse_wm_class(b""), "");
    }

    #[test]
    fn stacking_puts_floating_over_tiled_and_docks_over_both() {
        let mut state = State::default();
        let add = |state: &mut State, id: u32, floating: bool, dock: bool| {
            state.clients.insert(
                id,
                WindowInfo {
                    id,
                    floating,
                    dock,
                    ..Default::default()
                },
            );
            state.client_order.push(id);
        };
        add(&mut state, 1, true, true);
        add(&mut state, 2, true, false);
        add(&mut state, 3, false, false);
        assert_eq!(stacking_order(&state), vec![3, 2, 1]);
        state.client_order.retain(|id| *id != 3);
        state.client_order.push(3);
        assert_eq!(stacking_order(&state), vec![3, 2, 1]);
    }

    #[test]
    fn raising_a_window_puts_it_last_within_its_layer() {
        let mut state = State::default();
        for id in [10u32, 11, 12] {
            state.clients.insert(
                id,
                WindowInfo {
                    id,
                    ..Default::default()
                },
            );
            state.client_order.push(id);
        }
        state.client_order.retain(|id| *id != 10);
        state.client_order.push(10);
        assert_eq!(stacking_order(&state), vec![11, 12, 10]);
    }
}
