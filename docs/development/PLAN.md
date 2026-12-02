# MRX Desktop — Development Plan

> **Status:** Active prototype development; architecture remains provisional  
> **Working branch:** `mrx/ui-qtquick-prototype`  
> **Production branches:** `main` and `development` — do not modify or merge without explicit approval.  
> **Canonical project documents:** this plan and [the live checklist](CHECKLIST.md).

This plan defines the agreed scope and phase order. The checklist is the live execution ledger and must be updated after every completed, blocked, or newly discovered work item. Read both documents before starting any MRX development task.

## 1. Objective

Build MRX as a reliable, performant, maintainable X11 desktop environment for Arch Linux/CachyOS. Keep the window manager and core desktop authority in Rust, keep UI concerns outside the WM core, and validate behavior on actual target hardware before approving production architecture.

## 2. Provisional architecture

- Rust window manager/core remains authoritative.
- Preserve IPC protocol v3 and compatibility.
- Current UI candidate: Qt Quick 6 / QML hosted by a small MRX-owned C++ application. This is a prototype decision, not production approval.
- One shared `QQmlEngine`; panel per monitor; one reusable popup; overlays on demand.
- Narrow, isolated XCB adapter for X11-specific surface roles and EWMH behavior.
- Compositor remains independent of the UI host.
- Retain a viable software-rendering fallback; avoid unnecessary idle animation and shader-heavy effects.
- GUI and IPC operations must remain non-blocking, with observable failures.

Reconsider Qt Quick against alternatives only when reproducible evidence shows a material stability, compatibility, performance, or maintainability problem.

## 3. Target hardware and acceptance

Primary target:
- CachyOS / Arch Linux, X11
- NVIDIA GeForce GT 740 4 GB DDR3 (Kepler GK107, PCI ID `10de:0fc8`)
- NVIDIA proprietary driver `470.256.02`
- CachyOS LTS kernel 6.18.x
- AMD Ryzen 7 8700F, 32 GB DDR5

CI, Xvfb, Mesa llvmpipe and software rendering provide useful functional coverage but do not prove GT 740/NVIDIA 470 compatibility or performance. Physical acceptance is mandatory and separate.

## 4. Delivery phases

### Phase 0 — Baseline and engineering hygiene
- Work only on `mrx/ui-qtquick-prototype`.
- Before each work session, read this plan and checklist, inspect branch HEAD and latest CI.
- Keep implementation, tests and documentation evidence-based.
- Never modify the user's local desktop configuration as part of development.

### Phase 1 — Qt Quick host startup and QML correctness
- Diagnose the actual Xvfb startup failure using complete process output, exit status and Qt plugin diagnostics.
- Add `--exit-after-ms N`; a deterministic startup/shutdown test must require exit code 0.
- On failures capture stdout/stderr, process state, `QT_QPA_PLATFORM` and `QT_DEBUG_PLUGINS=1`.
- Treat buffering as a hypothesis, not an assumed cause.
- Fix QML warnings with correct property declarations/scoping; no suppressions.
- Make QML lint warnings fatal in CI, using an option supported by the installed Qt.
- Verify QML loading, normal startup and graceful shutdown.
- Early target checkpoint: run the graphics probe for about 10 minutes on GT 740 when available; record QSG_INFO, API, vendor, renderer, version/profile and stability. This is not final acceptance.

### Phase 2 — IPC v3 integration
- Verify asynchronous connection, subscription acknowledgement, snapshots, request correlation, frame limits, malformed/oversized frames, reconnection and failure handling.
- Verify monitor-local workspace state and switching against the real Rust WM.
- Inject a stalled/unavailable IPC command endpoint and prove the GUI remains responsive; verify timeout and recovery.

### Phase 3 — X11 panel and Rust WM integration
- Reuse Qt's native XCB connection for atom discovery/property operations; do not disconnect Qt-owned connections.
- Preserve current correct order: create native panel window, publish EWMH properties, then map/show.
- Verify dock type, partial and legacy struts, sticky/all-desktop and skip-taskbar/skip-pager hints, workarea and focus behavior.
- Verify panel click-through outside interactive controls.
- Test multi-monitor geometry and hotplug, including while popup is open.
- Separately test/fix Rust WM dock/strut handling, override-redirect, popup stacking, focus and monitor behavior.

### Phase 4 — Popup and overlay lifecycle
- Existing code already implements Escape/outside-click dismissal, explicit pointer/keyboard grabs, grab-failure handling and utility fallback. Test and harden; do not rewrite without evidence.
- Verify grab acquisition/release, stacking, transient parent, focus, fallback and compositor/no-compositor behavior.
- Keep the 1,000-cycle stress test in the dedicated `.github/workflows/qtquick-popup-stress.yml` `workflow_dispatch` workflow, not routine fast CI. Assert pooled native window reuse and no stale grabs, extra windows, focus leaks or steadily growing resources; rerun after popup lifecycle changes.
- Test monitor hotplug while popup is open.
- Repeat with the MRX compositor when available. Picom is allowed only as a disposable external test harness with isolated configuration.

### Phase 5 — Automated integration and regression
- Smoke tests assert observable behavior, not just process existence.
- Capture full diagnostics and process exit status on failures.
- Keep Rust format/tests/Clippy/builds, shell/static checks, QML lint and Qt build/runtime checks.
- Exercise OpenGL and Qt software paths where supported; report skips honestly.
- Tests must not modify the user's host desktop configuration.
- Set CPU/RAM/latency/frame-pacing thresholds only after a reproducible hardware baseline.

### Phase 6 — Physical GT 740 acceptance
- Test on actual GT 740 / NVIDIA 470 / CachyOS X11.
- Record kernel, driver, Qt, QPA, graphics API and renderer.
- Measure startup, idle CPU/RAM, frame pacing, interaction latency and sustained stability.
- Test panel, popup, focus, workspace switching, click-through, hotplug and compositor interaction.
- Compare OpenGL and Qt software paths on real hardware.
- Do not infer hardware acceptance from CI or llvmpipe.

### Phase 7 — Production-readiness review
- Audit code and asset provenance; author new QML independently. Do not copy end4-derived GPL-3.0 QML without an explicit compatibility decision.
- Define sustainable Qt version/update policy, including Qt 6.12 LTS maintenance-release access constraints.
- Track NVIDIA 470 legacy/unsupported status and test the actual kernel/driver matrix; do not invent a kernel ceiling.
- Repeat relevant tests with MRX compositor when available.
- Audit dependencies, security boundaries, failure recovery, maintainability and rollback path.
- Document limitations and obtain explicit approval before merging to `development` or `main`.

## 5. Preservation rules

Do not modify or disrupt:
- Existing BSPWM desktop and sxhkd shortcuts
- SDDM Ryoku Orbital theme
- Quickshell X11 lockscreen
- Picom configuration
- NVIDIA 470 driver
- Kernel, EDID, GRUB or boot configuration

Quickshell must not become a mandatory final runtime dependency. Do not add Vulkan, GBM or Wayland dependencies to the initial X11 host without demonstrated need and explicit design review.

## 6. Completion rules

- A task is done only when its acceptance evidence exists.
- Compile success is not runtime success.
- Xvfb success is not physical GPU acceptance.
- Keep blocked items visible with blocker and next action.
- Update [CHECKLIST.md](CHECKLIST.md) after each completed work unit, newly discovered issue or blocker.
- Record commits and CI evidence in the checklist.
- Never mark a phase complete while acceptance criteria remain unverified.
