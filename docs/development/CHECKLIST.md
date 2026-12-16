# MRX Desktop — Development Checklist

## UI rebuild, step 1 — branch `claude/ui-foundation` (2026-12-04, not merged)

- [x] Application list/search replies are paged (`offset` / `next_offset`, optional so IPC v3 requests without them still parse). `mrxctl` and the Qt host join pages. A client that ignores `next_offset` sees only the first page. Pages are separate catalog scans, so an install or removal mid-listing can skip or repeat an entry.
- [x] Panel status and buttons are right-anchored.
- [x] New design base in `prototype/qtquick/qml/design/` (theme with dark/light/manga, original dot-matrix text, tile, toggle, dotted slider, gallery), written for MRX; no Nought code, fonts or artwork copied. Rendered locally with Qt 6.4 software backend only. Not yet used by the live surfaces; no automated interaction tests.
- [x] Step 2: items named `mrxSurface` define the opaque-fallback X11 shape for panel and popup. Xvfb smoke (no compositor) and xcompmgr pixel test passed locally with Qt 6.4.
- [x] Step 3: 42 px island top bar (workspaces, applications button, dot-matrix clock, system button). Strut is now 42 px. No hardware readings, media or tray: no backend yet.
- [x] First motion: sliding workspace underline and popup content reveal. Visual timing is not tested; GT 740 performance unverified.
- [x] Manga wallpapers added under `assets/wallpapers/` with the upstream licence. Not yet applied by MRX.
- [x] System Center and launcher rebuilt with the design base; the old `MRXTheme`/`MRXSurface`/`MRXButton` files are removed. The launcher opens centred under its button. Xvfb smoke and xcompmgr pixel test (local, Qt 6.4).
- [x] Super+L starts the user's existing locker (`~/.scripts/lock-orbital`, or `MRX_LOCK_COMMAND`; empty disables it) without a shell, one instance at a time. Smoke-tested with a stand-in; the real Orbital locker under MRX is untested.
- [x] Fixed: Super shortcuts did not fire with Num Lock or Caps Lock on.
- [x] Fixed: "open windows" counted the panel and other docks.
- [x] The applications button shows the distribution logo named by `/etc/os-release` `LOGO=`, read from the system at runtime (`MRX_DISTRO_LOGO` overrides); a grid mark is the fallback. The real CachyOS logo path is unverified.
- [x] `appearance.wallpaper` setting (`manga-dark` default, `manga-light`, `none`, or an absolute path), chosen in System Center and shown by the Qt host as one desktop-type window per monitor. MRX WM keeps desktop windows at the bottom, unmanaged. Unit and Xvfb tested; memory use on hardware unmeasured. A missing or unreadable custom path shows plain black. Because the default is `manga-dark`, it covers a wallpaper set by another tool inside an MRX session.
- [x] Dock: one per monitor, shown only while the active workspace has windows; click focuses, middle click closes. Letters stand in for app icons (no icon backend); minimized entries are dimmed and cannot be restored (no IPC command yet). Xvfb tested. Multi-monitor placement, fullscreen overlap and hardware behaviour unverified.
- [x] Fixed: MRX WM forwarded an unset sibling and stack mode on client resize requests, so the server rejected them for floating and dock windows; stored geometry now follows the request.
- [x] Notifications: `mrx-wm` serves `org.freedesktop.Notifications` (new `zbus` dependency) only when no daemon owns the name; `MRX_NOTIFICATIONS=0` disables it. Snapshot gains `notifications` (max 5, text clamped) and IPC gains `dismiss_notification`, both additive to protocol v3. Cards show at the top right of the focused monitor; click dismisses. Unit, Xvfb and private-session-bus tested.
- [ ] Not supported yet: notification actions, icons, history, do-not-disturb. Real applications, picom and hardware behaviour unverified.
- [x] The MRX session starts MRX's own shell (installed as `mrx-shell`), restarting it up to three times if it fails; `MRX_SHELL=quickshell` keeps the older frontend. `build.sh`, `install.sh`, `uninstall.sh` and release packaging include it, and Quickshell is no longer required when it is built. Qt debug logging is off unless `MRX_QT_DEBUG=1`. Mocked session test plus one local installed-session run under Xvfb; not tried from SDDM.
- [x] System Center has Log out, Sleep, Restart and Shut down, each needing a second click. Log out stops the WM and the session launcher then ends the session; the others send IPC `power`, and the WM runs `systemctl` as the user (logind/polkit decide). Tested with a fake `systemctl`; real power actions and SDDM logout are untested.
- [ ] Compositor: the session still starts Picom when present and none is running. `mrx-compositor` stays off until explicit acceptance and recovery testing.
- [ ] Widgets; settings. SDDM/Orbital login stays untouched.
- [x] Fixed: the session entry used a bare `mrx-session`, which a display manager cannot find in `~/.local/bin`; the installer now writes absolute `Exec`/`TryExec`. SDDM registration is still an explicit `sudo` step and is untested on SDDM.
- [x] The Quickshell tree (adapted from a Hyprland shell, with Hyprland and BSPWM code) is installed only when MRX's shell is missing or `MRX_INSTALL_QUICKSHELL=1`. It is still in the repository; removing it is the owner's decision.
- [x] Dashboard from the clock: CPU, memory, volume, mute, brightness, Wi-Fi, Bluetooth, media (`wpctl`, `brightnessctl`, `nmcli`, `bluetoothctl`, `playerctl`; new IPC `system_status`/`control`, polled only while open). Unavailable tools show as disabled. Unit-tested and Xvfb-tested with stand-in tools; no real audio or radio device has been operated.
- [x] Settings page (theme dark/light/manga, gaps, border, master size, animations, focus follows pointer) writing through the validated WM settings. Xvfb-tested.
- [x] Shortcuts: Super+Space apps, Super+D dashboard, Super+I settings, Super+V clipboard (new snapshot field `shell_request`), Super+Return terminal (`MRX_TERMINAL`), Print and Super+Shift+S screenshots (`maim`, `xclip`). Popup shortcuts are Xvfb-tested; terminal and screenshots are not exercised end to end.
- [x] Clipboard history: text only, in memory, 20 entries, password-manager-marked entries skipped. It lives in the Qt host, not Rust, because the host already owns the X clipboard connection; this is a deviation from the Rust-state rule.
- [x] App icons in the launcher and dock from the icon theme (`MRX_ICON_THEME` overrides), letter fallback. Fixed: the dock read a non-existent window-class field.
- [x] Startup animation once per session, skipped when animations are off, removed after 4 s at the latest. Xvfb-tested only.
- [ ] Deferred, not built: Nought's Glyph Matrix, Essential Space and its own Apps (separate applications, not part of the shell).
- [x] End to end in a throwaway HOME under Xvfb: install, start from the session entry, startup animation, desktop, four panels, terminal and close shortcuts, screenshot file, logout ending the session. Booting, SDDM, suspend, restart and shutdown cannot be run here: power actions are only tested against a stand-in.
- [x] Fixed: quoted `Exec` in the session entry, which SDDM would have passed through literally (from reading SDDM's script behaviour; unverified on SDDM).
- [ ] Intermittent: the Qt smoke test timed out once in CI (run 47475000295) waiting for the popup's focus-out dismissal and passed on the following run. Cause not found.
- [ ] Physical GT 740 test: run `scripts/hardware-check.sh` inside the MRX session.
- Project owner's choice (2026-12-05): physical testing happens after the complete build.

## Qt Quick launcher fixes — branch `claude/ui-launcher-fixes` (2026-12-04, not merged)

- [x] Application list/search replies are generation-checked so an older, out-of-order reply cannot overwrite a newer one. Implemented; no deterministic reordering test yet.
- [x] The pooled launcher clears its query and reloads on every show, not only when the popup page changes. Covered by the Qt smoke.
- [x] The launcher popup closes after MRX reports a successful launch, releasing its grabs. Covered by the Qt smoke.
- [x] Local evidence: full `tests/qtquick-prototype-smoke.sh` passed on Ubuntu 24.04 with Qt 6.4.2 (version requirement lowered in a throwaway copy; `windowlower` shimmed). The project's CI is the authority for Qt 6.8+.
- [x] CI [run 47285168946](https://github.com/manivelx/MRX-Desktop/actions/runs/47285168946) passed on commit `074c73f` (Xvfb/software rendering only; not GT 740 evidence).
- [x] Fixed on `claude/ui-foundation` (see below). Original report: `list_applications`/`search_applications` replies are not bounded or paginated by the WM, while `mrxctl` and the Qt client reject frames above 64 KiB. Reproduced with 300 desktop entries: `mrxctl apps` fails with "empty, oversized, or unterminated IPC response". The launcher cannot list a large catalog until the contract gains pagination or a defined larger limit.
- [x] Fixed on `claude/ui-foundation`. Original report: panel layout used a hard-coded spacer (`parent.width - 800`); controls are not right-anchored. Fixing it requires updating the smoke click coordinates.

## Workstream boundary and latest acceptance — 2026-12-04


### Independent X11 compositor XRender baseline — CI #1247 (2026-12-04)
- [x] Implemented the independent Rust `mrx-compositor` process; it is separate from the WM and Qt Quick/QML host and is not auto-started.
- [x] Acquires the screen-specific `_NET_WM_CM_Sn` selection, announces ownership, rejects a conflicting compositor and only then requests manual XComposite subwindow redirection.
- [x] Captures viewable root child windows with XComposite named pixmaps, per-window XRender pictures and XDamage trackers; refreshes stacking and redraws the root background plus clients bottom-to-top.
- [x] Added an XFixes input-shape correction: the Composite Overlay Window is explicitly assigned an empty `ShapeInput` region. Its default input behavior was not reliably click-through; CI caught the overlay intercepting pointer input, and the new pointer assertion verifies the actual client child receives the pointer.
- [x] Added isolated Xvfb rendering/lifecycle coverage for selection conflict, root/client pixel output, XDamage colour update, pointer passthrough, client destruction revealing the desktop, and compositor stop/restart.
- [x] CI [#1247](https://github.com/manivelx/MRX-Desktop/actions/runs/47283196218), run ID `47283196218`, passed both Arch and Rust jobs on commit `db96c892eb3763c70309e3d1630bb74f398b8f5f`. Both jobs passed formatting, tests, Clippy, debug/release builds, compositor Xvfb smoke and their configured integration/package checks.
- [ ] The implementation is an initial full-screen XRender redraw baseline. Damage-region partial repaint, GLX acceleration, vblank/frame pacing, alpha/translucent client correctness, shadows/effects and robust renderer recovery remain follow-up work.
- [ ] Physical CachyOS Xorg validation on GT 740 / NVIDIA 470.256.02 remains pending. Xvfb/llvmpipe success is not hardware acceptance.
- [ ] Keep the compositor manually launched only in an isolated test session. Do not run it alongside Picom; do not enable session autostart.

### Focus-follows-pointer core behavior — CI #1237 (2026-12-04)
- [x] Audited settings accepted by `apply_setting` and found `window.focus_follows_pointer` was persisted but had no corresponding X11 EnterNotify behavior.
- [x] Added X11 EnterWindow event selection for both pre-existing adopted clients and newly mapped clients.
- [x] Implemented event-driven focus on normal pointer entry, ignoring inferior child-window crossings and non-normal crossing modes.
- [x] Reused modal descendant resolution; do not focus docks, minimized clients or clients outside the active workspace.
- [x] Update focused-monitor state and EWMH `_NET_ACTIVE_WINDOW` only after successful ICCCM focus negotiation.
- [x] Added pure policy tests for disabled-by-default, visible/non-dock eligibility and modal descendant redirection.
- [x] Added an Xvfb integration smoke that warps the pointer using live X server window geometry, verifies focus when enabled, then verifies focus remains unchanged when disabled.
- [x] CI [#1236](https://github.com/manivelx/MRX-Desktop/actions/runs/47278932186) and follow-up [#1237](https://github.com/manivelx/MRX-Desktop/actions/runs/47279472733) passed both Rust and Arch jobs. #1237 includes formatting, tests, Clippy, debug/release builds, full Xvfb focus smoke, Qt/QML checks, compositor pixel regression, Xephyr, IPC and package checks.
- [ ] Physical pointer/focus behavior still requires validation on the target Xorg/NVIDIA 470 session; Xvfb does not prove hardware/session acceptance.

### Settings integrity correction — CI #1228 (2026-12-04)
- [x] Identified a destructive fallback: WM startup used `Settings::load().unwrap_or_default()`, silently treating malformed or semantically invalid existing configuration as first-run defaults. A later settings write could overwrite the user's original file.
- [x] Refactored settings loading to distinguish a missing first-run file (defaults are valid) from unreadable, malformed or invalid existing settings (return a contextual error).
- [x] Changed WM startup to fail with a clear diagnostic rather than silently starting with defaults over an invalid configuration.
- [x] Added tests for missing-file defaults, malformed TOML rejection without rewriting the file, and semantic validation failure.
- [x] Initial CI #1227 exposed missing test-only clock imports; corrected in commit `23625ef`.
- [x] CI [#1228](https://github.com/manivelx/MRX-Desktop/actions/runs/47277605927), run ID `47277605927`, passed both jobs. Rust and Arch passed format, tests, Clippy, debug/release builds and all existing static, Xvfb, IPC, Xephyr, Qt Quick, compositor pixel, integration and package checks.
- [ ] Add an explicit operator-facing recovery/diagnostic workflow for invalid settings; do not auto-rewrite or delete the source file.

### Ownership split
- [x] Confirmed the development split: this workstream owns the Rust desktop core, IPC v3, X11/WM platform behavior, independent compositor, rendering correctness, performance/reliability, physical hardware acceptance and backend handoff contract.
- [x] Delegated user-facing UI implementation and UI-level debugging to Claude. QML screens, launcher presentation, System Center presentation, notifications, widgets, settings screens and visual polish are not active implementation tasks for this workstream.
- [x] Preserve `main` and `development`; continue on `mrx/ui-qtquick-prototype` only. Preserve the user's live desktop and all protected system configuration.

### CI #1222 — latest source acceptance
- [x] Verified branch HEAD `1acae914c450f30146560c387ffe9a957d1079ef`.
- [x] CI [#1222](https://github.com/manivelx/MRX-Desktop/actions/runs/47252438329) passed both Arch and Rust jobs.
- [x] Arch job passed Rust format/tests/Clippy/build, isolated Qt Quick build, strict QML lint, Qt/Xvfb interaction smoke, compositor-present ARGB pixel regression, IPC/static/backend/diagnostics/capabilities/installer, Xvfb/Xephyr/Quickshell and release/package checks.
- [x] Rust job passed format, workspace tests, Clippy with warnings denied, debug/release builds, static/backend/diagnostics/capabilities/installer, Xvfb/IPC/Xephyr and package checks.
- [ ] CI does not establish physical NVIDIA acceleration, production compositor operation, GT 740 compatibility or performance.

### Rendering/compositor truth audit
- [x] Distinguished the disposable `mrx-graphics-probe` from the independent compositor; the probe remains a protocol test and is not the compositor.
- [x] The independent compositor implementation and Xvfb acceptance are recorded above. CI #1247 proves the XRender software-server path, not production readiness.
- [ ] Extend visual/lifecycle coverage for resize races, alpha visuals, translucent clients, overlapping/stacked windows, clipping, border geometry and multi-monitor/root-size changes.
- [ ] Implement damage-region partial repaint and a measured frame scheduling/presentation strategy.
- [ ] Implement and validate the NVIDIA 470-compatible GLX backend with a tested XRender fallback.
- [ ] Validate with real Xorg and GT 740/NVIDIA 470; capture renderer/API/version and sustained frame-time/CPU/RAM evidence.

### Core completion sequence
- [ ] Audit Rust WM policy and X11 lifecycle for focus, stacking, transient/modal/urgent states, ICCCM/EWMH edge cases and teardown.
- [ ] Audit all IPC v3 operations for schema validation, bounded input/output, permissions, request correlation, subscription backpressure, timeouts, reconnection and error semantics.
- [ ] Finish real backend system operations and capability reporting; never expose unsupported operations as if implemented.
- [ ] Harden RandR monitor topology and window migration across hotplug/removal/re-add failure paths.
- [ ] Implement and validate independent compositor and renderer lifecycle.
- [ ] Establish repeatable performance baselines and bounded resource budgets.
- [ ] Complete physical target-hardware validation and release/recovery/security review.
- [ ] Publish the stable backend/rendering integration contract and Claude handoff prompt only after the above acceptance gates are met.

> **Live phase:** Core/rendering workstream — independent X11 compositor XRender baseline; GLX, advanced rendering and physical acceptance remain open  
> **Branch:** `mrx/ui-qtquick-prototype`  
> **Latest validated source HEAD:** `db96c892eb3763c70309e3d1630bb74f398b8f5f` (XFixes empty input shape; compositor pointer passthrough verified)
> **Latest code CI:** [Run #1247](https://github.com/manivelx/MRX-Desktop/actions/runs/47283196218) — Arch and Rust jobs both passed, including the compositor Xvfb rendering/lifecycle smoke and package checks. CI is Xvfb/llvmpipe evidence only; physical GT 740/NVIDIA 470 acceptance remains pending.

## Compositor-backed ARGB visual regression — validated in CI #1219 (2026-12-04)

- `tests/qtquick-compositor-smoke.sh` runs an isolated Xvfb, MRX WM, Qt Quick host and xcompmgr. It establishes a known desktop background (`#123456`), verifies compositor detection and alpha-capable X11 surfaces, and checks panel and popup corner transparency plus translucent fills.
- Important test-mode correction: the first fixture used `xcompmgr -a` (automatic/server-side mode) but sampled the Composite Overlay Window. That mode/surface pairing was invalid; the overlay stayed black and CI #1210/#1213/#1215/#1218 failed at the first corner sample. Changing only the sample to the root drawable did not fix it because the fixture mode and output surface were still mismatched.
- Commit `c12b966` changes the fixture to xcompmgr client-side mode (`-n`) and samples the Composite Overlay Window using XComposite. The test links the probe against XComposite again. No colour expectations or tolerances were relaxed.
- CI #1219 (run ID `47250460094`) passed both Arch and Rust jobs. Arch compositor evidence:
  - Panel corner `(962,2)`: actual `#123456`, expected `#123456`, tolerance 2 — passed.
  - Panel translucent fill `(980,38)`: actual `#11161c`, expected `#11151c`, tolerance 5 — passed.
  - Popup corner `(2,2)`: actual `#123456`, expected `#123456`, tolerance 2 — passed.
  - Popup translucent fill `(12,140)`: actual `#191d26`, expected `#191d26`, tolerance 5 — passed.
- The opaque fallback is still checked separately by the no-compositor smoke. The compositor-present path now has a passing pixel regression in Xvfb with the selected xcompmgr mode.
- Acceptance boundary: this is software-rendered Xvfb evidence. It does not prove physical GT 740/NVIDIA 470 behavior, hardware acceleration, production compositor integration, or overall production readiness. The independent MRX compositor remains a separate acceptance target.

## CI #1219 — compositor-present ARGB visual regression accepted in Xvfb

- [x] Corrected the compositor fixture/output-surface mismatch: xcompmgr client-side mode (`-n`) is paired with XComposite Overlay Window sampling.
- [x] Kept the four RGB expectations and tolerances unchanged; all panel/popup corner and translucent-fill samples matched in CI.
- [x] CI [#1219](https://github.com/manivelx/MRX-Desktop/actions/runs/47250460094), run ID `47250460094`, passed on commit `c12b9665ece63d9ec0b4168f1c4b4648536337cc`; Arch and Rust jobs both succeeded.
- [x] Arch job also passed Qt Quick build, strict QML lint, no-compositor smoke, full interaction smoke, IPC, static/backend/diagnostics/capability/installer, Xvfb/Xephyr/Quickshell and release/package checks.
- [ ] Physical GT 740 / NVIDIA 470 / CachyOS X11 visual and graphics-context acceptance remains pending.
- [ ] Repeat transparency and popup integration tests with the independent MRX compositor when that compositor is ready; xcompmgr is a disposable CI harness, not the production compositor.

## CI #1196 failure correction and QML runtime cleanup — 2026-12-03

- CI #1196 passed the Rust job, Qt Quick C++ build and strict QML lint, and its Arch smoke passed the two-monitor hotplug removal/re-add path, popup dismissal, panel recreation and transient-parent rebinding.
- The later stalled-IPC responsiveness assertion failed because it still used a fixed absolute screen coordinate after the right panel had been removed and recreated at a different geometry. The test already tracks the recreated panel in `panel_id`; commit `816a278` now targets that current X11 window using the known panel-relative System control position. The popup responsiveness assertion remains strict.
- The same runtime log exposed two QML quality warnings in `popup.qml`: anchored children inside `Row` containers, and an imperative launcher selection replacing the `currentIndex` binding.
- Commit `8bc6b37` replaces the two aligned header Rows with ordinary Item containers (so their child anchors are valid) and initializes the launcher ListView selection without a binding that is later overwritten. The existing applications-changed handler continues to update selection when the model changes.
- Fresh CI must verify the strict QML lint, complete Xvfb interaction sequence including the stalled-IPC popup action, and the warning-free runtime. These fixes are not accepted until that run passes.

## CI failure investigation — 2026-12-03

- CI #1100 failed in the Arch job at QML lint after the Qt Quick C++ build succeeded. The Rust job passed; downstream Arch checks were skipped.
- Root cause from the job log: `panel.qml` and `popup.qml` referenced the `MRXTheme` singleton without explicitly importing its owning `MRX.Probe` module. qmllint therefore reported the singleton's properties as missing. This is a module-resolution defect, not a warning to suppress.
- Corrective change: add an explicit `import MRX.Probe 1.0` to both QML files. Pending fresh CI to verify the import is accepted, singleton properties resolve, and the runtime smoke succeeds.

## CI follow-up — QML module import path

- CI #1103 confirmed the QML source compiles into the Qt Quick executable, but standalone `qmllint` still could not resolve `MRX.Probe`: the lint invocation did not include the generated build-tree QML import path.
- Keep the explicit `import MRX.Probe 1.0` declarations. Update the strict lint invocation to include `-I build/qtquick-probe`; keep `--max-warnings 0` and verify with a fresh Arch CI run. Do not suppress missing-import or missing-property diagnostics.
- The QML singleton/refactor remains unvalidated until the updated lint and Xvfb runtime smoke both pass.

## Reusable QML primitives — 2026-12-03

- [x] Add `MRXSurface.qml` as the shared token-backed rounded surface primitive.
- [x] Add `MRXButton.qml` as a reusable keyboard- and pointer-operable button with accessible role/name, hover/pressed/disabled presentation and no idle animation.
- [x] Register both primitives in the `MRX.Probe` QML module.
- [x] Refactor the panel shell surface, System action and popup surface to use the shared primitives while retaining the existing `mrxSystemInput` input-region hook.
- [ ] Validate QML lint and the complete Xvfb interactive smoke on the current commit. The CI import-path adjustment is still awaiting verification.
- [ ] Add dedicated alpha/corner visual regression coverage; component reuse does not establish transparency correctness.

## Rounded opaque fallback investigation — 2026-12-03

- Source audit confirmed the existing no-compositor path painted the QQuickView background with the same opaque colour as the inset rounded QML surface. That made the overall X11 window rectangular despite the QML corner radius.
- Added an XFixes bounding region made from rounded-rectangle scanlines for panel and popup windows when no compositor selection owner exists. The existing selective XFixes input region remains separate and unchanged.
- Extended the Xvfb no-compositor smoke to query the actual X Shape bounding rectangles and assert that the top-left square corner is excluded while the panel centre remains included. This checks the window shape rather than inferring it from a single colour sample.
- Pending CI validation. This specifically addresses opaque no-compositor fallback; it does not yet prove ARGB alpha visuals or compositor-present transparency on the NVIDIA 470 target.

## Surface alpha and opaque fallback hardening — 2026-12-03

- Added XRender visual inspection for every created panel and popup: log X11 depth, visual ID, and whether the selected visual exposes a non-zero alpha mask.
- When a compositor is present but Qt does not obtain an alpha-capable visual, explicitly switch that surface to its opaque palette and apply the rounded XFixes bounding region rather than leave a rectangular/black-corner surface.
- When an alpha-capable visual is available with a compositor, retain the transparent window path. When no compositor exists, retain the shaped opaque fallback.
- Added the explicit XRender development dependency to the isolated Qt Quick prototype and Ubuntu CI build dependencies; Arch already installs the XRender package.
- Follow-up build audit: explicitly link the X11 client library for the new `XGetWindowAttributes`/visual inspection calls rather than relying on Qt's transitive link dependencies. This is part of the current unvalidated alpha-diagnostics slice.
- Pending CI compilation, QML lint and Xvfb smoke. The compositor-present ARGB path still requires visual acceptance with a real compositor and the GT 740/NVIDIA 470 driver.

## Rounded-shape test harness correction — 2026-12-03

- CI #1109 passed the Qt Quick build and strict QML lint, and the Xvfb host/opaque-background checks reached the new rounded-shape assertion.
- The application did not trigger the failure: the inline Python/ctypes XShape probe segfaulted (exit 139) while inspecting the panel window. Replace that probe with a small compiled C helper linked to X11/Xext to avoid ctypes ABI/lifetime ambiguity.
- The C helper will assert all four window corners are outside the X Shape bounding region and the centre is inside, for both panel and popup. Runtime assertion remains pending until a fresh CI run passes.
- The first C-helper insertion also exposed a malformed popup-window search line in the smoke script; corrected it so the popup shape assertion runs after the native popup XID is captured.

## RandR smoke sequencing correction — 2026-12-03

- CI #1111 passed QML lint, C++ build, panel opaque-background check, and native X Shape assertions for all four panel and popup corners plus each centre. Existing input click-through, workspace IPC, popup ownership and monitor remove/re-add checks also passed.
- The run then failed on a later RandR `SetMonitor` request (`BadValue 0x10a`) when changing the vertical origin of the already removed-and-recreated monitor object. The geometry-update assertion itself remains required.
- Move the mixed vertical-origin update/restore test before the delete/re-add sequence, while the original monitor object is still registered. Keep the monitor removal/re-add test as a separate later phase. This preserves both test goals without weakening assertions.
- Fresh CI is required to validate the reordered sequence.

## RandR synthetic-monitor limitation — 2026-12-03

- The reordered CI #1112 run still failed on RandR minor opcode 43 (`RRSetMonitor`) with `BadValue 0x10a` when the smoke attempted to update an existing synthetic monitor's geometry while the Qt host was active. The panel/popup shape assertions had already passed.
- Treat this as an Xvfb synthetic-monitor test limitation until isolated further: avoid issuing `RRSetMonitor` updates to an existing monitor object in this smoke. Instead, test nonzero and zero panel origins by deleting and recreating the synthetic monitor at each geometry, retaining explicit panel-position and strut assertions.
- This preserves hotplug and monitor-origin coverage without suppressing an X error. Fresh CI remains required.
- CI #1116 showed that a second same-name delete/re-add updates the MRX monitor topology but does not reliably reposition the retained Qt panel surface to the new origin in this Xvfb sequence. Keep the verified origin-zero startup baseline and the nonzero-origin hotplug assertion; remove the redundant second restore phase rather than accepting a stale panel position.

## Product direction update — 2026-12-03

- Plan updated in commit `075f5c2` to make the product goal explicit: build a complete Nought-inspired MRX desktop, with performance engineered throughout implementation. Hardware measurements are later optimization/release evidence, not a reason to defer feature development.
- Nought is a visual/interaction reference only. MRX components, assets and integrations must be original or have individually reviewed provenance/licensing.
- Continue the existing Qt Quick 6/QML prototype on `mrx/ui-qtquick-prototype`; preserve Rust WM/core authority and IPC v3. Do not introduce a framework switch without a reproducible blocker.
- Explicit visual quality requirement: black square corners/backgrounds around rounded panels, cards, popups or arrows are defects. Add targeted ARGB/alpha-premultiplication, clipping, corner-hit-test, popup placement, shadow/blur, stacking and compositor-on/off regression coverage.
- Performance is a design constraint now: shared QML engine, reusable surfaces, lazy pages/widgets, asynchronous IPC, bounded queues/caches, no busy polling, no unnecessary child processes, no perpetual idle animation and capability-aware effects. Do not claim MRX beats Hyprland until later measurements support it.
- Preserve all existing user desktop configuration: BSPWM/sxhkd, SDDM Ryoku Orbital, Quickshell X11 lock screen, Picom config, NVIDIA 470, kernel, EDID and boot configuration.
- The latest recorded popup lifecycle evidence remains CI #1085/#1088/#1089; utility fallback and competing keyboard-grab failure/recovery are covered. The 1,000-cycle stress passed in CI #1070 and remains in the manual workflow. These are Xvfb/software-rendering results.
- No production UI feature, compositor integration, GT 740 acceptance or Hyprland performance comparison is newly marked complete by this planning update.

### Next implementation sequence — core and rendering only

- [ ] Reconcile branch HEAD and CI before every source change; keep work on `mrx/ui-qtquick-prototype`.
- [ ] Audit Rust WM behavior and close real core gaps in focus policy, stacking, ICCCM/EWMH, window lifecycle, monitor migration and recovery.
- [ ] Audit IPC v3 bounds, validation, authorization, request correlation, subscription backpressure, timeouts and reconnect behavior.
- [ ] Complete real backend operations and capability reporting; reject or clearly report unsupported operations.
- [ ] Specify and implement the independent MRX compositor. The existing graphics probe is not a compositor.
- [ ] Implement managed-window redirection, named-pixmap/damage lifecycle, renderer/composition, frame scheduling, stacking and deterministic cleanup.
- [ ] Add compositor integration tests and actual pixel/lifecycle regressions for map, unmap, resize, destroy, opacity, clipping, alpha and fallback.
- [ ] Establish repeatable CPU/RAM/latency/frame-time baselines and bounded resource budgets.
- [ ] Complete physical GT 740/NVIDIA 470 validation, packaging, security/recovery review and backend/rendering handoff documentation for Claude.
- [ ] Only after these gates pass, prepare the final Claude UI handoff prompt. UI implementation and UI debugging remain delegated to Claude.

## Initial design-system implementation — 2026-12-03

- [x] Add the MRX UI design-system contract at `docs/UI-DESIGN-SYSTEM.md`: visual tokens, typography, geometry, transparency/compositor ownership, motion, interaction, accessibility, visual regression matrix, performance rules and licensing/provenance.
- [x] Add centralized QML token singleton at `prototype/qtquick/qml/MRXTheme.qml`.
- [x] Register MRXTheme as a QML singleton in the Qt Quick module.
- [x] Refactor the existing panel and popup to consume shared palette, border, radius, spacing and typography tokens without changing their behavior.
- [ ] Validate singleton registration, QML lint and runtime loading in CI. Do not mark this slice complete until CI passes.
- [ ] Add reusable MRXSurface/MRXButton primitives and migrate the panel/system-centre composition.
- [ ] Add visual tests for transparent and opaque rounded surfaces; current token refactor does not itself prove alpha/black-corner correctness.
- [ ] Inspect Qt window clear-color/surface-format setup and the actual compositor path before changing transparency behavior; do not paper over black corners with a full-window opaque rectangle.

This is the authoritative live task ledger. Read it together with [PLAN.md](PLAN.md) before every MRX task. Update it immediately whenever work is completed, blocked or newly discovered. Mark items complete only with evidence.

## System Center workspace controls and lint correction — 2026-12-03

- CI #1123 passed the complete Rust job, including workspace tests, Clippy, debug/release builds and Rust-side integration tests. The Arch job built the Qt Quick executable, then strict QML lint rejected unqualified access from the workspace Repeater delegate; the Xvfb Qt smoke and downstream checks were skipped.
- Added `pragma ComponentBehavior: Bound` to `popup.qml` so nested delegates resolve outer component IDs through the documented bound-component model. No warning suppression was added.
- Replaced the placeholder System Center content with a workspace-control view and live status/monitor/compositor/window/workspace metrics.
- The popup now receives its owning monitor name from the native popup controller. Workspace list and active-workspace display are derived for that monitor, and workspace-switch requests explicitly target it rather than the globally focused monitor.
- Added a smoke assertion that opens the System Center from the right-hand panel and verifies that selecting workspace 2 activates workspace 2 on `MRX-RIGHT`.
- Current commit: `e03a4e5`. Fresh CI must verify strict QML lint, the complete Xvfb runtime interaction, and the monitor-targeted IPC action before these UI tasks are marked validated.
- Layout audit against `config/settings.toml` found nine configured workspaces per monitor. Compact the workspace grid to four 70px columns with three rows and fit it within the existing 360×280 popup; update the integration click to the second workspace's new position. This avoids the original 68px grid height overlapping the metrics/footer.
- Latest source/test commits for this slice: `34e229c` (nine-workspace layout), `4d7d424` (matching interaction coordinate), and `575bac7` (show the popup's owning monitor in its status line). Fresh CI must cover the compact grid and action before acceptance.
- The System Center remains a first functional slice, not a completed control centre: audio/network/brightness/power controls have not been added because no corresponding Rust IPC actions were established in this slice.

## Latest validation — Qt Quick and IPC smoke

CI #1028 validated the Qt-owned XCB adapter and EWMH dock/strut/workarea/focus assertions. CI #1035 passed the opaque `#111318` fallback and popup ownership checks. CI #1038-1039 caught a malformed panel-ID line in the newly expanded smoke harness; the script was rebuilt from the known-good version. CI #1040 then showed that QObject traversal missed dynamic Repeater workspace controls, leaving only the system button in the input region. The adapter now traverses QQuickItem visual children and requires a snapshot-ready workspace-control region; CI #1042 passed the blank-area click-through and workspace-control interaction tests. All CI graphics paths use software rendering and do not validate GT 740/NVIDIA 470. Do not weaken any assertions.



- [x] Diagnose Run #969 CI failure: unsupported `qmllint --warnings-as-errors` option prevented the Xvfb smoke step from running.
- [x] Replace the unsupported lint flag with documented `qmllint --max-warnings 0`; commit and CI verification pending.
- [x] Verify Arch accepts `qmllint --max-warnings 0`; Run #971 passed with zero warnings.
- [x] Run #971 Xvfb smoke and capture the actual observed state: Qt process exited status 0; captured Qt log was empty; startup marker absent.
- [x] Harden smoke diagnostics: explicitly set Qt debug/info/warning/critical logging rules, print all QT_* variables, and add a shell-side launch sentinel. Commit: `d1b4f3162f60ef3458a6f46af7bfa61e3b22d650`.
- [x] Add direct `stderr` lifecycle markers at `main()` entry, after `QGuiApplication` construction, after X11 adapter validation, before `app.exec()`, and after its return. Commits: `b898328`, `88a6cc8`.
- [x] Run CI against independent lifecycle markers. CI #977 proves `app.exec()` returns 0 immediately after successful main/QGuiApplication/X11 initialization; the timer does not fire.
- [x] Add direct window-lifecycle diagnostics for panel closeEvent, visibility changes, `lastWindowClosed`, and `aboutToQuit`. Commit: `897426a`.
- [x] Add panel XID, MRX WM ICCCM close-request/unmap/destroy logging, and print the WM log on Qt smoke failure. Commits: `f7cddcd`, `353746c`, `18722ef`.
- [x] Run CI against X11/WM lifecycle diagnostics. CI #983 showed no WM close request or UnmapNotify; panel destruction timing matched the graceful timer, so the earlier close was normal shutdown.
- [ ] Keep the startup assertion strict; do not weaken it.
- [x] Verify deterministic host startup and QML loading under Xvfb (CI #1006).
- [x] Verify graceful shutdown exits naturally with status 0 (CI #986).

## Latest validation notes

- CI #1056 passed on commit `53332b5`: corrected System-popup click coordinates for the 1920px QML panel; both Rust and Arch jobs passed, including QML lint and the full Qt/Xvfb smoke. Physical GT 740 acceptance remains pending.

## Latest validation — manual popup stress separation

- CI #1072 exposed a stale fixed popup-show count after the 1,000-cycle stress block was gated out of the routine smoke. It also exposed a secondary diagnostic `ps -p` call with an empty WM PID after the WM had intentionally stopped.
- Commit `0915f10` makes the stalled-IPC popup assertion calculate its expected count from the live log and makes WM diagnostics explicitly handle an unset PID.
- CI #1073 passed both Rust and Arch jobs. The regular Arch Qt/Xvfb smoke passed with the stress block correctly skipped, while retaining monitor hotplug removal/re-add recovery and the stalled-command popup responsiveness test.
- The 1,000-cycle stress assertions were previously executed successfully in CI #1070. They now live behind `MRX_QT_POPUP_STRESS=1` and in `.github/workflows/qtquick-popup-stress.yml` (`workflow_dispatch`) so routine CI remains fast. The extracted manual workflow still needs one manual dispatch to verify its wiring.

## Latest validation — 1,000-cycle popup lifecycle stress

- CI #1070 passed both Rust and Arch jobs on `46386d5`.
- The Arch Qt/Xvfb smoke completed 1,000 popup open/close cycles using the pooled native popup. It asserted the same popup XID, exactly one popup X11 window, exactly two panel windows, unchanged X input focus before/after, and RSS growth no greater than 65,536 KiB.
- The first attempt failed before the stress loop because `xdotool getwindowfocus` attempted a property query on X11's `PointerRoot` sentinel (window ID 1). The test now obtains focus directly with Xlib `XGetInputFocus`, preserving the sentinel correctly.
- The same passing run retained monitor hotplug coverage: popup dismissal and right-panel removal while `MRX-RIGHT` is deleted, followed by panel recreation and popup transient-parent rebinding after it is re-added.
- Phase 4 software lifecycle gates are now verified under Xvfb: pointer/keyboard grab acquisition and release, Escape/outside-click dismissal, transient parent, override-redirect stacking exclusion, no-compositor fallback, popup pooling, 1,000-cycle stability and monitor hotplug recovery.
- Phase 4 remains active only for repeating the popup/overlay acceptance with the MRX compositor when it becomes available. Do not use Picom as a substitute for the MRX compositor; it remains only a disposable external harness if needed.
- Phase 6 remains pending: physical GT 740 / NVIDIA 470 / CachyOS X11 acceptance and real multi-output hardware testing. CI software rendering is not hardware acceptance.

## Latest validation — monitor hotplug and popup recovery

- CI #1067 passed both Rust and Arch jobs on `7d50c50`.
- The Qt/Xvfb smoke creates two RandR logical monitors and verifies two Qt panel windows, left/right placement, independent `_NET_WM_STRUT_PARTIAL` x-ranges, no incorrect root-wide legacy struts, root workarea, per-monitor workspace controls and popup transient parent/grabs/dismissal.
- The live hotplug scenario opens the shared popup on `MRX-RIGHT`, deletes that RandR monitor, verifies `monitor-removed` popup dismissal and removal of only the right panel, then re-adds the monitor and verifies the panel is recreated, its final geometry/input region is ready, the same popup window is reused and its transient parent is rebound to the new right panel.
- Rust unit test `adjacent_monitor_local_top_struts_reserve_each_monitor_independently` verifies left/right 960x1080 monitor workareas independently reserve 76px at the top.
- Phase 3 software/Xvfb acceptance is complete: Qt panel-per-monitor, IPC monitor-local workspace actions, partial struts/workarea, RandR hotplug and popup-on-hotplug recovery are verified. This does not claim physical monitor or GT 740 acceptance; those remain Phase 6.
- Phase 4 is now active. Existing smoke covers pointer/keyboard grab acquisition, Escape/outside-click dismissal, transient parent, stacking exclusion and popup reuse. The remaining explicit lifecycle gate is a 1,000-cycle stress test with stable window count, no stale grabs/focus leaks and bounded resource growth. MRX compositor repetition remains blocked until that compositor is available.

## Latest validation — per-monitor Qt panels

- Commit `be6e5f7` introduced an IPC-driven Qt panel manager: one panel window per MRX monitor, monitor-scoped workspace model/actions, monitor-local partial top struts, one shared popup with the invoking panel as transient parent, geometry refresh and panel removal on topology changes.
- CI #1060 caught an initial smoke-harness reconstruction error before the Qt smoke; the panel-count/strut assertions were rebuilt from the last known-good script in commit `8785605`.
- CI #1060 then showed that the first panel can be created from QScreen topology before the IPC workspace snapshot arrives. Since QML does not track dependencies through an invokable method call, its workspace Repeater stayed empty. Commit `af0b9c2` made the model binding depend on the notifying IPC `sequence` property and made snapshot-ready logging explicit.
- CI #1061 passed both jobs. Arch passed Qt C++ build, zero-warning QML lint and the full two-monitor smoke: two panel windows at x=0 and x=960; exact left/right partial-strut ranges 0-959 and 960-1919; no incorrect root-wide legacy strut; root workarea; monitor-local workspace input; popup open/grabs/Escape/outside-click/reuse; plus all existing IPC, Xvfb, Xephyr, Quickshell, release and package checks. Rust job also passed.
- The Xvfb test verifies two virtual RandR logical monitors. It does not prove physical display hotplug, mixed vertical origins/negative coordinates, or NVIDIA 470 / GT 740 rendering.
- Remaining Phase 3 work: add/remove a monitor while a panel and popup are active; confirm popup closes if its owning monitor disappears and the panel returns cleanly; test per-monitor workareas with actual client placement; complete popup focus/transient-parent/stacking/grab acceptance on physical hardware. Keep Phase 3 open.

## Latest validation — multi-monitor fixture and panel-coordinate investigation

- CI #1050 verified that the live RandR fixture creates `MRX-LEFT` and `MRX-RIGHT` after WM startup with exact 960x1080 geometry and that the WM refreshes its monitor topology.
- CI #1051 verified the 1920x1080 EWMH workarea (`0, 76, 1920, 1004`) and the panel's no-compositor opaque fallback, click-through and workspace IPC. It exposed a panel/QML width mismatch.
- Commits `6b4fdc6` and `9283fac` made the native width explicit: C++ passes `x11.screenWidth()` as required QML property `panelWidth`. CI #1055 confirmed QML root width 1920px and System MouseArea x=1663, width=112.
- The remaining popup timeout was a stale smoke-test coordinate: it clicked x=1110, appropriate to the previous 1280px layout. Commit `53332b5` moved all five System clicks to x=1719 and corrected the stale comment.
- CI #1056 passed both jobs. Arch passed Qt Quick C++ build, zero-warning QML lint, complete Qt/Xvfb smoke (popup opening, pointer/keyboard grab, Escape/outside-click dismissal and pooled popup reuse), IPC protocol smoke, static/backend/diagnostics/capability/installer checks, Xvfb/Xephyr/Quickshell tests, release build and package-release test. Rust job also passed its full suite.
- This CI uses software rendering; it does not establish NVIDIA 470 / GT 740 rendering or physical display hotplug acceptance.
- Phase 3 remains open. The Qt prototype still owns one panel and one root-wide strut. Next implementation: per-monitor panel instances and monitor-local struts/workarea, then hotplug while panels/popups are active and full popup focus/stacking/grab acceptance on hardware.

## Latest validation — multi-monitor fixture investigation

- CI #1044 and #1047 failed at the first two-monitor smoke assertion. Their Xvfb server was configured at 1280x1024 and exposed one RandR output (`screen`); the requested 640x1024 synthetic monitor objects were not present after `xrandr --setmonitor`.
- The extra #1047 diagnostics confirmed xrandr 1.5.4 and server RandR 1.6, but the log showed the Xvfb framebuffer maximum was also 1280x1024. RandR reported one output, `screen`.
- Historical repository commits show the established virtual two-monitor setup used Xvfb at 1920x1080 and two adjacent 960x1080 logical monitors: `e736d66` configured the larger framebuffer; `07359e0` restored 1920x1080 before successful monitor-object testing; the earlier multi-monitor smoke asserted exact geometry and independent monitor-local workspaces.
- Commit `497e30b` restores that known-good geometry and monitor setup in `tests/qtquick-prototype-smoke.sh`. CI #1048 is pending; success is not claimed until its Arch smoke step and both jobs finish.
- Source review confirms the WM already selects RandR screen/CRTC/output/resource notifications, handles both RandR resource and screen-change events, and periodically reconciles monitor objects. No WM discovery defect is established by the failed fixture.
- The Qt prototype still creates one panel at `(0, 0, screenWidth, 76)` and publishes one full-width strut. Its README explicitly documents that this is a single-monitor prototype reservation, not a production per-monitor panel manager. This remains implementation work even if the virtual monitor fixture passes.
- Keep multi-monitor layout/hotplug, popup-open hotplug, popup stacking and focus acceptance unchecked until explicit tests prove them.

- Branch HEAD `5d2c419666d4bac9d2872182e08665ac4f0e1a86` adds QScreen topology logging and a two-monitor smoke assertion.
- CI #1044 failed only in the Arch Qt Quick smoke after Rust tests/Clippy/build, Qt host build and zero-warning QML lint passed. The test output showed exactly one RandR monitor (`screen`); MRX WM therefore correctly did not report the expected `MRX-LEFT` and `MRX-RIGHT` objects.
- CI #1043 passed both Rust and Arch jobs on the preceding commit. CI #1044 must not be counted as a successful Phase 3 validation.
- The `xrandr --setmonitor` syntax accepts `none` as an output list, but this failure log does not show RandR version, full output query, or command errors. The fixture failure is not yet root-caused. Next action: capture RandR version, output resources, command exit status, and monitor list immediately after each `--setmonitor`; adapt only the fixture once the observed server behavior is clear.
- Source review confirms the WM already selects RandR `SCREEN_CHANGE`, `CRTC_CHANGE`, `OUTPUT_CHANGE`, and `RESOURCE_CHANGE` notifications; it handles `RandrNotify` and `RandrScreenChangeNotify`, and periodically reconciles RandR 1.5 monitor objects. No WM monitor-discovery defect is established by CI #1044.
- The Qt prototype README still states that the current EWMH strut is single-monitor-only and is not a production multi-monitor panel manager. Phase 3 therefore still requires per-monitor Qt panel layout/hotplug work; the new monitor assertion alone would not complete the phase.
- Do not weaken the two-monitor assertion, and do not mark monitor layout/hotplug or popup stacking as complete.


- CI #1006 ([run](https://github.com/manivelx/MRX-Desktop/actions/runs/46698239219)) completed successfully on branch commit `3fe8ca9`; both Rust and Arch jobs passed.
- CI #1006 validates Qt disconnect/restart/resubscription: the smoke stopped the Rust WM while Qt stayed alive, observed the subscription reset, restarted the WM, and received a fresh correlated snapshot without restarting Qt.
- CI #1006 validates IPC v3 fragmented frames, request IDs, explicit subscription acknowledgement before initial snapshot, unsupported protocol version rejection, malformed JSON rejection, oversized frame rejection, stalled-client timeout/isolation, stale socket replacement and continued endpoint health.
- Arch also passed Rust format/tests/Clippy/debug and release builds, Qt host build, zero-warning qmllint, OpenGL/llvmpipe and Qt software API smoke, static/shell/installer/diagnostics tests, Xvfb/Xephyr/Quickshell regressions and package-release checks.
- CI #1005 failed only because its generic IPC error filter treated the deliberately induced reconnect reset as fatal; the reconnect assertion itself passed. Commit `3fe8ca9` narrows the filter to fatal protocol errors while retaining the reconnect assertion; CI #1006 passed.
- Physical GT 740 / NVIDIA 470 early probe and final acceptance remain pending.

## Phase 0 — Baseline and engineering hygiene

- [x] Keep implementation work on `mrx/ui-qtquick-prototype`.
- [x] Store the canonical plan and live checklist in GitHub under `docs/development/`; link them from README. Commits: `001a621`, `0a0d144`, `e777f12`.
- [x] Preserve `main` and `development`; no production merge authorized.
- [x] Review plan/checklist before this continuation session.
- [ ] Before each future task, inspect both documents, current branch HEAD and latest relevant CI.
- [ ] Keep this checklist updated after every completed work unit.

## Phase 1 — Qt Quick host and QML

- [x] Correct Qt native-interface include and access path. Commit: `d0468d12ab138286daadad423e59c3ea75c5a9fc`.
- [x] Align Arch CI dependency assertion. Commit: `19d8eec2e690aa33f6c6bea882d1857ce306ac6b`.
- [x] Make XCB atom fallback type explicit. Commit: `6309e0207c738f4b14b57a7e1ab9b248149b749b`.
- [x] Invoke qmllint from Arch Qt tool directory. Commit: `56fe91b449f291cf3910cd27478d0136ddab587e`.
- [x] Qt Quick C++ host compiles and links in CI #955.
- [x] Fix QML delegate unqualified access using `pragma ComponentBehavior: Bound` and an explicit delegate id. Commit: `c05a0f46d8763322db7b2126a15e7cc262fd2e4e`.
- [x] Add deterministic `--exit-after-ms` host option and lifecycle log markers. Commit: `d8aa120eddb678c68006f3a90b3596f8f8d12d51`.
- [x] Add smoke-test capture of Qt platform/plugin diagnostics and a graceful exit-0 test. Commit: `709112c56b9f8075d9f6d0dbdab735a93e131211`.
- [x] Configure qmllint to fail on warnings using a zero-warning threshold. Initial `--warnings-as-errors` flag was unsupported by the installed Arch qmllint; corrected to documented `--max-warnings 0` in the latest workflow commit (verify below).
- [x] Verify Arch qmllint accepts `--max-warnings 0` and the updated QML is warning-free (CI #971).
- [x] Pass deterministic startup/shutdown test in CI (CI #986).
- [x] Pass full interactive Qt Quick Xvfb smoke test, including observable OpenGL renderer initialization and WM restart/resubscription (CI #1006; Mesa llvmpipe).
- [x] Diagnose the interactive smoke blocker: Xvfb root-window metadata lookup in xdotool returned no focus ID; direct libX11 XGetInputFocus fixed it (commit `e139206`, CI #995).
- [x] Verify no QML runtime warnings/errors in OpenGL/llvmpipe and Qt software API smoke runs (CI #1006).

### Early target hardware checkpoint

- [ ] Run graphics probe on actual GT 740 / NVIDIA 470 system for about 10 minutes.
- [ ] Record QSG_INFO, graphics API, GL vendor/renderer/version/profile, stability and fallback.
- [ ] Keep this separate from final Phase 6 hardware acceptance.

## Phase 2 — IPC v3 integration

**Status: Complete in CI #1023.** All Phase 2 acceptance checks below passed; this is software/Xvfb evidence, not physical GT 740 acceptance.

- [x] Verify asynchronous IPC connection and explicit subscription acknowledgement (Qt QLocalSocket; correlated ack precedes initial snapshot; CI #1006).
- [x] Verify snapshot reception/application and request correlation (initial subscription snapshot, sequence, request IDs, monitor-targeted workspace command; CI #1006).
- [x] Verify 64 KiB frame limit and malformed/oversized frame rejection (CI #1006).
- [x] Verify stalled-client read timeout/isolation, disconnect, Qt automatic reconnection after WM restart, and stale-socket replacement (CI #1006; reconnection and negative-path coverage revalidated in #1023).
- [x] Verify monitor-local workspace display and switching against the Rust WM (existing Xvfb integration and Qt workspace-chip smoke; CI #1006).
- [x] Stall/unavailable command endpoint; prove GUI input remains responsive, verify command timeout and recovery. CI #1023 replaced the WM with a fake IPC peer that acknowledged subscription/snapshot but withheld the workspace-command response; the command timed out, the popup opened while it was pending, and the live Qt client received a fresh snapshot after the real Rust WM was restored.

## Phase 3 — X11 panel and Rust WM integration

- [x] Reuse Qt's native XCB connection for atom discovery, compositor-selection lookup and EWMH property writes. The adapter borrows the connection and never disconnects it or consumes Qt-owned events (CI #1042).
- [x] Preserve create → EWMH properties → map/show ordering on Qt's shared XCB connection (source review and CI #1028 X11 smoke).
- [x] Verify dock window type, partial/legacy struts, sticky/all-desktop and skip-taskbar/skip-pager (CI #1028).
- [x] Verify root workarea reflects the panel strut (CI #1023 and #1028).
- [x] Verify no compositor owner is detected and the no-compositor panel background is opaque `#111318` using X11 pixel sampling (CI #1035). The composited alpha path and actual GT 740 presentation remain pending.
- [x] Verify panel does not steal focus and workspace-chip clicks preserve active application focus (CI #1023 and #1028).
- [x] Use XFixes 2.0 ShapeInput to restrict panel input to QML interactive controls; verify blank panel areas pass pointer events through to an underlying X11 window while workspace controls still work (CI #1042).
- [x] Verify two-monitor layout and monitor hotplug, including popup-open removal and re-add recovery (CI #1067).
- [x] Validate Rust WM dock/strut/workarea/focus and monitor-local workspace/cross-monitor movement with the existing Xvfb integration suite (CI #1030).
- [x] Verify the Qt popup is override-redirect and obtains pointer/keyboard grabs while MRX WM is running (CI #1028 and #1030).
- [x] Assert popup WM_TRANSIENT_FOR points to the panel and the override-redirect popup is excluded from _NET_CLIENT_LIST_STACKING (CI #1035).
- [ ] Verify actual popup topmost stacking order and focus behavior under MRX WM/compositor; current assertions do not prove visual stacking order.

### Phase 4 — Popup and overlay lifecycle
- [x] Verify pointer/keyboard grab acquisition and release under the isolated Xvfb X server (CI #1070).
- [x] Verify Escape and outside-click dismissal under Xvfb (CI #1070).
- [x] Verify grab-failure path with a competing X11 keyboard grab: pointer grab succeeds, keyboard grab fails, popup closes with `grab-failed`, and a subsequent normal popup reopens with both grabs (CI #1088).
- [x] Verify utility-window fallback under Xvfb: non-override-redirect utility window, no explicit pointer/keyboard grabs, focus-out dismissal, and Escape dismissal (CI #1088).
- [x] Verify transient parent, popup reuse, X input focus preservation and monitor-removal dismissal under Xvfb (CI #1070). Visual topmost stacking under the MRX compositor remains unverified.
- [x] Implement and execute the 1,000-cycle popup stress: same pooled XID, one popup/two panel windows, unchanged X input focus, RSS growth <=64 MiB (CI #1070).
- [x] Verify no-compositor opaque panel fallback under Xvfb (CI #1035).
- [x] Verify monitor hotplug while popup is open, including right-panel removal and re-add recovery (CI #1067).
- [ ] Repeat popup/overlay acceptance with the MRX compositor when available.
- [ ] Run the new `Qt Quick popup stress` workflow once via GitHub Actions `workflow_dispatch` to verify the extracted manual entrypoint. The 1,000-cycle assertions themselves passed in CI #1070 before extraction.

## Phase 5 — Automated integration and regression

- [x] Run full CI after latest commits; CI #1088 passed on both Rust and Arch jobs.
- [x] Pass Rust format, tests, Clippy, debug and release builds (CI #1028).
- [x] Pass shell/static and existing Xvfb/Xephyr regressions (CI #1088).
- [x] Pass Qt C++ build and warning-free qmllint (CI #1088).
- [x] Pass Qt Quick startup/shutdown and interactive Xvfb smoke tests (CI #1088), including competing-grab failure/recovery and utility fallback focus-out/Escape dismissal.
- [x] Exercise OpenGL/llvmpipe and Qt software API paths (CI #1088); these are software-rendered CI paths, not physical GPU validation.
- [x] Confirm tests do not alter host desktop configuration (isolated installer sandbox and static preservation checks pass in CI #1088).
- [x] Keep 1,000-cycle stress as a dedicated manual `workflow_dispatch` workflow, not routine fast CI. The same stress assertions passed in CI #1070 before extraction; manual workflow is `.github/workflows/qtquick-popup-stress.yml`.

## Phase 6 — Physical GT 740 acceptance

- [ ] Test actual GT 740 GK107 / 10de:0fc8 with NVIDIA 470.256.02.
- [ ] Record CachyOS, kernel, Qt, QPA and renderer versions.
- [ ] Verify startup and sustained stability.
- [ ] Verify panel, popup, focus, workspace and compositor behavior.
- [ ] Verify multi-monitor panel layout and monitor hotplug while a popup is open.
- [ ] Compare OpenGL and Qt software paths on target hardware.
- [ ] Measure startup, idle CPU/RAM, frame pacing and interaction latency; set thresholds after baseline.
- [ ] Document failures and limitations.

## Phase 7 — Licensing and production readiness

- [ ] Audit QML/code/assets provenance; keep new QML independently authored.
- [ ] Document Qt version/update policy, including Qt 6.12 LTS maintenance access.
- [ ] Track NVIDIA 470 legacy/unsupported status and test actual driver/kernel matrix.
- [ ] Repeat panel/popup/focus/stacking/hotplug tests with MRX compositor when available.
- [ ] Review automated and physical test evidence.
- [ ] Reassess architecture only if evidence warrants it.
- [ ] Audit dependencies, security boundaries, recovery, maintainability and rollback.
- [ ] Obtain explicit approval before merging to `development` or `main`.

## CI and implementation evidence

| Ref | Result | Evidence |
|---|---|---|
| [CI #955](https://github.com/manivelx/MRX-Desktop/actions/runs/46578338351) | Failed | Rust job passed. Arch Qt host compiled; qmllint emitted unqualified-access warnings; Xvfb smoke timed out waiting for host startup marker. |
| [CI #969](https://github.com/manivelx/MRX-Desktop/actions/runs/46581410498) | Failed | Rust job passed; Arch Qt host compiled; `qmllint --warnings-as-errors` failed with `Unknown option`; Xvfb and subsequent Arch tests were skipped. |
| [CI #971](https://github.com/manivelx/MRX-Desktop/actions/runs/46587710749) | Failed | Rust job fully passed. Arch job passed Rust checks, Qt build and zero-warning QML lint. Deterministic smoke saw host exit 0 with empty stdout/stderr and no startup marker; later Arch tests skipped. |
| [CI #973](https://github.com/manivelx/MRX-Desktop/actions/runs/46659198980) | Failed | Rust job fully passed. Arch job passed Rust checks, Qt build and zero-warning QML lint. The shell launch sentinel and controlled Qt logging environment were confirmed, but the Qt process exited status 0 almost immediately with no process remaining and no Qt output; later Arch tests skipped. |
| [CI #977](https://github.com/manivelx/MRX-Desktop/actions/runs/46676637654) | Failed | Rust job passed; Arch build and zero-warning QML lint passed. Direct stderr markers show `main()`, `QGuiApplication`, and X11 adapter all succeed; `app.exec()` returns 0 immediately before the graceful-exit timer. Window lifecycle remains under investigation. |
| [CI #979](https://github.com/manivelx/MRX-Desktop/actions/runs/46685033305) | Failed | Rust job passed; Arch build and zero-warning QML lint passed. A spontaneous panel closeEvent and `lastWindowClosed` were observed, but WM logs show no close request/unmap; MapRequest-to-DestroyNotify timing was ~1.207 s, consistent with the 1,200 ms graceful timer. `qInfo()` startup marker was absent. Added direct stderr markers and explicit default-category logging rules. |
| [CI #986](https://github.com/manivelx/MRX-Desktop/actions/runs/46686299549) | Failed | Rust job passed all checks. Arch Qt build and zero-warning QML lint passed. Deterministic software-rendered startup/shutdown passed with status 0. Interactive host reached the event loop and panel MapRequest, but smoke timed out waiting for `[MRX-GL]`; captured stderr contains direct markers but no Qt category logs. |
| [CI #991](https://github.com/manivelx/MRX-Desktop/actions/runs/46692137297) | Failed | Rust job passed all checks. Arch Qt build and zero-warning QML lint passed. Deterministic startup/shutdown passed. Interactive test stopped at `xdotool getwindowfocus`: Xvfb returned root XID 1 and xdotool raised `BadWindow` while querying a property on it; renderer assertion was not reached. |
| [CI #993](https://github.com/manivelx/MRX-Desktop/actions/runs/46693137551) | Failed | Rust job passed. Arch Rust checks, Qt build and zero-warning QML lint passed; deterministic startup/shutdown passed. Interactive renderer callback emitted `[MRX-GL]` for Mesa llvmpipe, confirming Qt logging handler works. Smoke then failed because xdotool returned no numeric focus ID for Xvfb root focus; later assertions were not reached. |
| [CI #995](https://github.com/manivelx/MRX-Desktop/actions/runs/46693707498) | Passed | Both Rust and Arch jobs passed. Arch completed debug/release builds, zero-warning QML lint, deterministic Qt startup/shutdown, interactive Qt Quick + MRX IPC + X11/Xvfb smoke, all existing Xvfb/Xephyr/Quickshell/installer/static regressions and package-release checks. Interactive smoke passed with Mesa llvmpipe and Qt software API; not GT 740 validation. |
| [CI #1001](https://github.com/manivelx/MRX-Desktop/actions/runs/46696276648) | Passed | Both Rust and Arch jobs passed. Added IPC v3 negative-path smoke for fragmented frames, request IDs, unsupported versions, malformed/oversized frames, stalled clients, stale socket replacement and endpoint health. |
| [CI #1004](https://github.com/manivelx/MRX-Desktop/actions/runs/46697013243) | Passed | Both jobs passed. Added explicit subscription acknowledgement before the initial correlated snapshot; protocol smoke and existing `mrxctl subscribe`/Qt flows passed. |
| [CI #1005](https://github.com/manivelx/MRX-Desktop/actions/runs/46697678501) | Failed | Reconnect assertion passed, but generic IPC error filter treated the intentionally induced `MRX WM disconnected` reset as a fatal transport error. Corrected in `3fe8ca9`. |
| [CI #1006](https://github.com/manivelx/MRX-Desktop/actions/runs/46698239219) | **Passed** | Both Rust and Arch jobs passed. Qt smoke proved disconnect/restart/resubscription; IPC v3 negative-path tests passed; all existing regressions and release/package checks passed. CI uses software rendering, not GT 740 validation. |
| [CI #1023](https://github.com/manivelx/MRX-Desktop/actions/runs/46847143270) | **Passed** | Both Rust and Arch jobs passed. Arch Qt Quick/X11 smoke passed, including stalled command timeout while popup input remained responsive and live subscription recovery after restoring the real WM. IPC v3 negative-path tests, QML lint, existing regressions, release build and package checks passed. Mesa llvmpipe/software API only; not GT 740 validation. |
| [CI #1028](https://github.com/manivelx/MRX-Desktop/actions/runs/46850016701) | **Passed** | Both Rust and Arch jobs passed. Arch Qt build, zero-warning QML lint, Qt-owned XCB adapter smoke, EWMH dock/strut/workarea/focus and skip-taskbar/skip-pager assertions, stalled-command responsiveness/recovery, IPC v3 negative paths, regression suite, release and package checks passed. Mesa llvmpipe/software API only; not GT 740 validation. |
| [CI #1029](https://github.com/manivelx/MRX-Desktop/actions/runs/46850724332) | **Passed** | Both Rust and Arch jobs passed. Full workflow rerun after documentation updates; Qt build, zero-warning QML lint, interactive Qt Quick/X11/IPC smoke, IPC negative paths, regressions, release build and package checks all passed. Mesa software rendering only; not GT 740 validation. |
| [CI #1030](https://github.com/manivelx/MRX-Desktop/actions/runs/46851301959) | **Passed** | Both Rust and Arch jobs passed. Full workflow rerun; logs reconfirmed stalled-command responsiveness/recovery, RandR monitor refresh, monitor-local workspace state, dock/strut/workarea and focus behavior. Qt smoke, IPC negative paths, regressions, release and package checks passed. Mesa software rendering only; not GT 740 validation. |
| [CI #1032](https://github.com/manivelx/MRX-Desktop/actions/runs/46852060724) | **Passed** | Both Rust and Arch jobs passed. Added popup transient-parent and WM-managed-stacking exclusion assertions; Qt smoke, stalled-command responsiveness/recovery, IPC negative paths, regressions, release and package checks passed. Mesa software rendering only; not GT 740 validation. |
| [CI #1034](https://github.com/manivelx/MRX-Desktop/actions/runs/46852795512) | **Failed** | New opaque-fallback smoke insertion malformed a shell command substitution; `bash` reported `unexpected EOF while looking for matching ')'` before the interactive smoke began. Corrected in `837a6cb`. |
| [CI #1035](https://github.com/manivelx/MRX-Desktop/actions/runs/46853210517) | **Passed** | Both Rust and Arch jobs passed. Opaque no-compositor panel pixel, popup transient-parent/stacking exclusion, stalled-command responsiveness/recovery, IPC negative paths, regression suite, release and package checks passed. Mesa software rendering only; not GT 740 validation. |
| [CI #1038](https://github.com/manivelx/MRX-Desktop/actions/runs/46854887703) | **Failed** | First XFixes selective-input smoke harness edit truncated the panel-ID shell assignment; the interactive test did not start. Rebuilt the harness from the last known-good version. |
| [CI #1039](https://github.com/manivelx/MRX-Desktop/actions/runs/46855300467) | **Failed** | The restored harness reached the no-compositor pixel assertion but sampled the panel before it was unobscured; fixed by lowering the underlying probe and waiting for the rendered opaque frame. |
| [CI #1040](https://github.com/manivelx/MRX-Desktop/actions/runs/46855636161) | **Failed** | XFixes input region initially included only the system control because QObject traversal missed dynamic workspace Repeater items; fixed with visual child-item traversal and a snapshot-ready guard. |
| [CI #1041](https://github.com/manivelx/MRX-Desktop/actions/runs/46856164723) | **Cancelled** | Superseded by the IPC snapshot capture correction before completion. |
| [CI #1042](https://github.com/manivelx/MRX-Desktop/actions/runs/46856248930) | **Passed** | Both Rust and Arch jobs passed. XFixes blank-area click-through, workspace-control interaction, opaque fallback pixel, popup ownership, stalled-command responsiveness/recovery, IPC negative paths, regressions, release and package checks passed. Mesa software rendering only; not GT 740 validation. |
| [CI #1074](https://github.com/manivelx/MRX-Desktop/actions/runs/46912419077) | **Passed** | Both Rust and Arch jobs passed after the dedicated popup-stress workflow split. Qt build, QML lint, routine Xvfb smoke, existing regressions, release and package checks passed. |
| [CI #1075](https://github.com/manivelx/MRX-Desktop/actions/runs/47097196464) | **Failed** | First utility-mode interaction test was inserted with a malformed popup-window search command; smoke timed out before the utility popup was shown. Reconstructed the smoke script from the last known-good version. |
| [CI #1076](https://github.com/manivelx/MRX-Desktop/actions/runs/47097707448) | **Failed** | The initial reconstruction retained the malformed shell splice and an incorrect utility-control hit target; utility popup activation was not observed. Corrected the test block and validated its exact committed contents. |
| [CI #1077](https://github.com/manivelx/MRX-Desktop/actions/runs/47098282227) | **Cancelled** | Superseded by the corrected utility-fallback smoke test. |
| [CI #1078](https://github.com/manivelx/MRX-Desktop/actions/runs/47098379096) | **Failed** | Utility-mode app and both panels started; the click target did not activate the System control, so the popup was never shown. Corrected the target to the known working Xvfb hit point and waited for both panel input regions to be ready. |
| [CI #1079](https://github.com/manivelx/MRX-Desktop/actions/runs/47098857749) | **Passed** | Both Rust and Arch jobs passed. Interactive utility fallback test confirmed a non-override-redirect utility window, no explicit popup grabs, dismissal after focus moved to another X11 window, and Escape dismissal. Full QML/Xvfb, IPC, static, Xvfb/Xephyr/Quickshell, release and package checks passed. Mesa llvmpipe only; not GT 740 validation. |
| [CI #1080](https://github.com/manivelx/MRX-Desktop/actions/runs/47099500112) | **Cancelled** | Documentation-only checklist update was superseded by the next test implementation commit. |
| [CI #1081](https://github.com/manivelx/MRX-Desktop/actions/runs/47099661258) | **Cancelled** | Initial competing-keyboard-grab test harness was superseded while correcting test ordering and diagnostics. |
| [CI #1082](https://github.com/manivelx/MRX-Desktop/actions/runs/47099858782) | **Cancelled** | Superseded by the corrected grab-failure assertion. |
| [CI #1083](https://github.com/manivelx/MRX-Desktop/actions/runs/47099956232) | **Failed** | Utility-mode interaction did not activate after the grab-failure harness was added; separated the two acceptance paths and inspected the input target. |
| [CI #1084](https://github.com/manivelx/MRX-Desktop/actions/runs/47100584167) | **Failed** | Utility-mode click still missed the System control with root-coordinate targeting. Changed the test to locate the right panel by X11 geometry and click using panel-relative coordinates. |
| [CI #1085](https://github.com/manivelx/MRX-Desktop/actions/runs/47101124452) | **Passed** | Both Rust and Arch jobs passed. Real competing X11 keyboard grab forced the popup keyboard-grab failure while pointer grab succeeded; popup closed safely. Utility fallback passed focus-out and Escape dismissal. Full QML/Xvfb, IPC, static, Xvfb/Xephyr/Quickshell, release and package checks passed. Mesa llvmpipe only; not GT 740 validation. |
| [CI #1086](https://github.com/manivelx/MRX-Desktop/actions/runs/47101759901) | **Cancelled** | Superseded by the popup grab-failure recovery assertion. |
| [CI #1087](https://github.com/manivelx/MRX-Desktop/actions/runs/47101837770) | **Cancelled** | Superseded by a follow-up assertion-count correction before completion. |
| [CI #1088](https://github.com/manivelx/MRX-Desktop/actions/runs/47101895623) | **Passed** | Both Rust and Arch jobs passed. In addition to CI #1085 coverage, the smoke reopened the normal popup after the competing keyboard grab was released and confirmed both pointer and keyboard grabs succeeded again, then dismissed with Escape. Full QML/Xvfb, IPC, static, Xvfb/Xephyr/Quickshell, release and package checks passed. Mesa llvmpipe only; not GT 740 validation. |
| [CI #1089](https://github.com/manivelx/MRX-Desktop/actions/runs/47102527386) | **Passed** | Both Rust and Arch jobs passed after the canonical checklist update; confirms the recorded popup grab-failure/recovery and utility fallback coverage remains green. |
| `4dbac80` | Committed | Replaced unsupported qmllint flag with `--max-warnings 0`. |
| `d1b4f31` | Committed | Controlled Qt logging rules and added shell-side launch sentinel plus Qt environment diagnostics to startup smoke. |
| `b898328` | Committed | Added direct stderr markers around main entry, QGuiApplication construction, X11 adapter validation and event-loop entry/return to bypass Qt logging. |
| `88a6cc8` | Committed | Corrected diagnostic marker newline formatting. |
| `897426a` | Committed | Added panel closeEvent, visibility, lastWindowClosed and aboutToQuit tracing to identify the clean event-loop exit trigger. |
| `f7cddcd` | Committed | Log panel X11 window ID for correlation with WM events. |
| `353746c` | Committed | Log WM ICCCM close requests and X11 UnmapNotify/DestroyNotify events. |
| `18722ef` | Committed | Include MRX WM process state and full WM log in Qt startup failure diagnostics. |
| `00f3164` | Committed | Emit deterministic Qt startup and graceful-timer markers directly to stderr, independent of Qt logging. |
| `cfcbb1a` | Committed | Explicitly enable Qt's `default` logging category in addition to wildcard rules. |
| `745207e` | Committed | Added an explicit Qt logging filter and stderr message handler so runtime diagnostics are observable in Xvfb and interactive sessions; CI validation pending. |
| `404f624` | Committed | Hardened the Xvfb focus probe against xdotool's secondary root-window property lookup failure while retaining a numeric focus-ID check and panel-focus rejection. |
| `e139206` | Committed | Replaced xdotool focus lookup with direct `libX11` `XGetInputFocus`, avoiding metadata lookup on Xvfb's root window while retaining numeric focus validation and panel-focus rejection. |
| `ea5c0d4` | Committed | Added IPC v3 negative-path integration smoke for fragmented frames, request IDs, unsupported versions, malformed/oversized frames, stalled clients and stale socket replacement. |
| `9ca33e9` | Committed | Wired the IPC protocol smoke into both Ubuntu and Arch CI jobs. |
| `39f935f` | Committed | Reworked the IPC smoke heredocs to preserve nested shell/Python quoting; CI #1001 passed on both jobs. |
| `fce66ff` | Committed | Added an explicit request-ID-correlated subscription acknowledgement before the first snapshot event. |
| `3b21284` | Committed | Added an integration assertion for acknowledgement-before-initial-snapshot ordering and correlation. |
| `52db371` | Committed | Corrected the Rust newline byte delimiter for the subscription acknowledgement; CI #1004 passed on both jobs. |
| `cac0fae` | Committed | Added Qt IPC disconnect/restart/resubscription smoke coverage. |
| `3fe8ca9` | Committed | Adjusted the Qt smoke error filter to permit deliberate reconnect transport resets while preserving fatal protocol checks; CI #1006 passed. |
| `ea243a0` | Committed | Narrowed the initial Qt smoke IPC failure filter to fatal protocol errors so expected transient reconnect socket errors do not produce false positives; CI #1023 passed. |
| `128e427` | Committed | Reused Qt's borrowed native XCB connection for startup atom/compositor discovery and EWMH writes; removed the independent discovery connection. CI #1028 passed. |
| `d7b52a8` | Committed | Added X11 smoke assertions for panel skip-taskbar and skip-pager EWMH state. CI #1028 passed. |
| `5c1e5cc` | Committed | Updated the live phase to Phase 3 and clarified that Xvfb verifies absence of a compositor selection owner, not visual opaque-surface appearance. CI #1030 passed. |
| `39c9be8` | Committed | Added popup assertions for `WM_TRANSIENT_FOR` panel ownership and exclusion from `_NET_CLIENT_LIST_STACKING`; CI #1032 passed. |
| `d90aa48` | Committed | First opaque-fallback pixel assertion insertion had malformed shell quoting; CI #1034 caught it before the interactive smoke. |
| `837a6cb` | Committed | Rebuilt the smoke script from the last known-good version, added a balanced X11 pixel-sampling assertion for opaque `#111318`, and added explicit popup assertion pass markers; CI #1035 passed. |
| `6c7e112` | Committed | Introduced the XFixes selective input-region adapter and QML control object names; the initial smoke-script insertion had a malformed panel-ID line (CI #1038). |
| `7e2db0c` | Committed | Reconstructed the smoke script and added an underlying X11 input probe; CI #1039 exposed the panel pixel sampling order issue. |
| `8bbff73` | Committed | Added probe lowering and pixel retries; CI #1040 showed QObject traversal missed dynamic workspace delegates. |
| `8314538` | Committed | Switched to QQuickItem visual-child traversal and required workspace controls after the IPC snapshot; CI #1041 was superseded before completion. |
| `387c9f2` | Committed | Captured IPC snapshot state in the input-region refresh lambda; CI #1042 passed selective click-through and workspace-control interaction. |
| `c616f24` | Committed | Moved the 1,000-cycle popup stress out of routine smoke and added the dedicated manual `workflow_dispatch` workflow. |
| `0915f10` | Committed | Made the stalled-IPC popup-count assertion dynamic and hardened missing-WM-PID diagnostics; CI #1073 passed. |
| `37fba22` | Committed | Recorded the popup stress workflow separation and latest CI evidence. |
| `26df6a5` | Superseded | First attempt to add interactive utility fallback coverage; malformed shell splice caught by CI #1075. |
| `e35f732` | Superseded | Adjusted utility test coordinates; malformed insertion still caught by CI #1076. |
| `783c0c6` | Cancelled | Intermediate reconstruction superseded before completion. |
| `6a69855` | Superseded | Rebuilt the utility test block and added input-region readiness; CI #1078 exposed an incorrect hit target. |
| `a6ebdb4` | Committed | Corrected the utility control hit target; CI #1079 passed the utility fallback interaction and full regression suite. |
| `c275a10` | Committed | Added a real X11 keyboard-grab helper and initial competing-grab failure-path smoke coverage. |
| `e5e30ff` | Superseded | First competing-grab test placement interfered with utility-mode acceptance; corrected test ordering. |
| `170160a` | Superseded | Corrected the grab-failure log assertion; CI #1083 exposed the utility test interaction issue. |
| `19c3049` | Superseded | Isolated the grab-failure test after utility-mode acceptance; CI #1084 exposed root-coordinate click targeting. |
| `f55ba69` | Committed | Located the right panel from X11 geometry and used panel-relative click coordinates; CI #1085 passed both popup fallback paths and full regressions. |
| `f45e75d` | Committed | Recorded utility fallback and competing-grab test acceptance evidence from CI #1085. |
| `e069361` | Superseded | Added a post-failure popup-reopen check to detect stale grabs; superseded by the assertion-count correction. |
| `b123339` | Committed | Counted the retry grab attempt and verified both pointer and keyboard grabs succeed after releasing the competing client; CI #1088 passed. |
| `3f23d34` | Committed | Updated the canonical checklist with CI #1088 popup grab-failure/recovery evidence; CI #1089 passed. |
| `d8aa120` | Committed | Added deterministic exit option and startup lifecycle diagnostics. |
| `c05a0f4` | Committed | Fixed QML delegate scoping warnings in source. |
| `709112c` | Committed | Added Qt startup diagnostics and graceful-exit smoke check. |
| `50ab587` | Committed | CI now treats QML lint warnings as errors. |
| `001a621` | Committed | Added canonical development plan at `docs/development/PLAN.md`. |
| `0a0d144` | Committed | Added canonical live checklist at `docs/development/CHECKLIST.md`. |
| `e777f12` | Committed | Linked both canonical documents from README. |

## Documentation and workflow policy

- The GitHub files `docs/development/PLAN.md` and `docs/development/CHECKLIST.md` are the canonical source of truth for MRX development. ChatGPT Project attachments are reference copies only and may lag behind GitHub.
- Before every MRX implementation/review task, read both GitHub documents and inspect current branch HEAD plus relevant CI evidence.
- After each meaningful completed, blocked or newly discovered task, update `docs/development/CHECKLIST.md` in the same work session. Update `PLAN.md` only when agreed scope or architecture changes.
- Never modify `main` or `development` without explicit approval.

## Review decisions retained

- Panel EWMH properties are already written after native window creation and before show/map; keep this correct ordering.
- Current source does not explicitly force OpenGL 2.1; inspect actual hardware context rather than inventing a removal task.
- Popup already has explicit grabs, Escape/outside-click dismissal, grab-failure handling and utility fallback; test before rewriting.
- Previous smoke script did not accept exit code 124 as success; its gap was missing deterministic graceful shutdown and insufficient failure diagnostics.
- Early GT 740 probe is useful but does not replace final hardware acceptance.
- Qt Quick remains a provisional prototype candidate; do not declare production architecture approved.


## CI #1133 acceptance — 2026-12-03

- [x] Fixed the duplicated post-success X11 smoke tail that reran assertions against a popup XID already destroyed by the completed smoke sequence.
- [x] Confirmed the smoke script has one MRX_SMOKE_SCRIPT terminator and one final success marker.
- [x] CI [#1133](https://github.com/manivelx/MRX-Desktop/actions/runs/47164276478), run ID 47164276478, completed successfully on commit 1fdf4de04771ea08a500441b44f662895cd0216e.
- [x] Rust job passed formatting, workspace tests, Clippy with warnings denied, debug/release builds, static checks and backend/integration tests.
- [x] Arch job passed Qt Quick C++ build, strict zero-warning QML lint, Qt/Xvfb interactive smoke, IPC protocol smoke, static/backend/diagnostics/capability/installer checks, Xvfb/Xephyr/Quickshell integration, release build and package-release checks.
- [ ] Physical GT 740 / NVIDIA 470 / CachyOS X11 acceptance remains pending; this CI uses Xvfb/software rendering and does not establish hardware acceleration, transparency or performance acceptance.

## Next milestone — Rust-owned application catalog and launcher

- [ ] Inspect and specify the XDG application discovery/parser boundary before adding UI controls. Rust owns discovery, filtering, validation, command resolution and launch policy; Qt Quick is a presentation client over IPC.
- [x] Implement the initial XDG catalog stage: XDG data-home/data-dir precedence, recursive desktop-file IDs, duplicate resolution, Hidden tombstones, NoDisplay, OnlyShowIn/NotShowIn, TryExec filtering, localized metadata selection and non-fatal diagnostics. Full specification conformance and dedicated TryExec/locale edge-case tests remain follow-up work.
- [ ] Implement a Desktop Entry Exec tokenizer and field-code expander that produces argv directly. Never invoke a shell or sh -c; reject malformed or unsupported entries explicitly.
- [ ] Add unit tests for malformed files, escaping/quoting, field codes, duplicate IDs, hidden entries, environment visibility, executable resolution and hostile command strings.
- [x] Add versioned IPC application discovery/search requests with a bounded 256-byte query and typed application-summary responses; serve filesystem discovery from IPC worker threads, not the WM event loop.
- [x] Add launch IPC with validated desktop-file IDs, structured errors, asynchronous operation results and process-list reporting.
- [x] Supervise launched processes with non-blocking Child::try_wait polling in the WM event loop, bounded to 128 concurrent children and 128 retained process records; expose PID, start time, running/exited/error status and exit code. Terminal-required and D-Bus-activatable entries are explicitly rejected until their backends exist.
- [ ] Add Qt Quick launcher only after the Rust catalog and launch API have real tested behavior.
- [ ] Keep all work on mrx/ui-qtquick-prototype; do not alter protected branches or the user's live desktop.


## Rust application catalog foundation — 2026-12-03

- [x] Added the platform-neutral `mrx_core::applications` module; it has no Qt/X11 dependency and is called independently of the presentation layer.
- [x] Added XDG application directory discovery using XDG_DATA_HOME followed by XDG_DATA_DIRS, recursive desktop-file ID generation, deterministic sorting and first-root precedence.
- [x] Implemented Hidden tombstones, NoDisplay, OnlyShowIn/NotShowIn, TryExec executable filtering, localized Name/GenericName/Comment/Keywords lookup, string escape decoding and metadata extraction.
- [x] Invalid/unreadable desktop entries are skipped with diagnostics instead of aborting the entire catalog scan. Symlinks are not followed during recursive traversal.
- [x] Preserved Exec values verbatim; they are not shell-parsed or executed by the catalog layer. Safe argv parsing, field-code expansion, IPC and process supervision remain pending.
- [x] Tests cover nested desktop-file IDs, duplicate precedence, Hidden tombstones, NoDisplay/desktop visibility, malformed metadata, string escapes, Exec syntax preservation and executable-file resolution.
- [x] CI [#1144](https://github.com/manivelx/MRX-Desktop/actions/runs/47166795478), run ID 47166795478, passed on commit `5e3627704a4213319a2d20afe6a00fb9432ab5cb`: both Rust and Arch jobs succeeded, including formatting, full workspace tests, Clippy with warnings denied, debug/release builds, Qt Quick build/QML lint/Xvfb smoke, IPC and all existing integration/package checks.
- [ ] Add explicit TryExec, locale fallback, symlink-root, duplicate-key and DBusActivatable tests/semantics before calling the catalog fully spec-complete.
- [ ] Implement Desktop Entry Exec tokenization/field-code expansion and prove that no shell is invoked.


## Safe Desktop Entry Exec parser — 2026-12-03

- [x] Added `mrx_core::desktop_exec` as a separate Rust module, independent of Qt and X11.
- [x] Tokenizes Desktop Entry Exec values with double-quote and backslash handling; preserves argument boundaries rather than constructing a shell command string.
- [x] Expands `%f`, `%F`, `%u`, `%U`, `%i`, `%c`, `%k` and `%%`; deprecated field codes are ignored and unknown/incomplete codes are rejected.
- [x] Rejects unescaped shell metacharacters, embedded multi-argument field codes, unterminated quotes and invalid escapes.
- [x] Resolves the executable as an absolute executable path or a name found in non-empty PATH entries; relative paths containing a slash are rejected.
- [x] Returns `OsString` argv for direct `std::process::Command` use. This is parser-only: no application is launched yet, and process supervision/IPC are not implemented.
- [x] Tests cover quoting, spaces in arguments, single/multiple file and URL expansion, icon/name field codes, shell metacharacter rejection, unsupported field codes and relative executable path rejection.
- [x] CI [#1151](https://github.com/manivelx/MRX-Desktop/actions/runs/47167790803), run ID 47167790803, passed on commit `e990463b3c968bfa800a80b247fd7748dfebe196`; both Rust and Arch jobs succeeded, including format, workspace tests, Clippy, debug/release builds, Qt/QML/Xvfb, IPC and package checks.
- [ ] Add dedicated tests for TryExec filtering, locale fallback, duplicate keys, DBusActivatable semantics, non-UTF-8 file arguments and additional Desktop Entry specification edge cases.
- [ ] Integrate the catalog and argv parser behind bounded IPC requests; add asynchronous process supervision/reaping and structured launch errors before building launcher UI.


## Application catalog IPC — 2026-12-03

- [x] Added versioned `list_applications` and `search_applications` IPC request variants plus a typed optional `applications` response field.
- [x] Search input is bounded to 256 bytes during envelope validation.
- [x] Application discovery and filtering run in the existing IPC client worker, keeping filesystem scans off the X11 WM event loop.
- [x] Added `mrxctl apps` and `mrxctl search-apps <query>` commands.
- [x] Extended IPC smoke coverage with an isolated XDG_DATA_HOME fixture; verifies stable desktop-file ID, name, and text-editor search results.
- [x] CI [#1159](https://github.com/manivelx/MRX-Desktop/actions/runs/47168866548), run ID 47168866548, passed on commit `e2d7eb0741cfa67ddfa06ba66d90252e87b89042`; both Rust and Arch jobs succeeded, including the new IPC fixture tests.
- [ ] Add launch IPC and supervised process lifecycle state. The launcher UI remains intentionally deferred until this backend is complete.


## Rust application launch and process supervision — 2026-12-03

- [x] Added `launch_application` and `list_processes` IPC requests. Launch IDs are bounded and reject path separators/control characters before catalog lookup.
- [x] The IPC worker resolves the application from the current XDG catalog, rejects Terminal=true and DBusActivatable=true entries until those execution backends exist, expands Exec using the dedicated argv parser, then queues a WM operation.
- [x] The WM event loop launches via `std::process::Command` with an argv vector; no shell or `sh -c` is used.
- [x] Spawn failures return structured `application_launch_failed` operation errors. Successful launches return a PID in the operation message.
- [x] The WM reaps children using non-blocking `Child::try_wait` checks in its event loop; it does not block X11 handling or create one waiter thread per process.
- [x] Process records expose desktop-file ID, name, PID, start time, running/exited/error state and exit code. Active supervision is capped at 128 children and completed history is pruned to 128 records.
- [x] Added `mrxctl launch-app <desktop-file-id>` and `mrxctl processes` commands.
- [x] IPC smoke tests launch the fixture application `/usr/bin/true`, poll the operation, verify process reaping and exit code 0, and confirm unknown desktop-file IDs are rejected.
- [x] CI [#1172](https://github.com/manivelx/MRX-Desktop/actions/runs/47170357163), run ID 47170357163, passed on commit `a17046039e14f232d0aade8a161c6bb446933462`; both Rust and Arch jobs succeeded, including the launch/reaping IPC smoke test.
- [ ] Add explicit TryExec/locale/DBusActivatable/Terminal/working-directory and non-UTF-8 argument edge-case coverage; implement terminal and D-Bus activation only with real, tested backends.
- [ ] Add a Qt Quick launcher UI over the completed catalog/launch/process IPC. Do not add decorative or inert controls.
