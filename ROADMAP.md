# MRX Desktop roadmap

Items are marked complete only when implementation and relevant automated validation exist. Physical hardware and end-to-end session checks are recorded separately.

## Phase 0 — Repository foundation

- [x] Publish source tree, license notices and contributor documentation.
- [x] Define project scope and record known gaps.
- [x] Add CI for formatting, tests, lint, build, static checks, installer sandbox and Xvfb.

## Phase 1 — Reliable X11 window manager

- [x] Rust X11 connection, event loop and local IPC.
- [x] ICCCM close/focus basics, startup adoption, urgency and common size hints.
- [x] EWMH desktop metadata and core client messages.
- [x] RandR 1.5 monitor discovery, event updates and reconciliation.
- [x] Per-monitor tiling, independent workspaces and monitor-aware shell workspace routing.
- [x] Move managed windows between named monitors and monitor-local workspaces through MRX IPC, with Xvfb acceptance coverage.
- [x] Initial EWMH dock strut/workarea handling.
- [x] Automated Xvfb virtual-monitor, workspace, dock, urgency and lifecycle coverage.
- [x] Run the complete compiled-WM integration suite inside nested Xephyr; prefer explicit RandR monitor objects over overlapping automatic fallbacks.
- [x] Validate simultaneous top/vertical docks, same-edge maximum reservations, dock-removal workarea restoration and mixed-resolution monitor strut intersection in Xvfb/Xephyr and unit tests.
- [x] Implement horizontal/vertical EWMH maximize and restore with original-geometry preservation and Xvfb coverage.
- [x] Implement EWMH hidden/minimize and ICCCM WM_CHANGE_STATE with managed-client retention and Xvfb coverage.
- [x] Implement mutually exclusive EWMH ABOVE/BELOW state requests with Xvfb snapshot coverage.
- [x] Adopt initial EWMH fullscreen/maximize/hidden/ABOVE/BELOW state, ICCCM IconicState and per-window desktop assignment at WM startup; validate pre-existing clients in Xvfb.
- [x] Reconcile managed-client stacking by BELOW/normal/ABOVE/dock/fullscreen layer, including state removal and map/unmap/destroy/configure transitions.
- [x] Add ICCCM transient-parent tracking, EWMH modal state adoption and parent-focus redirection for nested modal dialogs; validate startup and IPC focus behavior in Xvfb.
- [ ] Complete full state restoration semantics and broader dialog focus/withdrawal edge cases.
- [ ] Provide documented application-launch keybindings through an X11-friendly `sxhkd` bridge; evaluate a single TOML binding source only after the action API is stable.
- [ ] Validate complex ICCCM hints/dialog/focus edge cases in Xephyr/Xorg.
- [ ] Validate remaining overlapping/multi-panel dock layouts, mixed-DPI behavior and hotplug/disconnect/reconnect on physical Xorg hardware.
- [ ] Validate physical monitor hotplug, EDID, reconnect and migration behavior.

## Phase 2 — Desktop core and IPC

- [x] Version IPC messages (v3) and correlate request/response IDs.
- [x] Bound IPC framing, timeouts and concurrent service clients.
- [x] Implement persistent push-based snapshot subscriptions with change-only events and bounded subscriber disconnect cleanup.
- [x] Standardize structured asynchronous operation results, stable operation IDs, bounded result retention, polling and categorized failures.
- [x] Validate typed settings on a candidate copy and persist atomically before replacing live settings.
- [x] Add bounded settings undo history, atomic reset, and validated atomic profile import/export with Xvfb acceptance coverage.
- [x] Add IPC process health reporting and orderly shutdown with root-property/socket cleanup and Xvfb acceptance tests.
- [x] Add a session WM supervisor with health-gated startup, capped exponential crash-restart backoff, clean-shutdown detection and Xvfb crash-recovery coverage.
- [x] Add structured asynchronous operation results.
- [x] Add monotonic snapshot event sequence numbers, subscriber lifecycle/traffic metrics, slow-client timeout/drop accounting and high-rate Xvfb subscription tests.
- [x] Publish complete IPC snapshots from a shared state-change generation; 100 ms disconnect probes do not rebuild snapshots, a two-second safety reconciliation logs and signals missed notifications, and X11/action, shell and notification producers are covered.
- [x] Add idle-subscriber regression coverage proving no builds across 600 ms of disconnect probes (only the two-second safety checks rebuild), and throttle drag snapshot publication to 16 ms while preserving final button-release state.

## Phase 3 — Graphics and animations

- [x] Prototype isolated XComposite named-pixmap capture and XDamage event tracking on Xvfb/Xephyr.
- [x] Retire the standalone XRender prototype and make the integrated compositor in `mrx-wm` the only supported session path; historical prototype validation is preserved on the archive branch.
- [x] Integrate the production XRender compositor into `mrx-wm`; it starts by default, owns the compositor selection and has a no-effects WM fallback if initialization fails.
- [x] Add workspace-slide compositor integration and Xvfb smoke coverage.
- [x] Keep the MRX session from starting a competing Picom/standalone compositor or changing the user's Picom configuration.
- [x] Add basic integrated-compositor Xvfb lifecycle stress (24 map/resize/unmap/destroy cycles, eight geometry changes per window, WM liveness and stale managed-window cleanup).
- [x] Add pure blur-cache invalidation-policy unit tests for live-source retention, dirty-region intersection and dead-source removal.
- [x] Release superseded retained window captures after a completed workspace slide when the incoming window has a fresh replacement capture; add a focused selection-policy unit test.
- [ ] Complete deeper compositor resource stress: translucent-window/XDamage blur-cache invalidation integration, pixmap/picture leak checks, surface recapture races and controlled missed-Present-completion timeout stress. The new policy tests, basic effect-cache tests and normal/forced timer-fallback slide CI do not close these deeper resource/pacing gates.
- [ ] Validate actual renderer/acceleration, XRender fallback, frame pacing, CPU/GPU use and memory on the target GT 740/470xx hardware.
- [ ] Validate long-running compositor recovery and multi-monitor hotplug on physical Xorg hardware.

## Phase 4 — Quickshell integration and visual system

- [x] Complete an initial X11 compatibility audit for major imported shell services; historical audit notes are preserved on the archive branch.
- [ ] Complete the per-file/per-control audit of every imported QML service, shell command and compositor-specific API.
- [ ] Route all supported window/workspace/settings actions through MRX APIs.
- [x] Add explicit MRX X11 paths for static wallpaper application, monitor-aware wallpaper placement and ffmpeg/x11grab screen recording.
- [x] Route wallpaper-selector search through Quickshell state instead of Hyprland-only compositor IPC.
- [x] Add explicit disabled/unsupported states for MRX night-light and Hyprland-only shader quick toggles; continue the full imported-QML control audit.
- [ ] Consolidate theme, typography, spacing, responsive layouts and accessibility.
- [ ] Validate every QML page and interactive control in a complete session (Arch CI now has a Quickshell/Xvfb startup + IPC smoke gate; full visual/control coverage remains).
- [x] Replace normal Quickshell snapshot polling with the IPC event stream and retain reconnect/fallback snapshots.

## Phase 5 — Session, installer and release engineering

- [x] Add reversible user-scoped install/uninstall scaffolding with isolated regression tests.
- [x] Add Ubuntu and native Arch Linux container CI for formatting, tests, Clippy, debug/release builds, installer sandbox and Xvfb/Xephyr integration coverage.
- [x] Exercise install/reinstall/uninstall rollback in an isolated sandbox; restore pre-existing binaries, session entries and Quickshell config while preserving user settings.
- [ ] Test installation, upgrade, rollback and removal in disposable Arch/CachyOS VMs.
- [ ] Validate coexistence with existing BSPWM/SDDM/lock-screen configuration.
- [x] Add privacy-conscious recovery diagnostics for missing WM, failed Quickshell startup and repeated WM crashes.
- [x] Add reproducible Linux release archives, SHA-256 checksums and tag-triggered GitHub Release automation (first version tag still pending).
- [x] Add privacy-conscious startup diagnostics and automatic report capture when the MRX WM fails its startup health check.
- [ ] Complete hardware compatibility matrix before making support claims.

## Release gates

MRX remains experimental until all of the following are true:

1. CI is green on the exact release commit.
2. The WM passes nested-X and real-client integration tests.
3. The Quickshell session is validated end-to-end.
4. Installer/upgrade/rollback are tested in disposable VMs.
5. Hardware claims have recorded results for each supported GPU/output path.

A virtual Xvfb monitor test is not a substitute for physical multi-monitor validation. A successful Rust build is not evidence that the full desktop session is stable.
## Phase 6 — Architecture optimization and resource efficiency

- [x] Reduce redundant IPC work by comparing snapshots structurally and serializing only changed snapshots.
- [x] Replace periodic full-snapshot construction with shared event-driven state-change publication; retain only a bounded 100 ms idle peer-disconnect probe.
- [x] Aggregate workspace window counts once per snapshot instead of rescanning all clients for every monitor/workspace pair.
- [x] Extract pure ICCCM size-constraint and maximize-geometry helpers into `crates/mrx-wm/src/geometry.rs`.
- [x] Make the integrated `mrx-wm` compositor the only supported compositor path; remove the unused standalone compositor crate, binary and installer/package references.
- [x] Add a read-only MRX core evidence collector for GLX/driver state, IPC health, per-process CPU deltas, RSS/PSS/private-dirty memory and NVIDIA telemetry.
- [x] Expose IPC snapshot build/serialization counts, timings, byte totals, signal generation and idle wait timeouts through `mrxctl health`, with smoke-test coverage.
- [ ] Establish reproducible startup, idle/active CPU, RSS/PSS, IPC serialization, compositor frame-time and X11 resource baselines.
- [x] Replace periodic full-snapshot sampling with shared state-change notifications while preserving IPC v3 framing, sequence assignment, request correlation and disconnect handling.
- [x] Add integrated-compositor Xvfb stress for 24 map/resize/unmap/destroy cycles (eight geometry changes per window), WM liveness and stale managed-window cleanup.
- [x] Add soft effect-cache eviction policy unit tests and run workspace-slide integration in both Present and forced timer-fallback modes.
- [x] Add unit tests for blur-cache invalidation selection (live source, dirty-region overlap and dead source).
- [x] Release superseded retained captures after completed workspace slides when fresh replacement surfaces are available.
- [ ] Add dedicated translucent-window blur-cache invalidation integration, pixmap/picture leak/resource-release, surface recapture race and controlled missed-Present-completion stress coverage.
- [x] Verify multiple IPC subscribers receive workspace-change events and notification expiry wakes subscribers without no-op expiry wakeups.
- [x] Move the existing WM unit-test modules out of `main.rs` into `crates/mrx-wm/src/main_tests.rs` without changing their assertions.
- [x] Extract screen-locker process supervision and restart policy into `crates/mrx-wm/src/locker.rs`.
- [x] Extract RandR monitor discovery, explicit/automatic monitor filtering and synthetic-screen fallback handling into `crates/mrx-wm/src/monitor.rs`, retaining both startup and topology-refresh call sites.
- [x] Move monitor topology reconciliation, removed-monitor window migration/clamping, workspace preservation and focused-monitor fallback into `monitor.rs` while keeping authoritative WM state in the root `State`.
- [x] Extract WM_CLASS parsing, floating-class policy, forced-float tracking, mirror-window detection and MRX Connect mirror placement/resizing into `crates/mrx-wm/src/window.rs`; preserve existing unit tests.
- [ ] Extract further WM responsibilities into cohesive modules without changing authoritative state ownership or IPC behaviour.
- [x] Audit recurring Qt Quick timers and make the opaque-fallback panel shape refresh skip hidden panel surface-tree scans.
- [ ] Audit Qt Quick native surface count and ensure hidden surfaces/timers do not perform unnecessary work.
- [ ] Validate GT 740 / NVIDIA 470xx rendering and multi-monitor behaviour on physical hardware; attach measured evidence.

See [Architecture](docs/ARCHITECTURE.md), [Feature status](docs/FEATURE_STATUS.md), [Validation](docs/VALIDATION.md), [Testing](docs/TESTING.md) and [Performance baseline](docs/PERFORMANCE-BASELINE.md) for current implementation, test and measurement guidance. Historical phase snapshots and audit handoffs are listed in [Documentation archive](docs/ARCHIVE.md).

## Current integration baseline — 2026-12-19

`claude/perf-fix` is the active integration and working branch for the current WM, compositor, Qt Quick shell, MRX Connect, installer and documentation work. The README clone instructions and `mrx-update` default target this branch. The repository's GitHub default branch remains `main`; this cleanup does not change repository settings. Historical planning and audit snapshots remain available on [`archive/pre-cleanup-2026-12`](https://github.com/manivelx/MRX-Desktop/tree/archive/pre-cleanup-2026-12).

### Integrated performance and UI batch

- [x] Guard Bluetooth and Wi-Fi status checks with timeouts to prevent overlapping process pile-ups.
- [x] Debounce Essential Space persistence and save once after changes settle, with a final save on exit.
- [x] Lazily construct infrequently used popup pages and avoid repeated notification-window restacking.
- [x] Correct literal newline output in log messages.
- [x] Add software-rendering detection, a startup log warning and a user notification.
- [x] Align Bluetooth radar sweep behaviour with Wi-Fi while preserving the Bluetooth device link.
- [x] Centre splash/goodbye content as a single block and vary the action messages.
- [x] Improve notification icon lookup, solid toast rendering and the notification bell count.
- [x] Add Thunar drag-selection styling, MRX Connect send-to integration and the MRX SDDM session name.
- [x] Add MRX Connect Overview layout refinements and separate per-device Settings from this-PC/app Settings.
- [x] Start the KDE Connect daemon with the MRX session.

### Remaining validation and performance work

- [ ] Build and runtime-test the Qt Quick C++/QML shell on the target CachyOS system; the source batch has not yet been compiled or visually verified.
- [ ] Run the 120-second before/after MRX core evidence captures and compare idle/active RAM, CPU, process activity and compositor statistics.
- [ ] Investigate the application open/close blink using compositor frame statistics.
- [ ] Profile wallpaper repaint behaviour, the 20 ms pointer poll, NVIDIA telemetry and duplicate timers before changing them.
- [ ] Verify the Thunar rubberband after applying MRX themes, plus Send-to behaviour with real files and paired devices.
- [ ] Verify MRX Connect Overview and both Settings entry points on-device; use `MRX_CONNECT_TRACE=1 mrx-connect` if first launch remains slow.

Do not mark these hardware/runtime items complete from static checks or virtual CI alone. Record exact commands, measurements and target hardware when they are validated.
