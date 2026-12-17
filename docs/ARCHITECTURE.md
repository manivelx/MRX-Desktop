# Architecture and implementation contracts

## Process model

`mrx-wm` owns the X11 `SubstructureRedirect` selection and is the only window-manager process. It publishes root EWMH metadata and manages client/workspace state. `mrxctl` is a stateless Unix-domain socket client. Quickshell is a presentation process and must not own window-management policy.

## IPC protocol (v3)

- Socket: `$XDG_RUNTIME_DIR/mrx.sock` (0600). When `XDG_RUNTIME_DIR` is unset, MRX uses a private per-user fallback runtime directory.
- Transport: newline-delimited JSON over a local Unix socket; request/reply commands use one connection, while `subscribe` keeps a connection open for snapshot events. No TCP listener.
- Each request carries `protocol_version` and a client-side `request_id`. The server rejects incompatible versions and echoes the ID; `mrxctl` verifies both before accepting a response or event.
- The server bounds request framing, socket read/write timeouts and concurrent client workers. It refuses to replace a non-socket at the IPC path.
- `Request::Subscribe` streams an initial snapshot and change-only snapshots. `mrxctl subscribe` validates the event envelope and emits newline-delimited snapshots for Quickshell's `SplitParser`.
- `Request::MoveWindowToMonitor` moves a managed client to a named output and a monitor-local workspace. The WM validates both targets, preserves floating-window placement relative to the destination monitor, updates EWMH desktop visibility, and returns structured `monitor_not_found`, `window_not_found`, `window_is_sticky` or workspace errors.
- Snapshot subscriptions wait on a shared state-change generation. WM/X11 transitions, completed actions, shell requests and notification-store changes wake subscribers; they coalesce to the latest complete snapshot. A bounded 100 ms wait remains solely for idle peer-disconnect detection. Quickshell reconnects and uses a slow one-shot snapshot fallback while the stream is unavailable.
- Snapshot window geometry is sourced from the WM-owned client state. Every layout pass updates cached tiled geometry from the constrained rectangles it applies; floating move/resize updates the same cache from pointer geometry. Publish the state change only after these updates, so subscribers never receive stale dimensions merely because the X server's ConfigureNotify has not yet been processed.
- Mutating requests return stable operation IDs and can be polled through `Request::GetOperation`; results expose queued/succeeded/failed states, bounded retention and structured error codes. `Request::Health` reports PID, uptime, managed clients, monitors, active IPC clients and operation counts. `Request::Shutdown` exits the event loop cleanly, removes the socket and clears WM-owned root properties. `session/mrx-wm-supervisor` owns the WM child, waits for IPC health, restarts abnormal exits with capped exponential backoff, and does not restart a clean IPC shutdown. Xvfb kills the child and verifies recovery. Snapshot subscription events carry a monotonic sequence number. Health exposes active subscriptions, event/byte totals, disconnects, slow-client drops, write timeouts, maximum write latency, snapshot build/serialization counts and durations, serialized bytes, signal generation and idle wait timeouts. Socket write timeouts drop stalled subscribers; a UnixStream saturation unit test and Xvfb high-rate sequence/lifecycle test cover this behavior.

## Settings

Runtime settings are owned by the Rust window manager. The `set` request parses a typed JSON value for a supported key, applies it to a candidate settings copy, validates the candidate, atomically writes TOML and only then swaps it into runtime state. Invalid types, unknown keys or out-of-range values are rejected without replacing the current configuration. A bounded in-memory undo stack supports rollback; reset-to-defaults and validated named profile import/export use atomic TOML writes under `profiles/`. History persistence across restarts, multi-setting transactions and rollback UI remain outstanding.

## X11 policy

The WM uses `x11rb` and explicit protocol extension features. It handles common ICCCM/EWMH behaviors incrementally and is tested against Xvfb and simple X11 clients. Clients are not all ordinary toplevels: startup adoption skips override-redirect windows; transient/fixed-size clients float; dock clients are sticky, excluded from ordinary workspace tiling and may reserve monitor workarea through partial/legacy struts.

Implemented protocol areas include polite `WM_DELETE_WINDOW`, `WM_TAKE_FOCUS` negotiation, `WM_STATE`, `WM_HINTS` urgency, common `WM_NORMAL_HINTS`, desktop metadata, client lists/stacking, current desktop, per-window desktop, close/active requests, basic fullscreen state horizontal/vertical maximize with original-geometry restoration, hidden/minimize handling with ICCCM `WM_CHANGE_STATE`, and mutually exclusive ABOVE/BELOW state requests. Startup adoption now reads existing EWMH state atoms, ICCCM IconicState and per-window desktop properties for already-viewable clients and unmapped iconic clients. Managed clients are now reconciled in stable BELOW, normal, ABOVE, dock and fullscreen layers after state changes and lifecycle/configure events. Exact restoration of geometry when a different WM exits while a client is maximized, unmanaged override-redirect stacking interactions and advanced withdrawal/nested-dialog focus edge cases still need work. ICCCM `WM_TRANSIENT_FOR` parents are tracked; transient/fixed-size clients float, EWMH modal state is adopted, and focus requests redirect to the deepest visible modal descendant.

## Monitor model

RandR 1.5 monitor objects are preferred, with active-CRTC fallback. The WM refreshes on RandR notifications and reconciles periodically for servers that do not report monitor-object changes reliably. Workspaces are local to a monitor; identical workspace numbers on different outputs are distinct state instances. The EWMH root `_NET_WORKAREA` remains a root-screen compatibility view; monitor-specific workareas are used internally for tiling.

Xvfb virtual-monitor coverage does not replace physical EDID, hotplug, mixed-resolution or mixed-DPI tests.

## Graphics and animations

The production compositor is integrated into `mrx-wm` in `crates/mrx-wm/src/compositor.rs`. It starts by default when the WM starts; `MRX_COMPOSITOR=off` or `MRX_COMPOSITOR=none` disables it for test sessions. It obtains the screen-specific `_NET_WM_CM_Sn` selection before manually redirecting root subwindows, renders through the Composite Overlay Window with XRender, and owns its own X11 connection and compositor resources. If initialization or the compositor thread fails, the WM keeps managing windows without visual effects.

The settings field `compositor.backend` defaults to `mrx`. The legacy value `picom` remains accepted for compatibility and is normalized to the built-in MRX backend; it does not launch a Picom process. The MRX session does not start a separate compositor process and does not modify the user's Picom configuration.

The separate `mrx-compositor` crate is an independent XRender prototype/diagnostic binary. It is not launched by `mrx-session` and must not be run alongside the built-in compositor or another compositor on the same X screen.

The integrated compositor and workspace-slide path have Xvfb smoke coverage. This is software-server validation only: physical GT 740/NVIDIA 470 acceleration, frame pacing, long-running stability and multi-monitor behavior remain unverified. Do not infer hardware acceleration from virtual-display CI. See [the compositor ownership and lifecycle details](COMPOSITOR-ARCHITECTURE.md).
## Session safety

MRX owns only its own binaries, session entry and MRX-specific configuration/shell directories. Its installer is experimental and user-scoped. It must not broadly kill processes, change SDDM defaults, replace the existing lock screen, or mutate the user's BSPWM/end4 sessions.
