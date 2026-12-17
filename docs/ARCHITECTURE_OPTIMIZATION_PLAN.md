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

1. `crates/mrx-wm/src/main.rs` is a very large integration unit (over 6,600 lines in the reviewed snapshot). It owns several distinct responsibilities, including WM state, IPC, process supervision, monitor reconciliation and session lifecycle.
2. `stream_ipc_snapshots` serializes a complete snapshot and compares its JSON representation on a 100 ms loop. This is a measurable candidate for reducing CPU wakeups and serialization overhead, but replacing it requires a reliable state-change notification mechanism and disconnect detection.
3. The WM event loop uses a 100 ms wait timeout for child reaping, locker supervision and wakeup handling. Monitor reconciliation has a 250 ms safety-net interval. These are intentional safety mechanisms until event coverage is proven; do not remove them blindly.
4. `crates/mrx-wm/src/compositor.rs` already contains dirty-region tracking, rectangle coalescing, blur caching, Present-aware pacing and a single compositor loop. Optimize this implementation rather than introducing a competing production renderer.
5. The repository also contains `crates/mrx-compositor`. Its role must be explicitly classified as prototype, diagnostic or production before any deletion or consolidation.
6. `prototype/qtquick/main.cpp` uses a shared `QQmlEngine` with multiple native `QQuickView` surfaces. The shared engine does not imply a shared scene graph or a single native rendering surface.
7. Qt host timers include popup hover/outside-pointer checks and an opaque-panel shape refresh. Their activation conditions and idle cost need profiling before changing semantics.
8. The latest reviewed CI run passed Rust formatting/tests/Clippy/build, Qt Quick build/QML lint, Xvfb/Xephyr smoke coverage and packaging. These do not prove GT 740/NVIDIA 470 hardware performance.

## Progress recorded on this branch

The following changes are implemented and committed; they do not close the larger work packages below:

- IPC subscriptions compare typed snapshots structurally and serialize only when a snapshot changes. The 100 ms sampling/disconnect-probe loop remains; this is not yet event-driven publication.
- Snapshot construction aggregates tiled-window counts once rather than rescanning every client for every monitor/workspace pair.
- Pure ICCCM size-constraint and maximize-geometry helpers have been extracted to `crates/mrx-wm/src/geometry.rs`, with static checks updated to follow the module boundary.
- Compositor ownership is now documented accurately: the integrated `mrx-wm` compositor is the default production path; `mrx-compositor` is a separate prototype/diagnostic binary.

Still outstanding: reproducible performance baselines, typed event-driven IPC publication, lifecycle stress tests, broader WM modularization, Qt Quick idle-work profiling and physical GT 740/NVIDIA 470xx acceptance.

The source-driven IPC publication audit is recorded in `docs/IPC-STATE-PUBLICATION-AUDIT.md`. It maps the snapshot contract, WM/X11 mutation families, IPC notification actions, the independent D-Bus notification/expiry thread, subscription lifecycle, sequence semantics and race conditions. The audit explicitly blocks a partial revision-counter implementation until all snapshot-visible writers share a safe publication primitive.

## Priority work packages

### P0 — Establish a reliable baseline

- Record a reproducible benchmark environment and commit SHA.
- Add opt-in structured metrics for startup, idle CPU, RSS/PSS, snapshot serialization time/bytes, compositor frame time, damage area and X11 resource counts.
- Keep instrumentation disabled by default in production.
- Add tests that exercise rapid map/unmap/configure/destroy and slow/disconnecting IPC subscribers.

Acceptance: benchmark outputs are machine-readable, reproducible and distinguish virtual display results from physical hardware results.

### P0 — Event-driven IPC state publication

- Introduce a typed internal state-change notification mechanism.
- Publish only when relevant state changes.
- Preserve monotonically increasing sequence numbers, request correlation, bounded subscriber behaviour and slow-client cleanup.
- Avoid serializing the complete snapshot on every timer tick.
- Retain a low-frequency safety reconciliation only where event delivery cannot be guaranteed.
- Add domain revisions for windows, workspaces, monitors, settings and notifications if they simplify partial updates.

Acceptance: existing IPC v3 clients continue to work; tests prove ordering, no missed final state, disconnect cleanup and bounded resource use.

### P0 — Compositor ownership and lifecycle

- Document the production compositor entry point and ownership of the X11 connection, overlay, pixmaps, pictures and damage objects.
- Compare the standalone crate against the integrated compositor for unique features and test coverage.
- Do not run two production compositors on one X screen.
- Consolidate duplicated production responsibilities only after feature parity is demonstrated.
- Add stress tests for resize/destroy races, cache eviction, surface recapture and Present timeout/fallback.

Acceptance: one documented production compositor path, deterministic resource cleanup and tested fallback behaviour.

### P1 — WM module boundaries

Refactor the large WM entry point incrementally into cohesive modules: window lifecycle, workspace/layout, display, IPC, settings, process supervision, operations, notifications and session lifecycle.

Keep X11 connection ownership explicit. Avoid broad state duplication or adding locks without a documented concurrency requirement.

Acceptance: behaviour-preserving refactor with unchanged IPC contract and full integration suite after each extraction.

### P1 — Qt Quick lifecycle and idle work

- Inventory every native QQuickView and explain why it needs a separate X11 surface.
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
