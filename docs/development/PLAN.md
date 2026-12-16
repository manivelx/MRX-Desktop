# MRX Desktop — Development Plan

> **Status:** Active prototype development; architecture remains provisional  
> **Working branch:** `mrx/ui-qtquick-prototype`  
> **Production branches:** `main` and `development` — do not modify or merge without explicit approval.  
> **Canonical project documents:** this plan and [the live checklist](CHECKLIST.md).

This plan defines the agreed scope and phase order. The checklist is the live execution ledger and must be updated after every completed, blocked, or newly discovered work item. Read both documents before starting any MRX development task.

## Current workstream boundary — 2026-12-04

This is the active execution boundary for the current development effort and supersedes UI-feature implementation tasks below where they conflict.

### MRX core/rendering work owned in this workstream
- Complete and harden the Rust desktop core: WM policy, window lifecycle, focus/stacking, workspaces, monitor topology, process supervision, settings persistence, session/system operations and diagnostics.
- Complete IPC v3 as a stable, documented contract: request/response coverage, subscriptions, validation, bounds, timeouts, reconnection, capability reporting, compatibility and adversarial tests.
- Complete the X11 platform foundation: EWMH/ICCCM correctness, XFixes input/shape regions, RandR lifecycle, popup/window ownership contracts, selection/clipboard primitives where they belong in core, and robust cleanup/recovery.
- Build the independent MRX X11 compositor as a real product component. The existing `mrx-graphics-probe` is only a disposable XComposite/XDamage/XRender protocol probe; it is not a compositor and must not be described as one. Establish compositor ownership, managed-window redirection, named-pixmap lifecycle, damage tracking, XRender/GLX composition strategy, frame scheduling/presentation, stacking, opacity, clipping, shadows/effects boundaries, resize/unmap/destroy cleanup and safe failure/recovery.
- Validate rendering contracts independently from the Qt/QML UI: X11 visuals/depths, ARGB alpha, premultiplication, clipping, rounded surfaces, root/overlay output, damage correctness, frame pacing, resource lifetime and compositor-on/off behavior.
- Engineer and measure performance throughout implementation; establish repeatable CPU/RAM/latency/frame-time baselines and avoid unbounded queues, busy loops, leaks and unnecessary work.
- Complete physical acceptance on CachyOS X11 with the GT 740 / NVIDIA 470 target. CI/Xvfb/Xephyr/Mesa evidence must remain separately labelled.
- Maintain a stable backend/shell integration contract and a handoff document for the UI implementation owner.

### UI work delegated to Claude
Claude owns the user-facing UI implementation and UI-level debugging: QML screens, visual composition, launcher presentation, System Center presentation, notifications, widgets, settings screens, animations and UI-specific interaction defects. Do not spend this workstream implementing or polishing those screens. Do not make unverified backend promises to the UI; implement and document the real core capability first.

### Explicit exclusions and safety boundaries
- Do not modify `main` or `development`; continue only on `mrx/ui-qtquick-prototype` unless explicitly approved.
- Do not change the user's live desktop, BSPWM/sxhkd, SDDM, Picom, Quickshell lockscreen, NVIDIA driver, kernel, EDID or boot configuration.
- Do not enable production client redirection until MRX itself owns the compositor selection and has a tested cleanup/recovery path. Never conflict with Picom or another compositor.
- Keep the compositor independent of the Qt/QML host. Do not introduce Wayland, GBM or Vulkan into the initial X11 implementation without evidence and explicit architecture review.
- A passing software X server test does not establish GT 740/NVIDIA 470 compatibility or performance.

### Core/rendering completion gates
1. Rust core and IPC contracts are documented, tested, bounded and recoverable.
2. X11 WM behavior has deterministic integration coverage for lifecycle, focus, stacking, monitors, struts, grabs and failure paths.
3. MRX compositor is implemented as a functioning independent process/component, with ownership, capture, damage, composition, presentation and teardown—not merely a probe.
4. Rendering regression tests verify actual output pixels and lifecycle under compositor-present and compositor-absent modes.
5. Physical GT 740/NVIDIA 470 validation records actual GLX/renderer details, stability and frame-time measurements.
6. CI, static checks, packaging, security/recovery review and the UI/backend handoff contract pass.

Only after these gates are met should the Claude UI handoff prompt declare the core/rendering platform ready. Any unavailable hardware evidence must be clearly called out rather than silently waived.

## 1. Objective

Build MRX as a complete, polished, high-performance X11 desktop environment for Arch Linux/CachyOS. Use Nought / Nothing OS as a visual and feature reference, not as code to copy. Keep the window manager, desktop policy and system services in Rust; keep rich presentation outside the WM core. Implement the desktop deliberately now; use measurement to guide optimization and hardware acceptance, not as a reason to postpone building the product.

## 2. Provisional architecture

- Rust window manager/core remains authoritative.
- Preserve IPC protocol v3 and compatibility.
- UI implementation direction: continue the existing isolated MRX-owned Qt Quick 6 / QML host prototype. Rust remains the desktop core and authority; the small C++ host is a presentation/runtime boundary, not a replacement for the Rust architecture. Keep the host and UI framework replaceable behind a stable MRX shell API. Production acceptance still requires real X11/GPU validation.
- One shared `QQmlEngine`; panel per monitor; one reusable popup; overlays on demand.
- Narrow, isolated XCB adapter for X11-specific surface roles and EWMH behavior.
- Compositor remains independent of the UI host.
- Retain a viable software-rendering fallback; avoid unnecessary idle animation and shader-heavy effects.
- GUI and IPC operations must remain non-blocking, with observable failures.

Do not reopen framework selection casually. Continue implementing with the existing Qt Quick prototype and fix demonstrated defects. Reconsider the framework only if reproducible evidence establishes a material blocker that cannot reasonably be fixed in the X11 adapter, compositor, QML or host.

## 3. Target hardware and acceptance

Primary target:
- CachyOS / Arch Linux, X11
- NVIDIA GeForce GT 740 4 GB DDR3 (Kepler GK107, PCI ID `10de:0fc8`)
- NVIDIA proprietary driver `470.256.02`
- CachyOS LTS kernel 6.18.x
- AMD Ryzen 7 8700F, 32 GB DDR5

CI, Xvfb, Mesa llvmpipe and software rendering provide useful functional coverage but do not prove GT 740/NVIDIA 470 compatibility or performance. Physical acceptance remains mandatory, but it is a later release gate—not a prerequisite for continuing isolated UI, feature, visual-system and performance-engineering work.



## 4A. Product direction — Nought-inspired MRX desktop

Nought is the design and interaction reference. MRX must become an original, cohesive desktop rather than a thin end-4 port or a collection of imported widgets.

### Experience goals
- Recreate the visual language and interaction quality: restrained Nothing-inspired typography, monochrome surfaces, red accent used intentionally, rounded geometry, clear hierarchy, deliberate motion and responsive layouts.
- Deliver a consistent shell across panel, launcher, system centre, notifications, widgets, settings and overlays.
- Make keyboard, pointer, touchpad and accessibility behavior coherent; every visible control must have a real MRX-backed action or a clearly disabled/unsupported state.
- Preserve useful Nought feature concepts: launcher/search, quick settings/control centre, Glyph-style visualisations, notification centre, widgets, clipboard, screenshots/OCR, wallpaper tools, process/session controls and configurable settings.
- Build original MRX components and assets. Audit provenance and licences before reusing any upstream implementation or artwork.

### Rendering correctness and visual defect policy
- Treat black rectangular backgrounds around rounded panels, cards, popup edges or arrows as release-blocking visual defects—not acceptable fallbacks.
- Validate ARGB visuals, alpha premultiplication, clipping, corner hit-testing, popup transparency, shadows, blur, stacking and compositor interaction independently.
- Distinguish UI-surface alpha from desktop-wide composition: Qt/QML draws MRX-owned surfaces; the independent compositor owns application-window shadows, blur and desktop composition.
- Provide a clean opaque fallback only when transparency is genuinely unavailable; it must preserve rounded geometry and must never expose black square corners.
- Test both compositor-present and compositor-absent paths, plus popup grab failure and utility fallback.
- Maintain screenshot-based visual regression cases for the major surfaces and edge conditions.

### Performance-by-design requirements
- Performance work begins during implementation; benchmarking is not a gate before feature development.
- One shared QML engine; reuse panel/popup infrastructure; lazy-create expensive pages and widgets.
- Keep Rust system services and desktop policy out of the GUI event loop. Use asynchronous IPC and bounded work queues.
- Avoid busy polling, unnecessary process spawning, perpetual idle animations, excessive blur, large offscreen layers and redundant texture uploads.
- Animate only what communicates state or improves feedback; stop or reduce animation when hidden, occluded or idle.
- Use bounded caches, explicit object lifetimes, predictable teardown and recovery paths.
- Keep renderer and effects capability-aware, with graceful degradation that preserves layout and usability.
- Establish performance budgets as implementation targets, then validate and tune them with repeatable measurements. Do not claim superiority over Hyprland until measured.

### Product delivery order
1. Finish the host, X11 surface and popup correctness foundation already under development.
2. Establish MRX design tokens, typography, icons, layout primitives, animation rules and accessibility contracts.
3. Implement the persistent shell surfaces: panels, launcher, system centre, notifications and workspace/overview interactions.
4. Implement feature modules: widgets, Glyph-style visualisations, clipboard, screenshots/OCR, wallpaper and session/settings integrations.
5. Integrate the independent compositor and solve alpha, rounded-corner, shadow and popup edge cases.
6. Run full visual/interactive regression, then physical GT 740 acceptance and performance tuning.
7. Package only after recovery, rollback, licence and hardware release gates pass.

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

### Phase 6 — Physical GT 740 acceptance and tuning
- Test on actual GT 740 / NVIDIA 470 / CachyOS X11 when the integrated shell is ready for a meaningful end-to-end run.
- Record kernel, driver, Qt, QPA, graphics API and renderer.
- Measure startup, idle CPU/RAM, frame pacing, interaction latency and sustained stability; use results to tune the implementation rather than to decide whether to start building it.
- Test panel, popup, focus, workspace switching, click-through, hotplug, transparency and compositor interaction.
- Compare accelerated and software recovery paths on real hardware.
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
