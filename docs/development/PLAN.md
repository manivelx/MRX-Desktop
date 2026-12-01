# MRX Desktop — Development Plan

> **Status:** Active prototype development  
> **Last updated:** 2026-12-01  
> **Working branch:** `mrx/ui-qtquick-prototype`  
> **Production branches:** `main` and `development` — do not modify or merge without explicit approval.

This document is the durable project plan. The live task state is maintained in [CHECKLIST.md](CHECKLIST.md). Update the checklist whenever work is completed, blocked, or newly discovered. Update this plan only when an architectural or scope decision changes.

## 1. Project objective

Build MRX as a reliable, performant, maintainable X11 desktop environment for Arch Linux/CachyOS. Keep the window manager and core desktop authority in Rust, keep UI concerns outside the WM core, and validate behavior on the actual target hardware before approving production architecture.

## 2. Current architecture direction (provisional)

- **Window manager/core:** existing Rust implementation remains authoritative.
- **IPC:** preserve protocol v3 and its compatibility.
- **UI prototype:** Qt Quick 6 / QML hosted by a small MRX-owned C++ application. This is a prototype decision, not production approval.
- **Qt runtime:** one shared `QQmlEngine`; panel instances per monitor; one reusable popup; overlays created on demand.
- **X11 integration:** narrow, isolated XCB adapter for surface roles, EWMH properties and X11-specific behavior.
- **Compositor:** independent of the UI host.
- **Graphics:** retain viable software-rendering fallback; avoid shader-heavy effects and unnecessary idle animation.
- **Runtime behavior:** GUI and IPC operations must remain non-blocking; failures must be observable and diagnosable.

Reassess Qt Quick against Slint/GTK only if reproducible prototype evidence shows a material stability, compatibility, performance, or maintainability problem. Do not reopen the decision based only on preference.

## 3. Target hardware and acceptance environment

Primary acceptance target:
- CachyOS / Arch Linux, X11
- NVIDIA GeForce GT 740 4 GB DDR3 (Kepler, GK107 / PCI ID `10de:0fc8`)
- NVIDIA proprietary driver `470.256.02`
- CachyOS LTS kernel 6.18.x
- AMD Ryzen 7 8700F, 32 GB DDR5

CI, Xvfb, Mesa llvmpipe, and software-renderer tests are useful for functional coverage but **do not prove compatibility or performance on the GT 740 with NVIDIA 470**. Physical acceptance testing is a separate mandatory gate.

## 4. Delivery phases

### Phase 0 — Baseline and engineering hygiene
- Keep work isolated on `mrx/ui-qtquick-prototype`.
- Re-check branch HEAD and CI before each new work session.
- Keep this plan and checklist accurate.
- Preserve a reproducible build/test path and useful failure logs.

### Phase 1 — Qt Quick host startup and QML correctness
- Diagnose the current Xvfb startup timeout from the real process output and exit status.
- Correct the actual runtime blocker; do not weaken or bypass the smoke test.
- Resolve QML lint warnings with correct scope/context semantics.
- Verify clean host startup, QML loading, shutdown and useful diagnostics.

### Phase 2 — IPC v3 integration
- Verify asynchronous connection, subscription acknowledgement, snapshot handling, request correlation, frame-size limits and reconnection.
- Verify workspace state updates and workspace-switch requests against the Rust WM.
- Confirm malformed, oversized, stale and disconnected IPC cases fail safely.

### Phase 3 — X11 panel integration
- Verify dock type, struts, sticky/all-desktop and skip-taskbar/skip-pager hints.
- Verify properties are applied before map where required.
- Verify workarea behavior, monitor-local panel placement, compositor detection and opaque fallback.
- Verify focus is not stolen by panel startup or updates.

### Phase 4 — Popup and overlay lifecycle
- Verify reusable popup lifecycle, pointer/keyboard grabs, Escape/outside-click dismissal and managed utility-window fallback.
- Verify repeated open/close cycles do not leak windows, grabs, connections or focus.
- Verify popup behavior with and without a compositor.

### Phase 5 — Automated integration and regression coverage
- Make Xvfb smoke tests assert observable behavior, not just process existence.
- Capture stdout/stderr and process exit information on every failure.
- Keep Rust, shell, static-analysis, QML and Qt build checks in CI.
- Test both Qt OpenGL/software paths where the CI environment supports them.
- Keep test harnesses isolated; never modify the user's desktop configuration as part of tests.

### Phase 6 — Physical hardware acceptance
- Test on the actual GT 740 / NVIDIA 470 / CachyOS X11 system.
- Record driver, kernel, Qt version, QPA backend, graphics API and renderer.
- Measure startup, idle CPU/RAM, frame pacing, interaction latency and stability.
- Test panel/popup behavior, focus, workspace changes, monitor changes and compositor interaction.
- Compare OpenGL and Qt software paths on real hardware.
- Do not declare hardware compatibility based on CI or llvmpipe.

### Phase 7 — Architecture and production-readiness review
- Review evidence from all prior phases.
- Reassess Qt Quick only against measured requirements and alternatives.
- Audit dependency footprint, security boundaries, failure recovery and maintainability.
- Document unresolved limitations and a migration/rollback path.
- Obtain explicit user approval before production integration or merging to `development` / `main`.

## 5. Non-negotiable preservation rules

Do not modify or disrupt the existing:
- BSPWM desktop and sxhkd shortcuts
- SDDM Ryoku Orbital theme
- Quickshell X11 lockscreen
- Picom configuration
- NVIDIA 470 driver
- Kernel, EDID configuration, GRUB or boot configuration

Picom may be used only as a disposable external test harness with an isolated test configuration. Quickshell must not become a mandatory final runtime dependency. Do not add Vulkan, GBM or Wayland dependencies to the initial X11 host without a demonstrated requirement and explicit design review.

## 6. Completion and status rules

- A task is **done** only when its stated acceptance evidence exists.
- A successful compile is not a successful runtime test.
- A passing Xvfb test is not physical GPU acceptance.
- Keep blocked items visible with the blocker and next action.
- After every completed work unit, update [CHECKLIST.md](CHECKLIST.md) in the same development session.
- Record important implementation commits and CI run links in the checklist.
- Never report a phase complete while its acceptance criteria remain unverified.
