use anyhow::{Context, Result};
mod compositor;
mod fx;
mod geometry;
mod input;
mod layout;
mod locker;
#[cfg(test)]
mod main_tests;
mod monitor;
mod notifications;
mod notify_image;
mod publication;
mod shortcuts;
mod snapshot;
mod stats;
mod wait;
mod window;
mod workarea;
use monitor::monitor_for_geometry;
use mrx_core::{
    HealthReport, MonitorInfo, OperationError, OperationResult, OperationStatus, Request,
    RequestEnvelope, Response, Settings, Snapshot, WindowInfo, IPC_PROTOCOL_VERSION,
};
use publication::SnapshotSignal;
use snapshot::{build as build_snapshot, SnapshotView};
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
use workarea::{monitor_workarea, DockStrut};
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
    /// Windows in the order they last had focus, however they got it (hover included).
    /// Separate from `client_order`, which is also the stacking order.
    focus_history: Vec<u32>,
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

/// Set when a restart or shut down has been sent, so the main loop can black the screen out.
static BLACK_OUT: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Set when a restart or shut down was refused after the screen was already blacked out.
static UN_BLACK: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

const CURTAIN_NAME: &[u8] = b"MRX curtain";

/// The black window of an earlier shut down is kept by the X server after the window manager
/// exits. If the X server was not restarted for this session, take it away.
fn remove_old_curtain(conn: &RustConnection, root: Window) {
    let Some(children) = conn
        .query_tree(root)
        .ok()
        .and_then(|cookie| cookie.reply().ok())
        .map(|tree| tree.children)
    else {
        return;
    };
    for child in children {
        let is_curtain = conn
            .get_property(false, child, AtomEnum::WM_NAME, AtomEnum::STRING, 0, 8)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
            .is_some_and(|reply| reply.value == CURTAIN_NAME);
        if is_curtain {
            let _ = conn.destroy_window(child);
        }
    }
    let _ = conn.flush();
}

/// Covers the screen with black and makes the root window black, so the moment the desktop goes away
/// (the farewell window closing, the X server being torn down) shows black instead of a flash.
fn black_out(conn: &RustConnection, root: Window) {
    let Some(screen) = conn.setup().roots.iter().find(|screen| screen.root == root) else {
        return;
    };
    let black = screen.black_pixel;
    let _ = conn.change_window_attributes(
        root,
        &ChangeWindowAttributesAux::new().background_pixel(black),
    );
    let _ = conn.clear_area(false, root, 0, 0, 0, 0);
    if let Ok(curtain) = conn.generate_id() {
        let created = conn.create_window(
            x11rb::COPY_DEPTH_FROM_PARENT,
            curtain,
            root,
            0,
            0,
            screen.width_in_pixels,
            screen.height_in_pixels,
            0,
            xproto::WindowClass::INPUT_OUTPUT,
            0,
            &xproto::CreateWindowAux::new()
                .background_pixel(black)
                .override_redirect(1),
        );
        if created.is_ok() {
            let _ = conn.change_property8(
                xproto::PropMode::REPLACE,
                curtain,
                AtomEnum::WM_NAME,
                AtomEnum::STRING,
                CURTAIN_NAME,
            );
            let _ = conn.map_window(curtain);
            // Keep the black window after this process exits. The compositor stops with the window
            // manager, and until the X server itself is stopped the other windows would otherwise
            // be shown raw for a moment: that is the flash at the end of a shut down.
            let _ = conn.set_close_down_mode(xproto::CloseDown::RETAIN_PERMANENT);
        }
    }
    let _ = conn.flush();
}

/// The black-out is only for the real session (mrx-session sets MRX_BLACKOUT=1), never for tests
/// or a desktop that keeps running.
fn blackout_enabled() -> bool {
    std::env::var_os("MRX_BLACKOUT").is_some_and(|value| value == "1")
}

fn power(action: mrx_core::PowerAction) -> Response {
    let ends_session = matches!(
        action,
        mrx_core::PowerAction::Poweroff | mrx_core::PowerAction::Reboot
    ) && blackout_enabled();
    let program = std::env::var_os("MRX_SYSTEMCTL").unwrap_or_else(|| "systemctl".into());
    // Black the screen first, like a logout does. Waiting for systemctl to return left the desktop
    // visible while the session was already being stopped: that was the split screen and the blink
    // at the end of a shut down. A refused request takes the curtain away again.
    if ends_session {
        BLACK_OUT.store(true, std::sync::atomic::Ordering::SeqCst);
    }
    match Command::new(program).arg(action.verb()).spawn() {
        Ok(mut child) => {
            std::thread::spawn(move || match child.wait() {
                Ok(status) if !status.success() => {
                    warn!(action=action.verb(),%status,"power request was refused");
                    if ends_session {
                        UN_BLACK.store(true, std::sync::atomic::Ordering::SeqCst);
                    }
                }
                Err(error) => warn!(%error,"could not wait for the power request"),
                _ => {}
            });
            Response::ok("power request sent")
        }
        Err(error) => {
            if ends_session {
                UN_BLACK.store(true, std::sync::atomic::Ordering::SeqCst);
            }
            Response::err_code(
                "power_failed",
                format!("could not run systemctl: {error}"),
                false,
            )
        }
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

/// Grab every shortcut of `keymap` on the root window, replacing whatever keys were grabbed
/// before (keycodes may have moved). `rail_hover`: plain Space is armed too.
fn grab_shortcuts(conn: &RustConnection, root: Window, keymap: &input::Keymap, rail_hover: bool) {
    // Keycode 0 is AnyKey: drop all of our key grabs on the root window.
    let _ = conn.ungrab_key(0, root, ModMask::ANY);
    for (code, mods) in keymap.grabs() {
        grab_key_with(conn, root, ModMask::from(mods), code);
    }
    // The Super key alone is a launcher tap; it is grabbed with no modifiers.
    for code in keymap.super_codes() {
        grab_key_with(conn, root, ModMask::from(0u16), *code);
    }
    if rail_hover {
        for code in keymap.space_codes() {
            grab_key_with(conn, root, ModMask::from(0u16), *code);
        }
    }
}

fn request_shell(state: &Arc<Mutex<State>>, signal: &SnapshotSignal, action: &str) {
    {
        let mut s = state.lock().unwrap();
        let serial = s.shell_request.as_ref().map_or(1, |r| r.serial + 1);
        let monitor = focused_monitor_name(&s);
        s.shell_request = Some(mrx_core::ShellRequest {
            serial,
            action: action.into(),
            monitor,
        });
    }
    signal.notify();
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
    let notifications = s.notifications.lock().unwrap().list();
    build_snapshot(SnapshotView {
        clients: &s.clients,
        settings: &s.settings,
        monitors: &s.monitors,
        active_by_monitor: &s.active_by_monitor,
        focused_monitor: &focused,
        active_workspace: active_workspace_for(s, &focused),
        notifications,
        shell_request: s.shell_request.clone(),
    })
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
    signal: &Arc<SnapshotSignal>,
    request_id: u64,
) -> Result<()> {
    // A subscription owns one bounded IPC worker. Slow readers are disconnected
    // on write timeout; event sequence numbers make coalescing/gaps observable.
    stream.set_write_timeout(Some(Duration::from_secs(2)))?;

    // Confirm subscription establishment before streaming the first snapshot.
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

    // Build once initially. Thereafter a generation change triggers publication;
    // the 100 ms timeout only probes the peer socket and never builds a snapshot.
    // A 2 s safety reconciliation detects missing notify() calls without hiding
    // them behind a constant rebuild loop.
    let mut observed = signal.generation();
    let mut probe = stream.try_clone()?;
    probe.set_read_timeout(Some(Duration::from_millis(1)))?;
    let mut previous: Option<Snapshot> = None;
    let mut last_safety_check = Instant::now();

    loop {
        let now = Instant::now();
        let generation_before_build = signal.generation();
        let safety_due = now.duration_since(last_safety_check) >= Duration::from_secs(2);
        let rebuild_due = publication::snapshot_rebuild_due(
            previous.is_some(),
            observed,
            generation_before_build,
            last_safety_check,
            now,
        );

        if rebuild_due {
            let build_started = Instant::now();
            let current = snapshot(&state.lock().unwrap());
            signal.record_snapshot_build(build_started.elapsed());

            let generation_after_build = signal.generation();
            let safety_recovered_missing_notification = safety_due
                && generation_before_build == observed
                && generation_after_build == generation_before_build
                && previous
                    .as_ref()
                    .is_some_and(|previous| previous != &current);
            if safety_recovered_missing_notification {
                warn!("snapshot safety reconciliation caught an unnotified state change");
                // Wake every other subscriber. Account for our own generation bump
                // locally so this worker does not rebuild the same snapshot again.
                signal.notify();
            }

            // Preserve any generation that advanced during snapshot construction.
            // If this worker itself repaired a missed notification, consume only
            // that one bump; a concurrent producer bump remains observable.
            observed = if safety_recovered_missing_notification {
                generation_before_build.wrapping_add(1)
            } else {
                generation_before_build
            };
            last_safety_check = now;

            if previous.as_ref() != Some(&current) {
                let sequence = {
                    let mut state = state.lock().unwrap();
                    state.snapshot_sequence = state.snapshot_sequence.saturating_add(1);
                    state.snapshot_sequence
                };
                let mut event = Response::ok("snapshot event");
                event.request_id = Some(request_id);
                event.snapshot = Some(current.clone());
                event.sequence = Some(sequence);
                let serialization_started = Instant::now();
                let mut frame = serde_json::to_vec(&event)?;
                signal.record_snapshot_serialization(serialization_started.elapsed(), frame.len());
                frame.push(b'\n');
                let started = Instant::now();
                let result = stream.write_all(&frame).and_then(|_| stream.flush());
                let elapsed = started.elapsed();
                let error = result.as_ref().err().map(|error| error.kind());
                record_subscription_write(&mut state.lock().unwrap(), frame.len(), elapsed, error);
                if let Err(error) = result {
                    return Err(error.into());
                }
                previous = Some(current);
            }
        }

        // `observed` must stay at the last generation that was *built*. Storing the
        // wake-up generation here would make the next loop iteration think nothing
        // changed and swallow the notification until the 2 s safety check.
        // A new snapshot wakes this at once; the timeout only notices a peer that went away.
        let woke_at = signal.wait_for_change(observed, Duration::from_millis(500));
        if woke_at == observed {
            signal.record_wait_timeout();
        }

        // The bounded timeout exists only to detect a disconnected idle peer.
        let mut incoming = [0u8; 1];
        match probe.read(&mut incoming) {
            Ok(0) => return Ok(()),
            Ok(_) => anyhow::bail!("unexpected client data on snapshot subscription"),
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
    signal: &Arc<SnapshotSignal>,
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
            return stream_ipc_snapshots(stream, state, signal, envelope.request_id);
        }
    }
    let mut snapshot_response = false;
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
                        let snapshot_metrics = signal.metrics();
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
                            snapshot_signal_generation: snapshot_metrics.generation,
                            snapshot_builds: snapshot_metrics.snapshot_builds,
                            snapshot_build_time_us_total: snapshot_metrics
                                .snapshot_build_time_us_total,
                            snapshot_build_time_us_max: snapshot_metrics.snapshot_build_time_us_max,
                            snapshot_serializations: snapshot_metrics.snapshot_serializations,
                            snapshot_serialization_bytes: snapshot_metrics
                                .snapshot_serialization_bytes,
                            snapshot_serialization_time_us_total: snapshot_metrics
                                .snapshot_serialization_time_us_total,
                            snapshot_wait_timeouts: snapshot_metrics.wait_timeouts,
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
                        snapshot_response = true;
                        let mut response = Response::ok("snapshot");
                        let started = Instant::now();
                        response.snapshot = Some(snapshot(&state.lock().unwrap()));
                        signal.record_snapshot_build(started.elapsed());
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
                            signal.notify();
                            notifications::wake();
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
                            signal.notify();
                            notifications::wake();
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

    let serialization_started = Instant::now();
    let serialized = serde_json::to_string(&response)?;
    if snapshot_response {
        signal.record_snapshot_serialization(serialization_started.elapsed(), serialized.len());
    }
    writeln!(stream, "{serialized}")?;
    Ok(())
}

fn serve_ipc(
    state: Arc<Mutex<State>>,
    tx: mpsc::Sender<Action>,
    signal: Arc<SnapshotSignal>,
) -> Result<()> {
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
                            let client_signal = Arc::clone(&signal);
                            let client_count = Arc::clone(&active_clients);
                            let spawn = thread::Builder::new().name("mrx-ipc-client".into()).spawn(
                                move || {
                                    if let Err(error) = handle_ipc_connection(
                                        stream,
                                        &client_state,
                                        &client_tx,
                                        &client_signal,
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

use geometry::{constrain_rect, maximized_rect};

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
        layout::restack_managed_clients(conn, s);
    }
    Ok(())
}

fn focused_client_id(state: &State) -> Option<u32> {
    state
        .clients
        .values()
        .find(|window| {
            window.focused
                && !window.dock
                && !window.minimized
                && window.workspace == active_workspace_for(state, &window.monitor)
        })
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
                .focus_history
                .iter()
                .rev()
                .chain(state.client_order.iter().rev())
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

/// Where a fullscreen or maximized window goes on `monitor`: fullscreen covers the whole
/// monitor, maximized only the work area.
fn state_rect(
    s: &State,
    monitor: &str,
    original: mrx_core::layout::Rect,
    fullscreen: bool,
    horz: bool,
    vert: bool,
) -> mrx_core::layout::Rect {
    let screen = mrx_core::layout::Rect {
        x: 0,
        y: 0,
        width: s.root_width.max(1),
        height: s.root_height.max(1),
    };
    let Some(monitor) = s.monitors.iter().find(|m| m.name == monitor) else {
        return screen;
    };
    if fullscreen {
        return mrx_core::layout::Rect {
            x: monitor.x,
            y: monitor.y,
            width: monitor.width,
            height: monitor.height,
        };
    }
    let area = monitor_workarea(monitor, &s.docks, s.root_width, s.root_height);
    maximized_rect(original, area, horz, vert)
}

/// A floating window dropped on another monitor belongs to it from now on: it follows that
/// monitor's workspaces.
fn adopt_dropped_window(conn: &RustConnection, s: &mut State, id: u32, desktop: u32) {
    let Some(window) = s.clients.get(&id) else {
        return;
    };
    let target = monitor_for_geometry(&s.monitors, window.x, window.y, window.width, window.height);
    if target == window.monitor {
        return;
    }
    let workspace = active_workspace_for(s, &target);
    set_focused_monitor(s, &target);
    if let Some(window) = s.clients.get_mut(&id) {
        window.monitor = target;
        window.workspace = workspace;
    }
    let _ = conn.change_property32(
        xproto::PropMode::REPLACE,
        id,
        desktop,
        AtomEnum::CARDINAL,
        &[workspace.saturating_sub(1)],
    );
}

/// Record who has focus now, and forget windows that are gone.
fn remember_focus(state: &mut State) {
    let clients = &state.clients;
    state.focus_history.retain(|id| clients.contains_key(id));
    if let Some(id) = focused_client_id(state) {
        if state.focus_history.last() != Some(&id) {
            state.focus_history.retain(|other| *other != id);
            state.focus_history.push(id);
        }
    }
}

/// After some window went away: the focused window keeps focus if it is still there (a popup
/// or a background window closing is not a reason to move), otherwise the most recent one
/// gets it.
fn restore_focus(
    conn: &RustConnection,
    root: Window,
    state: &mut State,
    wm_protocols: u32,
    wm_take_focus: u32,
    net_active_window: u32,
) {
    let Some(id) = focused_client_id(state) else {
        focus_most_recent(
            conn,
            root,
            state,
            wm_protocols,
            wm_take_focus,
            net_active_window,
        );
        return;
    };
    // The window that left may have held the X input focus (a popup), so give it back.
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
}

/// Restore focus to the most recently focused client on the active workspace.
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

/// Read the EWMH partial dock strut, falling back to the legacy four-edge property.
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

fn main() -> Result<()> {
    tracing_subscriber::fmt().with_env_filter("info").init();
    let (conn, screen_num) = x11rb::connect(None).context("cannot connect to X11 display")?;
    let screen = &conn.setup().roots[screen_num];
    let root = screen.root;
    remove_old_curtain(&conn, root);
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
        monitor::discover_monitors(&conn, root, screen.width_in_pixels, screen.height_in_pixels);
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
    let snapshot_signal = Arc::new(SnapshotSignal::default());
    notifications::start(
        Arc::clone(&state.lock().unwrap().notifications),
        Arc::clone(&snapshot_signal),
    );
    let (waker, wakeup) = wait::pair()?;
    wait::install(waker);
    {
        let settings = state.lock().unwrap().settings.clone();
        state.lock().unwrap().compositor = start_compositor(&settings);
    }
    publish_desktops(&conn, root, &state.lock().unwrap())?;
    let workspace_count = state.lock().unwrap().settings.workspace.count as u32;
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
            let title = window::read_title(&conn, window, name);
            let size_hints = read_size_hints(&conn, window);
            let dock = is_dock_window(&conn, window, net_wm_window_type, net_wm_window_type_dock);
            let transient_for = read_transient_for(&conn, window).unwrap_or(0);
            let class_floats = window::wm_class_floats(&conn, window)
                || window::is_mirror_window(&conn, window)
                || window::is_camera_window(&conn, window);
            let floating =
                dock || transient_for != 0 || has_fixed_size(size_hints.as_ref()) || class_floats;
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
            let shell_window = window::read_wm_class(&conn, window).contains("mrx-qtquick-probe");
            let above = existing_states.contains(&net_wm_state_above) || shell_window;
            let floating = floating || shell_window;
            window::force_float(window, class_floats || shell_window);
            let below = existing_states.contains(&net_wm_state_below) && !above;
            let modal = existing_states.contains(&net_wm_state_modal);
            s.clients.insert(
                window,
                WindowInfo {
                    id: window,
                    title,
                    class: window::read_wm_class(&conn, window),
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
                let monitor = s.clients[&window].monitor.clone();
                let target = state_rect(
                    &s,
                    &monitor,
                    original,
                    fullscreen,
                    maximized_horz,
                    maximized_vert,
                );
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
        layout::restack_managed_clients(&conn, &s);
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
        arrange(&conn, root, &mut s);
    }
    let (tx, rx) = mpsc::channel();
    let key_tx = tx.clone();
    let ipc_state = state.clone();
    let ipc_signal = Arc::clone(&snapshot_signal);
    thread::spawn(move || {
        if let Err(e) = serve_ipc(ipc_state, tx, ipc_signal) {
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
    grab_shortcuts(&conn, root, &keymap, false);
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
    let mut last_drag_publish = Instant::now() - Duration::from_millis(16);
    // A drag movement skipped by the throttle still has to be announced, even if the pointer
    // then rests with the button held.
    let mut drag_publish_pending = false;
    let mut locker: Option<Child> = None;
    // A marker left by an earlier session must not lock this one. With a locker still running
    // (the WM restarted under a locked screen) it has to stay, or a later locker crash
    // would not be restarted.
    if !locker::locker_process_alive() {
        locker::clear_lock_marker();
    }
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
    // Log only unusually slow event handling; the session routes wm.log to RAM.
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
                            layout::restack_managed_clients(&conn, &s);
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
                        arrange(&conn, root, &mut s);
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
                        arrange(&conn, root, &mut s);
                    }
                }
                Action::Set(key, value) => {
                    let previous = s.settings.clone();
                    match apply_setting(&mut s, &key, value) {
                        Err(error) => {
                            failure = Some(OperationError {
                                code: "invalid_setting".into(),
                                message: error.to_string(),
                                retryable: false,
                            });
                        }
                        Ok(true) => {
                            push_settings_history(&mut s, previous);
                            settings_changed(&conn, root, &mut s);
                        }
                        Ok(false) => {}
                    }
                }
                Action::UndoSettings => {
                    if let Some(previous) = s.settings_history.last().cloned() {
                        match previous.save_atomic() {
                            Ok(()) => {
                                s.settings_history.pop();
                                s.settings = previous;
                                settings_changed(&conn, root, &mut s);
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
                            settings_changed(&conn, root, &mut s);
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
                            settings_changed(&conn, root, &mut s);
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
                        settings_changed(&conn, root, &mut s);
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
                            window::force_float(id, !was_floating);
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
                            layout::restack_managed_clients(&conn, &s);
                            arrange(&conn, root, &mut s);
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
                        Ok(_) => arrange(&conn, root, &mut s),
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
            // The action has completed its complete logical state transition.
            snapshot_signal.notify();
        }
        if BLACK_OUT.swap(false, std::sync::atomic::Ordering::SeqCst)
            || (should_shutdown && blackout_enabled())
        {
            black_out(&conn, root);
        }
        if UN_BLACK.swap(false, std::sync::atomic::Ordering::SeqCst) {
            // A refused power request must not leave a black screen over a desktop that keeps running.
            remove_old_curtain(&conn, root);
            if let Some(screen) = conn.setup().roots.iter().find(|screen| screen.root == root) {
                let _ = conn.change_window_attributes(
                    root,
                    &ChangeWindowAttributesAux::new().background_pixel(screen.white_pixel),
                );
                let _ = conn.flush();
            }
        }
        if should_shutdown {
            info!("orderly shutdown requested over IPC");
            break;
        }
        let event = conn.poll_for_event()?;
        if let Some(event) = &event {
            handling = Some((Instant::now(), event_kind(event)));
        }
        // Do not rebuild snapshots for high-rate pointer/rail noise. Pointer
        // motion and release matter only during a managed drag; key release
        // publishes through request_shell when it actually changes shell state.
        let mut publishes_drag_motion = false;
        let publishes_event = match &event {
            Some(Event::MotionNotify(_)) => {
                publishes_drag_motion = publication::drag_snapshot_publish_due(
                    drag.is_some(),
                    last_drag_publish,
                    Instant::now(),
                );
                drag_publish_pending |= drag.is_some() && !publishes_drag_motion;
                publishes_drag_motion
            }
            Some(Event::ButtonRelease(_)) => drag.is_some(),
            Some(Event::LeaveNotify(_)) | Some(Event::KeyRelease(_)) => false,
            Some(_) => true,
            None => false,
        };
        match event {
            Some(Event::RandrNotify(_)) => {
                let mut s = state.lock().unwrap();
                let width = s.root_width.min(u16::MAX as u32) as u16;
                let height = s.root_height.min(u16::MAX as u32) as u16;
                monitor::refresh_monitor_state(&conn, root, &mut s, width, height);
                if let Err(error) = publish_workarea(&conn, root, net_workarea, &s) {
                    warn!(%error,"failed to refresh workarea after RandR resource change");
                }
            }
            Some(Event::RandrScreenChangeNotify(event)) => {
                let mut s = state.lock().unwrap();
                monitor::refresh_monitor_state(&conn, root, &mut s, event.width, event.height);
                if let Err(error) = publish_workarea(&conn, root, net_workarea, &s) {
                    warn!(%error,"failed to refresh workarea after screen resize");
                }
            }
            Some(Event::PropertyNotify(e)) => {
                if e.atom == u32::from(AtomEnum::WM_CLASS) {
                    let class = window::read_wm_class(&conn, e.window);
                    let mut s = state.lock().unwrap();
                    if let Some(window) = s.clients.get_mut(&e.window) {
                        window.class = class;
                    }
                }
                if e.atom == name || e.atom == u32::from(AtomEnum::WM_NAME) {
                    let title = window::read_title(&conn, e.window, name);
                    let mut s = state.lock().unwrap();
                    if let Some(window) = s.clients.get_mut(&e.window) {
                        window.title = title;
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
                                || window::float_forced(window.id)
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
                                || window::float_forced(window.id)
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
                    arrange(&conn, root, &mut s);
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
                let shell_window =
                    window::read_wm_class(&conn, e.window).contains("mrx-qtquick-probe");
                let mirror = !dock && !shell_window && window::is_mirror_window(&conn, e.window);
                let camera = !dock && !shell_window && window::is_camera_window(&conn, e.window);
                let class_floats = mirror || camera || window::wm_class_floats(&conn, e.window);
                window::force_float(e.window, class_floats || shell_window);
                let mut floating = dock
                    || shell_window
                    || transient_for != 0
                    || has_fixed_size(size_hints.as_ref())
                    || class_floats;
                let title = window::read_title(&conn, e.window, name);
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
                    && window::has_class(&conn, e.window, "mrx-connect")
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
                    window::force_float(e.window, true);
                    floating = true;
                }
                let class_floats = connect_floats
                    || (!dock && !shell_window && window::wm_class_floats(&conn, e.window));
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
                            window::has_class(&conn, c.id, "mrx-connect")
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
                        let (rect, moved) = window::mirror_placement(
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
                } else if camera {
                    // The camera self-view is a mini window in a corner, not a centred panel.
                    let gap = s.settings.appearance.gaps;
                    s.monitors
                        .iter()
                        .find(|m| m.name == assigned_monitor)
                        .map(|m| monitor_workarea(m, &s.docks, s.root_width, s.root_height))
                        .map(|area| {
                            window::camera_placement(
                                area,
                                mrx_core::layout::Rect {
                                    x: i32::from(g.x),
                                    y: i32::from(g.y),
                                    width: u32::from(g.width),
                                    height: u32::from(g.height),
                                },
                                gap.max(16),
                            )
                        })
                } else if class_floats {
                    s.monitors
                        .iter()
                        .find(|m| m.name == assigned_monitor)
                        .map(|m| monitor_workarea(m, &s.docks, s.root_width, s.root_height))
                        .map(window::centered_float_rect)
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
                        .map(|area| {
                            // A dialog opens over the window it belongs to, not at a screen edge.
                            let parent =
                                s.clients
                                    .get(&transient_for)
                                    .map(|p| mrx_core::layout::Rect {
                                        x: p.x,
                                        y: p.y,
                                        width: p.width,
                                        height: p.height,
                                    });
                            window::dialog_rect(area, parent, g.width as u32, g.height as u32)
                        })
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
                        class: window::read_wm_class(&conn, e.window),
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
                // A client may ask to start fullscreen or maximized by setting the state
                // before it maps.
                let fullscreen = !dock && initial_states.contains(&net_wm_state_fullscreen);
                let horz = !dock && initial_states.contains(&net_wm_state_maximized_horz);
                let vert = !dock && initial_states.contains(&net_wm_state_maximized_vert);
                if fullscreen || horz || vert {
                    let monitor = s.clients[&e.window].monitor.clone();
                    let target = state_rect(&s, &monitor, initial, fullscreen, horz, vert);
                    if horz || vert {
                        s.restore_geometry.insert(e.window, (initial, floating));
                    }
                    // Like the runtime requests: maximized windows float at their maximized
                    // rectangle; a fullscreen one remembers where to return to.
                    let remembered = if horz || vert {
                        state_rect(&s, &monitor, initial, false, horz, vert)
                    } else {
                        initial
                    };
                    if let Some(client) = s.clients.get_mut(&e.window) {
                        client.fullscreen = fullscreen;
                        client.maximized_horz = horz;
                        client.maximized_vert = vert;
                        client.floating |= horz || vert;
                        client.x = remembered.x;
                        client.y = remembered.y;
                        client.width = remembered.width;
                        client.height = remembered.height;
                    }
                    let border = if fullscreen {
                        0
                    } else {
                        s.settings.appearance.border_width
                    };
                    let _ = conn.configure_window(
                        e.window,
                        &ConfigureWindowAux::new()
                            .x(target.x)
                            .y(target.y)
                            .width(target.width)
                            .height(target.height)
                            .border_width(border),
                    );
                }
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
                layout::restack_managed_clients(&conn, &s);
                if let Err(error) =
                    publish_client_lists(&conn, root, clientlist, clientlist_stacking, &s)
                {
                    warn!(%error,"failed to publish EWMH client lists");
                }
                arrange(&conn, root, &mut s);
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
            // A layout change or xmodmap moved keys: grab the shortcuts where they are now.
            Some(Event::MappingNotify(e)) if e.request != xproto::Mapping::POINTER => {
                match build_keymap(&conn) {
                    Ok(next) => {
                        grab_shortcuts(&conn, root, &next, rail_hover);
                        keymap = next;
                        let _ = conn.flush();
                    }
                    Err(error) => warn!(%error, "could not reload the keyboard map"),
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
                    window::force_float(e.window, false);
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
                    restore_focus(
                        &conn,
                        root,
                        &mut s,
                        wm_protocols,
                        wm_take_focus,
                        net_active_window,
                    );
                }
                layout::restack_managed_clients(&conn, &s);
                if dock_removed {
                    let _ = publish_workarea(&conn, root, net_workarea, &s);
                }
                arrange(&conn, root, &mut s);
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
                restore_focus(
                    &conn,
                    root,
                    &mut s,
                    wm_protocols,
                    wm_take_focus,
                    net_active_window,
                );
                layout::restack_managed_clients(&conn, &s);
                arrange(&conn, root, &mut s);
            }
            Some(Event::ConfigureRequest(e)) => {
                let managed = state.lock().unwrap().clients.get(&e.window).cloned();
                if let Some(window) = managed {
                    if window.floating
                        && !window.fullscreen
                        && window::is_mirror(&window.class, &window.title)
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
                                window::mirror_resized(area, old, width, height)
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
                        layout::restack_managed_clients(&conn, &s);
                    } else if window.floating
                        && !window.fullscreen
                        && window.transient_for != 0
                        && !window.class.contains("mrx-qtquick-probe")
                    {
                        // A dialog keeps its place over its parent. Toolkits often ask for a corner or
                        // an edge after mapping; the size is honoured, the position is not. The shell's
                        // own popup is transient for the bar too but places itself (it moves between
                        // the notification panel and the control centre), so it is not treated so.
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
                        let mut s = state.lock().unwrap();
                        let area = s
                            .monitors
                            .iter()
                            .find(|m| m.name == window.monitor)
                            .map(|m| monitor_workarea(m, &s.docks, s.root_width, s.root_height));
                        let parent =
                            s.clients
                                .get(&window.transient_for)
                                .map(|p| mrx_core::layout::Rect {
                                    x: p.x,
                                    y: p.y,
                                    width: p.width,
                                    height: p.height,
                                });
                        let rect = match area {
                            Some(area) => window::dialog_rect(area, parent, width, height),
                            None => mrx_core::layout::Rect {
                                x: window.x,
                                y: window.y,
                                width,
                                height,
                            },
                        };
                        let _ = conn.configure_window(
                            e.window,
                            &ConfigureWindowAux::new()
                                .x(rect.x)
                                .y(rect.y)
                                .width(rect.width)
                                .height(rect.height),
                        );
                        if let Some(client) = s.clients.get_mut(&e.window) {
                            client.x = rect.x;
                            client.y = rect.y;
                            client.width = rect.width;
                            client.height = rect.height;
                        }
                        send_configure_notify(&conn, e.window);
                        layout::restack_managed_clients(&conn, &s);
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
                        layout::restack_managed_clients(&conn, &s);
                    } else {
                        send_configure_notify(&conn, e.window);
                        let mut s = state.lock().unwrap();
                        arrange(&conn, root, &mut s);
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
                            KeyAction::Launcher => {
                                request_shell(&state, &snapshot_signal, "launcher")
                            }
                            KeyAction::Shell(name) => request_shell(&state, &snapshot_signal, name),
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
                                        if window::is_floating_class(class) {
                                            window::expect_floating_window();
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
                                locker::lock_screen(&mut locker)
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
                    request_shell(&state, &snapshot_signal, "launcher");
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
                        snapshot_signal.notify();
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
                        let x = i32::from(ox) + dx;
                        let y = i32::from(oy) + dy;
                        let _ = conn.configure_window(
                            d.window,
                            &ConfigureWindowAux::new()
                                .x(x)
                                .y(y)
                                .stack_mode(xproto::StackMode::ABOVE),
                        );
                        if let Some(client) = state.lock().unwrap().clients.get_mut(&d.window) {
                            client.x = x;
                            client.y = y;
                        }
                    } else if d.tiled && d.bsp_before.is_some() {
                        // Dwindle: move just the edge(s) nearest to where the grab began.
                        let mut s = state.lock().unwrap();
                        if let Some((key, before)) = d.bsp_before.as_ref() {
                            let area = layout::tiling_area_for(&s, &key.0);
                            let gap = s.settings.appearance.gaps;
                            let left = i32::from(d.start_x) < i32::from(ox) + i32::from(ow) / 2;
                            let top = i32::from(d.start_y) < i32::from(oy) + i32::from(oh) / 2;
                            let mut tree = before.clone();
                            tree.resize(
                                d.window,
                                layout::bsp_area(area, gap),
                                gap,
                                (left, top),
                                (dx, dy),
                            );
                            s.bsp.borrow_mut().insert(key.clone(), tree);
                        }
                        arrange(&conn, root, &mut s);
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
                        arrange(&conn, root, &mut s);
                    } else {
                        let width = (i32::from(ow) + dx).max(80) as u32;
                        let height = (i32::from(oh) + dy).max(60) as u32;
                        let _ = conn.configure_window(
                            d.window,
                            &ConfigureWindowAux::new().width(width).height(height),
                        );
                        if let Some(client) = state.lock().unwrap().clients.get_mut(&d.window) {
                            client.width = width;
                            client.height = height;
                        }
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
                        let width = (i32::from(ow) + i32::from(e.root_x) - i32::from(d.start_x))
                            .max(80) as u32;
                        let height = (i32::from(oh) + i32::from(e.root_y) - i32::from(d.start_y))
                            .max(60) as u32;
                        let _ = conn.configure_window(
                            d.window,
                            &ConfigureWindowAux::new().width(width).height(height),
                        );
                        if let Some(client) = s.clients.get_mut(&d.window) {
                            client.width = width;
                            client.height = height;
                        }
                    }
                    if d.button == 1 && !d.tiled {
                        adopt_dropped_window(&conn, &mut s, d.window, desktop);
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
                    arrange(&conn, root, &mut s);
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
                            layout::restack_managed_clients(&conn, &s);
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
                    arrange(&conn, root, &mut s);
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
                            arrange(&conn, root, &mut s);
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
                            layout::restack_managed_clients(&conn, &s);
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
                                arrange(&conn, root, &mut s);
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
                                    layout::restack_managed_clients(&conn, &s);
                                    arrange(&conn, root, &mut s);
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
                        arrange(&conn, root, &mut s);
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
                let timeout = if drag_publish_pending {
                    publication::drag_snapshot_wait_timeout(last_drag_publish, Instant::now())
                } else {
                    // Only the periodic checks below need this tick (shortcut file, locker,
                    // monitor safety net); X events, actions and drags wake the loop themselves.
                    Duration::from_millis(1000)
                };
                wait::readable(
                    &[std::os::fd::AsRawFd::as_raw_fd(conn.stream()), wakeup.fd()],
                    Some(timeout),
                );
                wakeup.drain();
            }
        }
        if publishes_event {
            if publishes_drag_motion {
                last_drag_publish = Instant::now();
            }
            drag_publish_pending = false;
            snapshot_signal.notify();
        } else if publication::drag_snapshot_pending_publish_due(
            drag.is_some(),
            drag_publish_pending,
            last_drag_publish,
            Instant::now(),
        ) {
            drag_publish_pending = false;
            last_drag_publish = Instant::now();
            snapshot_signal.notify();
        }
        if let Some(child) = locker.as_mut() {
            if !matches!(child.try_wait(), Ok(None)) {
                locker = None;
            }
        }
        // A locker that died while the marker file exists did not unlock: start it again.
        if locker.is_none()
            && locker::should_restart_locker(
                locker::lock_marker_exists(),
                last_lock_start.elapsed(),
            )
            && !locker::locker_process_alive()
        {
            last_lock_start = Instant::now();
            locker::lock_screen(&mut locker);
        }
        // Reap launched applications without blocking the WM event loop. Child
        // handles are polled alongside X11 events and completed records are bounded.
        {
            let mut s = state.lock().unwrap();
            remember_focus(&mut s);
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
                    grab_shortcuts(&conn, root, &next, rail_hover);
                    keymap = next;
                    let _ = conn.flush();
                    info!("shortcuts reloaded");
                }
            }
        }
        // RandR notifications are selected, so this is only a safety net.
        if last_monitor_refresh.elapsed() >= Duration::from_secs(2) {
            let mut s = state.lock().unwrap();
            let width = s.root_width.min(u16::MAX as u32) as u16;
            let height = s.root_height.min(u16::MAX as u32) as u16;
            if monitor::refresh_monitor_state(&conn, root, &mut s, width, height) {
                snapshot_signal.notify();
            }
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
    // Nothing stays focused across a switch: an empty target workspace must not leave a
    // hidden window as the one that shortcuts act on. A target below gets focus again.
    for window in state.clients.values_mut() {
        window.focused = false;
    }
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

fn arrange(conn: &RustConnection, _root: Window, s: &mut State) {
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
        // Keep only IDs in the hot layout path; cloning full WindowInfo values
        // here would copy titles/classes on every drag/resize frame.
        let mut visible: Vec<u32> = s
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
            .map(|w| w.id)
            .collect();
        if visible.is_empty() {
            continue;
        }
        visible.sort_by_key(|id| (s.slots.get(id).copied().unwrap_or(u64::from(*id)), *id));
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
            let inner = layout::bsp_area(area, gap);
            let key = (monitor.name.clone(), active_workspace_for(s, &monitor.name));
            let mut trees = s.bsp.borrow_mut();
            let tree = trees.entry(key).or_default();
            tree.sync(&visible, s.bsp_hint.get(), inner, gap);
            let placed: BTreeMap<u32, mrx_core::layout::Rect> =
                tree.rects(inner, gap).into_iter().collect();
            visible
                .iter()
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
        for (window_id, rect) in visible.iter().zip(rects.iter()) {
            let constrained = constrain_rect(*rect, s.size_hints.get(window_id));
            let aux = ConfigureWindowAux::new()
                .x(constrained.x)
                .y(constrained.y)
                .width(constrained.width)
                .height(constrained.height)
                .border_width(s.settings.appearance.border_width);
            if let Err(error) = conn.configure_window(*window_id, &aux) {
                warn!(window = *window_id, %error, "failed to apply window geometry");
            } else if let Some(client) = s.clients.get_mut(window_id) {
                // IPC snapshots use the WM-owned geometry cache; keep it aligned
                // with every successful layout publication, not only X11 itself.
                client.x = constrained.x;
                client.y = constrained.y;
                client.width = constrained.width;
                client.height = constrained.height;
            }
        }
    }
}

/// The tiling area inside the outer gap, as the other layouts compute it.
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

/// Everything a change of settings has to bring up to date, however the settings were
/// changed: compositor effects, border widths and the layout.
fn settings_changed(conn: &RustConnection, root: Window, s: &mut State) {
    sync_effects(s);
    if let Err(error) = apply_workspace_settings(conn, root, s) {
        warn!(%error, "could not apply the workspace settings");
    }
    for window in s
        .clients
        .values()
        .filter(|w| !w.dock && !w.fullscreen && !w.class.contains("mrx-qtquick-probe"))
    {
        let _ = conn.configure_window(
            window.id,
            &ConfigureWindowAux::new().border_width(s.settings.appearance.border_width),
        );
    }
    arrange(conn, root, s);
}

/// The EWMH properties that follow from the configured workspaces.
fn publish_desktops(conn: &RustConnection, root: Window, state: &State) -> Result<()> {
    let count = state.settings.workspace.count;
    let mut names = Vec::new();
    for index in 0..count {
        match state.settings.workspace.names.get(index) {
            Some(label) => names.extend_from_slice(label.as_bytes()),
            None => names.extend_from_slice((index + 1).to_string().as_bytes()),
        }
        names.push(0);
    }
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        intern(conn, "_NET_NUMBER_OF_DESKTOPS")?,
        AtomEnum::CARDINAL,
        &[count as u32],
    )?;
    conn.change_property8(
        xproto::PropMode::REPLACE,
        root,
        intern(conn, "_NET_DESKTOP_NAMES")?,
        intern(conn, "UTF8_STRING")?,
        &names,
    )?;
    conn.change_property32(
        xproto::PropMode::REPLACE,
        root,
        intern(conn, "_NET_DESKTOP_VIEWPORT")?,
        AtomEnum::CARDINAL,
        &vec![0u32; count * 2],
    )?;
    publish_workarea(conn, root, intern(conn, "_NET_WORKAREA")?, state)
}

/// Lowering the count must not leave windows, or a monitor, on a workspace that
/// can no longer be reached.
fn apply_workspace_settings(conn: &RustConnection, root: Window, s: &mut State) -> Result<()> {
    let count = s.settings.workspace.count.max(1) as u32;
    let desktop = intern(conn, "_NET_WM_DESKTOP")?;
    let stranded: Vec<u32> = s
        .clients
        .values()
        .filter(|w| !w.dock && w.workspace > count)
        .map(|w| w.id)
        .collect();
    for id in &stranded {
        if let Some(window) = s.clients.get_mut(id) {
            window.workspace = count;
        }
        conn.change_property32(
            xproto::PropMode::REPLACE,
            *id,
            desktop,
            AtomEnum::CARDINAL,
            &[count - 1],
        )?;
    }
    let atoms = WorkspaceAtoms {
        current: intern(conn, "_NET_CURRENT_DESKTOP")?,
        wm_state: intern(conn, "WM_STATE")?,
        net_wm_state: intern(conn, "_NET_WM_STATE")?,
        net_wm_state_hidden: intern(conn, "_NET_WM_STATE_HIDDEN")?,
        net_active_window: intern(conn, "_NET_ACTIVE_WINDOW")?,
    };
    // Switching also maps and unmaps, so it covers windows that were just moved.
    let focused = s
        .monitors
        .iter()
        .find(|m| m.focused)
        .map(|m| m.name.clone());
    let mut switch: Vec<(String, u32)> = s
        .monitors
        .iter()
        .map(|m| (m.name.clone(), active_workspace_for(s, &m.name)))
        .filter(|(name, active)| {
            *active > count
                || (!stranded.is_empty()
                    && s.clients
                        .values()
                        .any(|w| &w.monitor == name && w.workspace == count))
        })
        .collect();
    // The focused monitor goes last, so it stays the focused one.
    switch.sort_by_key(|(name, _)| Some(name) == focused.as_ref());
    let switched = !switch.is_empty();
    for (monitor, active) in switch {
        switch_monitor_workspace(conn, root, s, &monitor, active.min(count), atoms);
    }
    if switched {
        if let Some(name) = focused {
            set_focused_monitor(s, &name);
        }
    }
    publish_desktops(conn, root, s)
}

/// Returns whether the running settings changed.
fn apply_setting(s: &mut State, key: &str, value: serde_json::Value) -> Result<bool> {
    // Apply to a candidate copy first. Invalid values must never poison the
    // in-memory runtime state if validation or persistence fails.
    // The file is the base, so edits made by hand since it was loaded are kept, and
    // one that no longer parses is refused rather than replaced.
    let exists = Settings::path().exists();
    let base = if exists {
        Settings::load()?
    } else {
        s.settings.clone()
    };
    let mut candidate = base.clone();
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
    // Nothing is written when the file would not change.
    if candidate != base || !exists {
        candidate.save_atomic()?;
    }
    let changed = candidate != s.settings;
    s.settings = candidate;
    Ok(changed)
}
