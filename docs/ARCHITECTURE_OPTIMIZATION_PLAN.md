# MRX Architecture Optimization Plan

Status: active engineering work. This document distinguishes source-confirmed observations from changes that still require implementation and validation.

## Safety and scope

- The work is isolated on `mrx/architecture-optimization`.
- The `claude/ui-foundation` branch is a read-only reference and must not be modified.
- This branch is a clean source-tree snapshot based on `development`; it does not inherit the Claude branch's commit ancestry or co-author trailers.
- Preserve Rust as the primary implementation language for the desktop core, WM, compositor and services.
- Preserve the current X11 target, IPC v3 compatibility and existing user desktop configuration.
- Do not claim physical GPU acceleration from Xvfb/software-renderer tests.

## Confirmed observations from the source

1. `crates/mrx-wm/src/main.rs` was 6,484 lines at the start of this optimization checkpoint and is now 5,022 lines after moving unit tests and extracting screen-locker supervision, RandR discovery/reconciliation and window floating/mirror policy. The current extracted modules include `main_tests.rs`, `locker.rs`, `monitor.rs`, `window.rs` and `layout.rs`; `main.rs` remains the WM integration entry point and still owns authoritative WM state, IPC and session lifecycle.
2. `stream_ipc_snapshots` builds initially and then only after a generation change or a two-second safety reconciliation. The 100 ms wait only probes peer disconnects. The safety check logs and signals snapshot changes that had no generation bump. Idle-subscriber integration coverage verifies that 600 ms of 100 ms probes causes no additional builds; drag publication is throttled to 16 ms.
3. The WM event loop uses a 100 ms wait timeout for child reaping, locker supervision and wakeup handling. Monitor reconciliation has a 250 ms safety-net interval. These are intentional safety mechanisms until event coverage is proven; do not remove them blindly.
4. `crates/mrx-wm/src/compositor.rs` already contains dirty-region tracking, rectangle coalescing, blur caching, Present-aware pacing and a single compositor loop. Optimize this implementation rather than introducing a competing production renderer.
5. The repository also contains `crates/mrx-compositor`. Its role must be explicitly classified as prototype, diagnostic or production before any deletion or consolidation.
6. `prototype/qtquick/main.cpp` uses a shared `QQmlEngine` with multiple native `QQuickView` surfaces. The shared engine does not imply a shared scene graph or a single native rendering surface.
7. Qt host timers include popup hover/outside-pointer checks and an opaque-panel shape refresh. Their activation conditions and idle cost need profiling before changing semantics.
8. The latest reviewed CI run passed Rust formatting/tests/Clippy/build, Qt Quick build/QML lint, Xvfb/Xephyr smoke coverage and packaging. These do not prove GT 740/NVIDIA 470 hardware performance.

## Progress recorded on this branch

The following changes are implemented and committed; they do not close the larger work packages below:

- IPC subscriptions use a shared `SnapshotSignal` generation/condition variable. WM actions, X11 events, shell requests, notification insertion/replacement/close/expiry and IPC notification actions wake subscribers. Complete snapshots are structurally compared and serialized only on change. A 100 ms timed wait remains for idle disconnect detection, not snapshot polling.
- Snapshot construction aggregates tiled-window counts once rather than rescanning every client for every monitor/workspace pair; the pure IPC projection now lives in `crates/mrx-wm/src/snapshot.rs`, separate from X11/state ownership.
- Pure ICCCM size-constraint and maximize-geometry helpers have been extracted to `crates/mrx-wm/src/geometry.rs`; pure window-center-to-monitor selection lives in `crates/mrx-wm/src/monitor.rs`, with focused fallback tests and static checks for both module boundaries.
- Compositor ownership is now documented accurately: the integrated `mrx-wm` compositor is the default production path; `mrx-compositor` is a separate prototype/diagnostic binary.
- The WM's existing unit-test modules now live in `crates/mrx-wm/src/main_tests.rs`, keeping the runtime entry point focused on production code while preserving test assertions.
- Screen-locker marker/PID detection, restart policy and process launch now live in `crates/mrx-wm/src/locker.rs`.
- WM_CLASS parsing, floating class policy, forced-float state, mirror-window detection and MRX Connect mirror geometry now live in `crates/mrx-wm/src/window.rs`.
- RandR 1.5 monitor-object discovery, CRTC fallback, automatic/synthetic monitor filtering, topology reconciliation, removed-monitor window migration/clamping, workspace preservation and focused-monitor fallback now live together in `crates/mrx-wm/src/monitor.rs`; startup adoption and periodic topology refresh use the module.

Still outstanding: measured before/after performance baselines, dedicated compositor blur-cache/pixmap/picture/Present timeout stress, deeper Qt Quick native-surface/idle-work profiling and physical GT 740/NVIDIA 470xx acceptance. Further WM module extraction is paused until the corrected IPC path has a physical idle/active baseline and the next measured bottleneck is identified. Notification insertion/replacement/expiry wakeups and no-op expiry are covered by tests; two independent subscribers are verified by the IPC smoke test.

The source-driven IPC publication audit is recorded in `docs/IPC-STATE-PUBLICATION-AUDIT.md`. It maps the snapshot contract, WM/X11 mutation families, IPC notification actions, the independent D-Bus notification/expiry thread, subscription lifecycle, sequence semantics and race conditions, and records the shared publication implementation.

## Priority work packages

### P0 — Establish a reliable baseline

- A read-only live-session collector is available at `scripts/collect-mrx-core-evidence.sh`. It records OS/kernel/GPU/driver/GLX/XRandR state, MRX IPC health and snapshot summary, compositor/shell logs, per-process CPU deltas, RSS/PSS/private-dirty memory and optional NVIDIA utilization/memory/power samples. It writes one evidence directory and does not restart services or change settings. It also records the source commit/branch/worktree state and SHA-256 hashes for available/running MRX executables. See `docs/PERFORMANCE-BASELINE.md` for the controlled idle/active capture procedure.
- Record the exact commit, kernel, driver, renderer, display topology and workload for every benchmark.
- Capture separate idle and active runs on the same machine/build; use the CSV output to compare process CPU and memory.
- Expose low-overhead cumulative IPC health counters for snapshot build count/duration, serialization count/bytes/time, signal generation and idle wait timeouts. These counters are process-lifetime diagnostics returned by `mrxctl health`; compositor frame logging remains opt-in.
- Collect compositor frame-time/damage metrics with `MRX_COMPOSITOR_STATS=1` before starting the WM; the collector includes the resulting runtime log when present.

The collector is syntax-checked in the static CI gate. IPC metrics are exercised by the IPC protocol smoke test. Neither replaces a controlled before/after benchmark or physical acceptance; actual measurements must still be collected on the target session.


### P0 — Event-driven IPC state publication

Implementation is now present on this branch:

- Added a shared standard-library generation/condition-variable signal in `crates/mrx-wm/src/publication.rs`.
- Subscribers register their observed generation before building the initial snapshot, preventing a mutation racing with initial snapshot creation from being lost.
- X11 event processing and completed WM actions signal after their logical state transition; monitor safety reconciliation signals only when topology actually changes.
- Shell requests signal after the state mutex is released.
- D-Bus notification insertion/replacement, close and expiry signal after releasing the notification-store mutex. IPC dismissal and action invocation do the same.
- Subscribers coalesce rapid generations into the latest complete snapshot. IPC v3 framing, request IDs, full-snapshot payloads, sequence assignment, write timeout and bounded client count are unchanged.
- The 100 ms timed wait remains only as an idle peer-disconnect probe; it no longer triggers snapshot construction. The notification service retains its separate expiry polling loop.

Acceptance: Rust and Arch Linux CI run #1453 passed on commit `f67f571`; the existing persistent-subscription Xvfb test and publication primitive wakeup/coalescing/multi-subscriber/timeout unit tests passed. Notification expiry/no-op expiry now have unit coverage, and the IPC protocol smoke test verifies two independent subscribers both receive a workspace-change event. Measured before/after baselines remain outstanding. The source audit and concurrency constraints remain documented in `docs/IPC-STATE-PUBLICATION-AUDIT.md`.


### P0 — Compositor ownership and lifecycle

- Document the production compositor entry point and ownership of the X11 connection, overlay, pixmaps, pictures and damage objects.
- Compare the standalone crate against the integrated compositor for unique features and test coverage.
- Do not run two production compositors on one X screen.
- Consolidate duplicated production responsibilities only after feature parity is demonstrated.
- [x] Basic integrated-compositor Xvfb lifecycle stress: 24 map/resize/unmap/destroy cycles, eight geometry changes per window, WM liveness and stale managed-window cleanup.
- [ ] Dedicated blur-cache eviction, pixmap/picture resource-release/leak checks, surface recapture races and Present timeout/fallback stress. The basic lifecycle smoke does not close these deeper resource/pacing acceptance cases.

Acceptance: one documented production compositor path, deterministic resource cleanup under stress, and tested Present/fallback behaviour. The current basic Xvfb lifecycle stress is partial coverage, not full resource-lifecycle acceptance.

### P1 — WM module boundaries

Completed extractions on this branch: snapshot projection, geometry helpers, monitor selection and RandR discovery, screen-locker process supervision, and the existing unit-test modules. `main.rs` is reduced from 6,484 to 5,329 lines at this checkpoint. Continue incrementally into cohesive modules such as window lifecycle, workspace/layout, IPC, settings, operations and session lifecycle.

Keep X11 connection ownership explicit. Avoid broad state duplication or adding locks without a documented concurrency requirement. The current extractions preserve authoritative `State` ownership in `main.rs`; they do not create a second WM state store.

Acceptance: behaviour-preserving refactor with unchanged IPC contract and full integration suite after each extraction.

### P1 — Qt Quick lifecycle and idle work

- Inventory every native QQuickView and explain why it needs a separate X11 surface.
- Timer audit confirms the 80 ms hover timer and 20 ms outside-click timer are active only while their popup modes are open; the 0 ms input-region timer is single-shot and event-triggered; the 5-second performance reporter is opt-in. The 400 ms opaque-fallback panel-shape timer now checks panel visibility before walking the QQuickItem surface tree.
- Centralize surface creation/destruction and monitor hotplug handling where practical.
- Audit timers so hidden surfaces do not perform unnecessary work.
- Preserve input regions, popup grabs, panel struts, per-monitor behaviour and software-renderer fallback.
- Measure memory and frame costs before reducing surface count.

Acceptance: no regression in monitor add/remove, popup dismissal, keyboard/pointer interaction or ARGB/opaque fallback tests.

### P1 — Hardware validation

Run physical acceptance tests on the target CachyOS + GT 740 + NVIDIA 470xx system:
- Verify actual GLX renderer and acceleration.
- Verify Present completion/pacing and XRender fallback.
- Record idle and active CPU/GPU, memory, frame-time p50/p95/p99 and damage metrics.
- Test multi-monitor hotplug and long-running stability.

Acceptance: attach logs and benchmark reports to the exact tested commit. Virtual CI must not be represented as hardware validation.

## Engineering rules

- One coherent change per commit.
- Add regression tests before or with bug fixes.
- Run format, unit tests, Clippy, build, Xvfb/Xephyr and packaging gates.
- Inspect CI logs, not just the green/red badge.
- Do not suppress tests, weaken assertions or silently disable functionality to obtain a green build.
- Update this document and `ROADMAP.md` with evidence and remaining limitations.
