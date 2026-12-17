# IPC State Publication Audit

Status: source audit completed and event-driven publication implemented; CI and expanded stress acceptance are tracked separately.
Branch: `mrx/architecture-optimization`
Scope: preserve the public IPC v3 request/response and subscription contract.

## Executive finding

The current subscription publisher is correct by periodic reconciliation, but it is not event-driven. Each subscriber independently wakes on a 100 ms cadence, locks the complete WM state, builds a complete `Snapshot`, and compares it structurally with its previous value. JSON serialization and socket writes happen only after a structural change, but snapshot construction and the wakeup still happen on every tick.

Replacing this loop with notifications is feasible, but a simple revision counter or condition variable is not safe yet. Snapshot-visible data is mutated from the X11/action event loop, IPC request handling, and the independent D-Bus notification service. Notification expiry also changes the snapshot without an X11 event. All of these sources must participate in a publication protocol.

## 1. Exact snapshot contract

The authoritative construction is `snapshot(&State)` in `crates/mrx-wm/src/main.rs` (around lines 410–460).

| Snapshot member | Source | What makes it change |
|---|---|---|
| `sequence` | Set by subscription publisher; absent in direct `Snapshot` requests | Publisher sequence assignment |
| `protocol_version` | Compile-time IPC protocol constant | Not runtime mutable |
| `compositor` | Static `"mrx-x11"` value | Not runtime mutable |
| `active_workspace` | Derived from focused monitor and `active_by_monitor` | Focused monitor or active workspace changes |
| `workspaces` | Derived from monitors, workspace settings/names, active workspace and non-dock client counts | Client map, dock classification, monitor topology, workspace count/names, active workspace |
| `windows` | Cloned values from `State.clients` | Any serialized `WindowInfo` field or membership/order change |
| `settings` | Clone of `State.settings` | Settings load/reload/edit/reset/undo/import |
| `monitors` | Clone plus derived active-workspace/focused fields | Monitor topology, focused monitor, per-monitor active workspace |
| `notifications` | `NotificationStore::list()` under its own mutex | Notify, replace, close/dismiss, expiry |
| `shell_request` | Clone of `State.shell_request` | Shell request publication |

Fields such as process records, operation history, health counters, subscription metrics, startup time and child-process handles are not part of the current `Snapshot`. They must not trigger snapshot publication unless the public snapshot contract is deliberately expanded.

## 2. Mutation-source inventory

### A. X11 and WM event loop

The main event loop owns the X11 connection and performs most client/monitor changes while holding the state mutex. Relevant paths include:

- Startup adoption of existing windows: client order, size hints, docks, client records, restore geometry and initial focus (around lines 2,180–2,420).
- IPC action dispatch: workspace switching, focus, close, move, floating/layout changes and settings operations (around lines 2,430–3,180).
- RandR notifications and screen-size changes: monitor reconciliation and workarea updates (around lines 3,170 onward and `refresh_monitor_state`, around line 5,020).
- Property notifications: class, urgency, size hints, struts, transient/modal/state metadata (around lines 3,190–3,360).
- Map/configure/unmap/destroy/client-message/focus/input events: client membership, geometry, workspace, monitor, minimized/fullscreen/floating/focus/stacking state (roughly lines 3,470–4,950).
- Monitor reconciliation updates root dimensions, monitor list, active workspace map and migrates windows from removed monitors (around lines 5,020–5,100).
- Workspace switch helpers update `active_by_monitor`, focused monitor, window visibility/focus and arrange geometry (around lines 5,100–5,220).
- Settings application replaces `State.settings` after validation and persistence (around lines 5,450–5,535); the action dispatcher also has reload, undo, reset and profile-import paths.

These paths are numerous and often update several snapshot-visible fields in one critical section. A publisher must be signalled after the complete logical mutation, not halfway through it.

### B. IPC request worker

`handle_ipc_connection` handles direct snapshot reads and notification actions. It is separate from the X11 event loop:

- `Request::Snapshot` builds a one-shot snapshot synchronously.
- `Request::DismissNotification` mutates the shared notification store.
- `Request::InvokeNotificationAction` mutates the store's pending action queue; the visible notification list may or may not change immediately, depending on store semantics.
- Mutating WM requests enqueue an `Action`; the event loop later applies them.
- `enqueue_operation` updates operation history, but operation history is not snapshot-visible.

A notification dismissal must wake snapshot subscribers if and only if it changes the visible notification list. Invoking an action should not be treated as a visible-list change unless the store actually changes that list.

### C. Independent notification service

`crates/mrx-wm/src/notifications.rs` shares the same `Arc<Mutex<NotificationStore>>` with the WM:

- D-Bus `Notify` inserts/replaces a notification and sets extras.
- D-Bus `CloseNotification` closes an entry.
- A background service thread wakes every 100 ms, expires notifications and drains closed/invoked signal queues.
- Expiry can change `Snapshot.notifications` even when no WM/X11 event occurs.

This is a distinct producer thread. It cannot safely update a WM-owned revision counter unless the publication signal is shared with it. The current shared store API does not expose a change callback in the inspected integration.

### D. Shell requests

`request_shell` writes `State.shell_request` under the WM state mutex. It derives the monitor at request time. All call sites must be enumerated and routed through a common publication-aware helper before relying on a revision counter.

### E. Background process supervision

The event loop polls child processes and updates `State.processes` when they exit. This is not snapshot-visible today, so it should not wake snapshot subscribers. It remains relevant to process-list IPC requests only.

## 3. Existing subscription lifecycle and guarantees

`stream_ipc_snapshots` (around lines 522–600):

1. Sets a 2-second socket write timeout.
2. Sends a newline-framed subscription acknowledgement carrying the caller's request ID.
3. Increments active-subscription metrics and installs a drop guard.
4. Clones the stream and sets a 100 ms read timeout on the clone to detect peer disconnects while idle.
5. Rebuilds a full snapshot every loop and compares it structurally with the last successfully sent snapshot.
6. Increments the shared sequence counter only when this subscriber detects a changed snapshot.
7. Sends a complete newline-framed `Response` containing request ID, snapshot and sequence.
8. Records write bytes/latency/timeouts; slow readers are disconnected when writes time out.
9. Detects client EOF on the probe stream and rejects unexpected client data.

The IPC server caps concurrent clients at 32 (see `serve_ipc`). A subscription occupies one client worker and two socket handles. Each subscriber currently has an independent `previous` snapshot and polling loop.

### Sequence semantics to preserve or clarify

The sequence counter is global in `State`, while change detection is per subscriber. With multiple subscribers, one subscriber can increment the global counter between another subscriber's events. Thus each subscriber receives monotonically increasing values, but gaps can occur because other subscribers also publish. Do not silently change this behaviour as part of an internal optimization without checking client assumptions and tests.

## 4. Concurrency and missed-update hazards

1. **Multiple writers:** WM state changes occur in the event loop; notifications change under a separate store mutex and background service.
2. **Nested lock order:** snapshot construction holds the WM state mutex and then locks the notification store. New callbacks must not acquire these locks in the reverse order or they could deadlock.
3. **Notification race:** a notification can change between snapshot construction and a subscriber registering/waiting for a change. A correct design needs an atomic observe-current-revision / wait protocol or a broadcast mechanism whose receiver is registered before the initial snapshot.
4. **Coalescing:** a slow subscriber may safely receive the latest complete snapshot rather than every intermediate state, but it must never miss the final state after the last mutation.
5. **Write backpressure:** publication must not block the WM event loop on slow clients. Per-subscriber workers or bounded fan-out remain necessary.
6. **Disconnected peers:** idle disconnect detection must remain prompt without forcing a full snapshot every 100 ms. Socket readiness/polling or a dedicated reader path can be evaluated independently.
7. **Startup ordering:** the initial snapshot must represent all startup-adopted clients and initial monitor/workspace state. The IPC listener/subscribers must not observe a partially initialized state.
8. **No-op updates:** property notifications and repeated state assignments can be no-ops. Compare or classify logical changes before notifying to avoid turning event-driven publication into a noisy event stream.

## 5. Recommended implementation shape

Do not add a bare `State.revision` field yet. First establish one publication primitive with a documented lock order and an atomic subscribe/snapshot protocol.

A viable candidate is a shared, monotonically increasing publication generation plus a condition-variable/watch primitive. The publisher should:

- Register a subscriber against the generation before taking its initial snapshot.
- Take a complete snapshot under a consistent lock order.
- Wait until the generation differs from the last observed generation.
- Rebuild and compare the complete snapshot after wakeup; coalesce multiple mutations into the latest state.
- Keep serialization and socket writes in subscriber workers, never in the X11 event loop.
- Ensure notifications mutate the store and signal the same publication primitive without taking the WM state mutex while holding the store mutex.
- Retain a very low-frequency safety reconciliation only if a source cannot be made notification-aware; document that source explicitly.

Before implementation, compare a shared Condvar, `watch` channel and bounded broadcast channel against the repository's existing dependencies and thread model. Avoid adding a new dependency solely for convenience if the standard library is sufficient.

## 6. Required tests before enabling event-driven publication

- Initial snapshot is delivered exactly once after subscription acknowledgement.
- A mutation between subscriber registration and initial snapshot is not lost.
- Multiple rapid mutations may coalesce, but the latest state is delivered.
- A mutation after a subscriber begins waiting wakes it promptly.
- Two subscribers independently receive current state and monotonically increasing per-stream sequence values; the IPC smoke test drives a workspace change and verifies both receive the latest snapshot.
- Notification insertion, replacement and dismissal wake subscribers; expiry wakeup and no-op expiry are covered by unit tests.
- Shell request changes wake subscribers.
- A no-op event does not publish a duplicate snapshot.
- A slow reader is dropped without blocking the WM event loop or other subscribers.
- Idle client disconnect is detected without rebuilding snapshots on a 100 ms cadence.
- Subscriber cleanup decrements active metrics exactly once.
- Direct `Request::Snapshot` remains correct during concurrent changes.
- Existing IPC v3 framing, request IDs and response schema remain unchanged.

The IPC protocol smoke test also verifies additive snapshot performance fields in `Request::Health`, including direct and streamed snapshot builds/serializations.

## 7. Performance baseline to collect

Measure before and after using the same commit/build/display configuration:

- Idle process CPU and wakeups with 0, 1 and maximum supported subscribers.
- Snapshot construction count and duration.
- Snapshot equality-comparison count and duration.
- Serialization count, bytes and duration.
- Per-subscriber thread count and idle disconnect-detection latency.
- Notification expiry-to-publication latency.
- Active desktop workload: rapid map/unmap/configure/focus/workspace switching.
- RSS/PSS and socket/thread counts under subscriber churn.

Virtual-display results must be labelled separately from physical CachyOS + GT 740/NVIDIA 470xx results.

## 8. Implementation result and remaining acceptance

The branch now implements the shared publication primitive in `crates/mrx-wm/src/publication.rs`:

- The generation is read before the initial snapshot, and the condition-variable wait rechecks it under the same mutex used by producers. A change between registration, snapshot construction and waiting is therefore observed rather than lost.
- WM actions and X11 events notify after their complete dispatch; the monitor safety reconciliation notifies only when monitor topology changes.
- Shell request publication notifies after releasing the WM state mutex.
- Notification insertion/replacement, D-Bus close, expiry, IPC dismissal and IPC action invocation notify after releasing the notification-store mutex.
- Subscriber workers rebuild and compare a full snapshot only after a generation change. The bounded 100 ms wait is retained solely for idle peer-disconnect detection.
- Full-snapshot IPC v3 framing, request IDs, sequence counter, write timeout and bounded IPC client cap remain unchanged.

The publication primitive has unit tests for wakeup, notification-before-wait (no lost wakeup) and timeout. The existing Xvfb subscription test exercises initial snapshot and a workspace change. Static checks now require the publication wiring.

Remaining acceptance:
- Green CI on the exact final branch head.
- Add/execute explicit multi-subscriber, notification insertion/replacement/expiry and idle-disconnect stress tests.
- Measure before/after idle CPU, wakeups and snapshot-build counts with 0, 1 and maximum supported subscribers.
- Keep physical CachyOS + GT 740/NVIDIA 470xx validation separate from virtual CI.

The original warning remains: a partial revision counter wired only to selected action handlers would be unsafe. The implementation deliberately routes the independent notification service and shell-request path through the same signal.


## Source locations reviewed

- `crates/mrx-wm/src/main.rs`: `State`, `snapshot`, `stream_ipc_snapshots`, `handle_ipc_connection`, `serve_ipc`, startup adoption, action dispatch, X11 event dispatch, child reaping, `refresh_monitor_state`, workspace switching, `request_shell`, `apply_setting`.
- `crates/mrx-wm/src/notifications.rs`: D-Bus notification mutation and expiry thread.
- `docs/ARCHITECTURE_OPTIMIZATION_PLAN.md`: existing optimization work packages and acceptance criteria.
