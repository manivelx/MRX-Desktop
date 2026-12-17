# MRX Desktop — Project Continuation State

Last reconciled: 2026-12-17 (evening update)
Repository: https://github.com/manivelx/MRX-Desktop
**Current active integration branch: `claude/integration`.** This supersedes the earlier optimization-only handoff below for the current continuation session.
**Claude UI source branch: `claude/ui-foundation` — preserve it; do not rewrite or force-push it.**
**Preserved optimization branch: `mrx/architecture-optimization` — leave intact unless explicitly requested.**
Latest verified full CI checkpoint for the active integration branch: commit `2e4e7424325563fd7e53aba5398311c1e6e55603`, [run #1581 / run ID 50122013244](https://github.com/manivelx/MRX-Desktop/actions/runs/50122013244). Both Rust and Arch Linux jobs succeeded. This includes the blur-cache invalidation policy tests and workspace-slide retained-surface cleanup. Always fetch live branch HEAD and CI before continuing; this is a dated checkpoint, not a substitute for checking GitHub.

This file is the handover entry point for future ChatGPT/Codex/Claude sessions. Read it together with `ROADMAP.md`, `docs/ARCHITECTURE_OPTIMIZATION_PLAN.md`, `docs/IPC-STATE-PUBLICATION-AUDIT.md` and `docs/PERFORMANCE-BASELINE.md` before proposing or making changes. The repository at the current branch HEAD is the source of truth; this document is a dated checkpoint, not a substitute for re-verifying live GitHub state.

## 1. Branch and scope rules

- Continue core engineering and reviewed patch integration on `claude/integration`.
- `claude/ui-foundation` is Claude's active UI source branch. Preserve it; do not overwrite, reset, rebase or force-push it. Only read/compare it when necessary.
- Keep `mrx/architecture-optimization` intact as a preserved optimization branch; do not merge it blindly or rewrite its history.
- Do not modify `development` or `main` unless the user explicitly directs it.
- The optimization branch was intentionally established as a clean source-tree snapshot based on `development`; it does not inherit the Claude branch's commit ancestry or contributor/co-author trailers. Do not attempt a history merge with the Claude branch.
- Preserve the existing Qt Quick UI work. Do not replace or redesign it as part of core optimization.
- Preserve Rust as the primary language for WM/core/compositor/services, X11 as the target, and IPC v3 compatibility.
- Do not rewrite the desktop or perform broad refactors. Make small, cohesive, test-backed changes.
- Do not alter the user's kernel, NVIDIA driver, bootloader, SDDM/Orbital setup, existing lock screen, Picom configuration, or unrelated desktop configuration. Never start a second compositor alongside the integrated MRX compositor.
- The user has reported that the tearing issue was fixed with `ForceFullCompositionPipeline`. Do not reopen that issue without new evidence.
- Never claim physical GPU/hardware validation from Xvfb, Xephyr, container, or software-renderer tests.

## 2. Verified current checkpoint

The latest verified full-validation run on the active integration branch is CI #1581 / run ID `50122013244`, on commit `2e4e7424325563fd7e53aba5398311c1e6e55603`; both Rust and Arch Linux jobs passed. It includes the earlier optimization work plus the current window-geometry/IPC consistency fixes, hot-layout-path clone reduction, compositor effect-cache policy improvements, cached shadow transform setup, and CI coverage for both Present and forced timer-fallback rendering paths. CI run #1562 / run ID `50075895008` passed on this checkpoint.

The earlier optimization-only checkpoint `c6344e0` / CI #1532 remains useful historical evidence for the generation-driven IPC publisher, two-second safety reconciliation and 16 ms drag throttle. Do not treat it as the current active branch head.

CI run #1562 is completed and successful on the tested checkpoint `148abaa`:
- Rust job: success; workspace tests, Clippy, build, static checks, Xvfb/Xephyr integration, IPC protocol smoke, compositor smoke/slide, release build and packaging all passed.
- Arch Linux job: success; formatting, workspace tests, Clippy, Qt Quick host build, QML lint, software-renderer Xvfb host smoke, ARGB/rounded-transparency checks, IPC, static checks, installer/session checks, WM input, compositor, Xephyr, Quickshell smoke, release build and packaging all passed.
- This is automated CI/container/virtual-X evidence. It is not physical CachyOS/GT 740/NVIDIA 470 validation.

Useful source of truth:
- `ROADMAP.md`: project-wide phased checklist.
- `docs/ARCHITECTURE_OPTIMIZATION_PLAN.md`: optimization observations, implementation notes, priorities and acceptance.
- `docs/IPC-STATE-PUBLICATION-AUDIT.md`: source-level mutation inventory and IPC publication concurrency contract.
- `docs/PERFORMANCE-BASELINE.md`: controlled live-session measurement procedure and evidence interpretation.
- `docs/COMPOSITOR-ARCHITECTURE.md`: production vs prototype compositor ownership and invariants.
- `docs/FEATURE_STATUS.md`: feature-level implementation/validation distinctions; keep it synchronized with newer docs.

## 3. Completed optimization work — do not redo

- [x] Extract pure IPC snapshot projection into `crates/mrx-wm/src/snapshot.rs`.
- [x] Aggregate tiled-window counts once per snapshot rather than rescanning every client for each monitor/workspace pair.
- [x] Implement shared event-driven IPC snapshot publication using a generation/condition-variable primitive in `crates/mrx-wm/src/publication.rs`.
- [x] Register/observe generation before initial snapshot to avoid lost wakeups.
- [x] Signal publication after completed WM/X11 transitions, shell request updates, and notification insertion/replacement/close/dismissal/expiry.
- [x] Coalesce rapid generations into the latest complete snapshot.
- [x] Retain bounded 100 ms idle peer-disconnect detection only; it must not trigger full snapshot rebuilds.
- [x] Preserve IPC v3 framing, request IDs, full-snapshot payload, sequence semantics, write timeout and bounded client count.
- [x] Add publication primitive wakeup/coalescing/multi-subscriber/timeout coverage and IPC subscription smoke coverage.
- [x] Verify independent subscribers receive workspace-change events and notification expiry wakes subscribers without no-op expiry wakeups.
- [x] Add snapshot build/serialization metrics and expose them through `mrxctl health`; smoke-test the health fields.
- [x] Extract pure ICCCM size-constraint/maximize geometry helpers into `crates/mrx-wm/src/geometry.rs`.
- [x] Extract window-center-to-monitor selection into `crates/mrx-wm/src/monitor.rs` with fallback regression tests.
- [x] Preserve earlier geometry and dock-workarea calculation extractions.
- [x] Document `crates/mrx-wm/src/compositor.rs` as the integrated production compositor and `crates/mrx-compositor` as a separate prototype/diagnostic binary.
- [x] Add read-only core evidence collector for OS/kernel/GPU/driver/GLX/RandR, IPC health, process CPU, RSS/PSS/private-dirty memory and optional NVIDIA telemetry.
- [x] Audit recurring Qt Quick timers; make opaque-fallback panel shape refresh skip hidden panel surface-tree scans.
- [x] Add integrated-compositor Xvfb stress for 24 map/resize/unmap/destroy cycles, eight geometry changes per window, WM liveness and stale managed-window cleanup.
- [x] Add IPC multi-subscriber workspace-event and notification-expiry/no-op-expiry coverage.
- [x] Keep the user-reported tearing fix (`ForceFullCompositionPipeline`) as resolved unless reproduced.
- [x] Move the existing WM unit-test modules into `crates/mrx-wm/src/main_tests.rs` without changing assertions.
- [x] Extract screen-locker process supervision into `crates/mrx-wm/src/locker.rs`.
- [x] Extract RandR monitor discovery and fallback handling into `crates/mrx-wm/src/monitor.rs`; preserve startup and refresh call sites.
- [x] Move monitor topology reconciliation, removed-monitor window migration/clamping, workspace preservation and focused-monitor fallback into `monitor.rs`.
- [x] Extract WM_CLASS/floating/mirror placement policy into `crates/mrx-wm/src/window.rs` and update all production/test call sites.
- [x] Update static architecture checks to follow moved test modules and extracted monitor-discovery code.

Evidence for these completions is in the roadmap, architecture plan, IPC audit and CI run #1521. The WM entry point is reduced from 6,484 to 5,027 lines at this checkpoint. Do not downgrade these items to pending or implement them again unless a regression is demonstrated.

## 4. Remaining work — current priority order

### Completed P0 — IPC snapshot publication correctness
- [x] Remove unconditional snapshot rebuilds after the 100 ms peer-disconnect timeout.
- [x] Add a two-second safety reconciliation that logs and signals state changes missed by producer notifications.
- [x] Audit X11/action, shell-request, IPC notification and D-Bus notification/expiry producers.
- [x] Add unit and IPC integration coverage proving idle subscribers do not rebuild on every timeout.
- [x] Throttle managed-drag snapshot publication to one per 16 ms while preserving final button-release publication.
- [x] Validate the `layout.rs` extraction and the IPC correction with full CI run #1532.

### P0 — Reproducible performance baseline
- [ ] Run `scripts/collect-mrx-core-evidence.sh` on the target live session and retain the evidence directory.
- [ ] Follow `docs/PERFORMANCE-BASELINE.md` for repeatable idle/active capture and retain both evidence directories.
- [ ] Record exact tested commit, kernel, NVIDIA driver, GLX renderer, monitor topology, compositor state and workload.
- [ ] Capture comparable idle and active runs with 0, 1 and as many IPC subscribers as practical.
- [ ] Record process CPU deltas, RSS/PSS/private-dirty memory, snapshot build/serialization counts and timings, idle wait timeouts, compositor frame-time/damage metrics and thread/socket counts.
- [ ] Keep before/after comparisons on the same machine, workload and display configuration. Do not infer performance gains without measurements.

### Paused — Further WM modularization
- [ ] Do not extract more modules until the corrected IPC implementation has a physical idle/active baseline and measurements identify the next real bottleneck.
- [ ] Continue one cohesive responsibility at a time (candidate areas include window lifecycle, workspace/layout, display, IPC, settings, process supervision, operations, notifications and session lifecycle).
- [ ] Keep X11 connection ownership explicit; do not duplicate authoritative state or add locks without a demonstrated concurrency need.
- [ ] Add focused tests and run the full suite after every extraction.
- [ ] Preserve IPC v3 and all current behaviour. Avoid simultaneous overlapping refactors by other agents.

### P1 — Compositor lifecycle hardening
- [x] Basic integrated-compositor Xvfb lifecycle stress (24 map/resize/unmap/destroy cycles).
- [ ] Add dedicated blur-cache eviction coverage.
- [ ] Add pixmap/picture leak/resource-release checks.
- [ ] Add Present timeout, pacing and fallback stress coverage.
- [ ] Exercise resize/destroy/remap races and long-running recovery.
- [ ] Preserve the invariant that only the integrated compositor is the production path; do not delete the standalone prototype without feature/test comparison.

### P1 — Qt Quick lifecycle and idle work
- [x] Audit known recurring timers and guard hidden opaque-fallback panel surface-tree scans.
- [ ] Inventory each native `QQuickView` and document why each needs a separate X11 surface.
- [ ] Profile native surface count, hidden-surface work, timers, memory and frame costs before changing architecture.
- [ ] Centralize surface creation/destruction and monitor hotplug only where it reduces complexity without changing behavior.
- [ ] Preserve popup grabs/dismissal, input regions, panel struts, per-monitor behavior, ARGB/opaque fallback and software-renderer fallback.

### P1 — Physical hardware acceptance
- [ ] On the user's CachyOS X11 system with GeForce GT 740 and NVIDIA 470xx, record actual GLX renderer and acceleration status.
- [ ] Verify Present completion/pacing and XRender fallback on physical hardware.
- [ ] Measure idle/active CPU/GPU, memory, frame-time p50/p95/p99 and damage metrics.
- [ ] Test physical monitor hotplug/reconnect, EDID and long-running compositor/session stability.
- [ ] Attach logs and benchmark report to the exact tested commit.
- This phase cannot be marked complete by GitHub CI or virtual displays.

### Other project-wide release gates (track in `ROADMAP.md`)
- [ ] Complete full WM state restoration and remaining ICCCM/EWMH focus/withdrawal/dialog edge cases.
- [ ] Complete physical monitor, EDID, mixed-DPI and dock-layout validation.
- [ ] Complete imported QML per-file/control/API compatibility audit and route supported actions through MRX APIs.
- [ ] Complete visual/accessibility consistency and full interactive Quickshell session validation.
- [ ] Test install/upgrade/rollback/removal in disposable Arch/CachyOS VMs and verify coexistence with existing user session configuration.
- [ ] Complete hardware compatibility matrix and release gates.

## 5. Required workflow for every continuation chat

1. Read this file, `ROADMAP.md`, `docs/ARCHITECTURE_OPTIMIZATION_PLAN.md`, `docs/IPC-STATE-PUBLICATION-AUDIT.md`, `docs/ARCHITECTURE.md`, `docs/COMPOSITOR-ARCHITECTURE.md` and relevant module/test files.
2. Query GitHub for the live head of `claude/integration`, latest commits, open PRs and latest CI. Also verify that `claude/ui-foundation` and `mrx/architecture-optimization` remain preserved. Do not assume the checkpoint SHA remains current.
3. Inspect the diff since the last recorded checkpoint. Claude/user patches may have arrived since this document was written.
4. Reconcile checklist state from code, tests, CI and hardware evidence. Update this document and `ROADMAP.md` in the same logical change when completion status changes.
5. Work on `claude/integration` for core work and reviewed Claude-patch integration unless the user explicitly redirects.
6. Before editing, identify files likely to be concurrently changed. Avoid conflicting edits, especially broad `main.rs` refactors.
7. Make the smallest test-backed change that advances the highest-priority unfinished item. Do not repeat completed work.
8. Run relevant targeted tests, then the full configured CI-equivalent gates. Inspect job steps and logs, not just the badge.
9. Commit and push only to the authorized branch. Never claim a push, test, benchmark or hardware validation that did not actually occur.
10. Update checkboxes only with evidence: code/tests for implementation, exact CI run for CI, and attached physical logs for hardware.

## 6. Continuation prompt for a new chat

Copy the following general prompt into a new ChatGPT chat:

> Continue my MRX Desktop project from the live GitHub repository, not from guesses or an old chat summary.
>
> Repository: https://github.com/manivelx/MRX-Desktop
> Active work/integration branch: `claude/integration`.
> Claude's UI source branch: `claude/ui-foundation` — preserve it and do not rewrite it.
> Preserved optimization branch: `mrx/architecture-optimization` — do not rewrite it or blindly merge its history.
>
> First read `docs/PROJECT-CONTINUATION.md`, `ROADMAP.md`, `docs/ARCHITECTURE_OPTIMIZATION_PLAN.md`, `docs/ARCHITECTURE.md`, `docs/COMPOSITOR-ARCHITECTURE.md`, `docs/FEATURE_STATUS.md` and `docs/VALIDATION.md`. Then fetch the live branch heads, recent commits, open PRs and latest GitHub Actions status. Compare the live repository with the checkpoint and reconcile what has changed before editing.
>
> Current recorded validation checkpoint: commit `148abaa4ba8d3c5a92ba31efbf7ad08b94889e02`, GitHub Actions run #1562 / run ID `50075895008`; both Rust and Arch Linux jobs passed. This is historical evidence only: verify the live head and latest CI before relying on it.
>
> ChatGPT handles Rust core, window manager, IPC, compositor/rendering, testing, documentation and later review/integration of Claude's patches. Claude is independently implementing the UI on `claude/ui-foundation`. Do not duplicate, overwrite or redesign Claude's work. When I provide Claude's patch files, inspect them carefully, identify their base commit and changed files, resolve conflicts against the live `claude/integration` branch, apply only reviewed changes to `claude/integration`, then run full CI. Do not push patches blindly or change Claude's source branch.
>
> Main unfinished priorities:
> 1. Dedicated compositor blur-cache invalidation/eviction tests with translucent-window damage.
> 2. Pixmap/picture resource-release and leak checks, resize/destroy/remap race tests.
> 3. Controlled missed-Present-completion/timeout stress and fallback recovery.
> 4. Physical CachyOS/X11 validation on GeForce GT 740 (Kepler) with NVIDIA 470.256.02: actual renderer/acceleration, frame pacing, idle/active CPU and memory, effects, multi-monitor/hotplug and long-running stability.
> 5. Remaining WM edge cases: maximized geometry restoration when another WM exits, override-redirect stacking, advanced withdrawal and nested-dialog focus.
> 6. End-to-end Quickshell integration after Claude's UI patches arrive, plus install/upgrade/rollback and application compatibility gates.
>
> Preserve Rust-first core, X11 target and IPC v3. Keep the integrated `mrx-wm` compositor as the production compositor; never start a second compositor alongside it. Keep `mrx-compositor` classified as a separate prototype/diagnostic binary. Do not touch my kernel, NVIDIA driver, bootloader, SDDM/Orbital, existing lock screen, Picom configuration, BSPWM session or unrelated desktop setup.
>
> Make small, coherent, test-backed commits. Do not weaken tests, remove assertions, disable features or invent work to make progress look larger. Run formatting, workspace tests, Clippy, builds and relevant Xvfb/Xephyr tests; inspect CI logs. Clearly distinguish virtual CI from physical hardware validation.
>
> Persist every meaningful completion in GitHub: update this continuation document, `ROADMAP.md` and relevant architecture/feature docs with the actual changes, exact commit SHA, CI run URL/status, remaining tasks and next action. Push only to `claude/integration` unless I explicitly authorize another branch.
>
> Work autonomously and continue through related tasks without frequent status interruptions. At the end of the session, leave a precise handoff so a new chat can resume without repeating work.

## 7. Status update log

### 2026-12-17 — IPC publication correction at c6344e0; CI run #1532 green
- Verified full CI run #1532 green on exact commit `c6344e0b2e37971cd2d47a6709d69c302b05e20b` (Rust and Arch Linux jobs).
- Pushed `layout.rs` for tiling/work-area projection and stacking reconciliation; no further module extraction was performed after it.
- Corrected `stream_ipc_snapshots`: no rebuild after unchanged 100 ms timeout; two-second safety reconciliation detects/logs/signals missed state notifications.
- Re-audited X11/action, shell, IPC notification and D-Bus notification/expiry publication producers.
- Added idle-subscriber IPC integration assertion, two-second safety scheduling test and 16 ms drag throttle test.
- Ported the RAM-log session change from `6e066c9` and slow-event diagnostics from `1834fd7` without merging unrelated Claude branch history or modifying `claude/ui-foundation`.
- Changed `collect-mrx-core-evidence.sh` to sample in `$XDG_RUNTIME_DIR` and copy the completed bundle to Downloads once at the end.
- Rust and Arch CI both passed workspace tests, Clippy, Qt Quick/QML, IPC, Xvfb/Xephyr, compositor and release packaging. Physical CachyOS/GT 740/NVIDIA 470 validation remains outstanding.
- Future sessions must append dated updates and keep checklists synchronized.


### 2026-12-17 evening — integration branch core/rendering checkpoint
- Active work moved to `claude/integration` for core changes and later Claude patch integration; `claude/ui-foundation` remains Claude's source branch and is preserved. `mrx/architecture-optimization` remains preserved.
- Fixed paused-drag and floating move/resize snapshot geometry consistency; added Xvfb regression coverage.
- Avoided cloning full window metadata in the layout hot path.
- Improved compositor rounded-corner/shadow cache eviction to retain live entries; cached shadow filter/scale transform setup.
- Added CI execution of workspace-slide tests in normal Present and forced timer-fallback modes; made fallback log assertion ANSI-format tolerant.
- Added soft cache-eviction unit tests and updated architecture documentation.
- CI run #1562 / run ID `50075895008` passed both Rust and Arch Linux jobs on tested commit `148abaa4ba8d3c5a92ba31efbf7ad08b94889e02`: https://github.com/manivelx/MRX-Desktop/actions/runs/50075895008
- Still outstanding: dedicated blur invalidation/resource leak/missed-Present stress, physical GT 740/NVIDIA 470 validation, remaining WM edge cases and final Claude UI patch integration.


### 2026-12-17 late — independent audit preparation
- Rechecked live branch comparison: `claude/integration` is ahead of with no missing commits from `claude/ui-foundation`; preserve both roles. The optimization branch remains separately preserved.
- Verified newer full CI run #1565 / run ID `50118121764` passed both Rust and Arch Linux jobs on docs-only commit `1067433d7faaee6720c6d566066d3f9a028e83eb`. The substantive code checkpoint remains `148abaa`; this later CI run revalidated it.
- Inspected production compositor source paths for surface capture/free, unmap/destroy, blur-cache invalidation, effect-cache eviction, Present completion and timer pacing. This was a source review only, not a code modification or hardware test.
- Added `docs/INDEPENDENT-AUDIT-HANDOFF.md` with verified branch/CI context, focused source-review observations and a concrete independent verification checklist. No unverified bug is labelled confirmed.
- Next: have independent reviewer validate the compositor timeout semantics and resource lifecycle under stress; then fix only reproduced defects with regression tests. Physical GT 740/NVIDIA 470 and real-session acceptance remain user-hardware gates.


### 2026-12-17 — blur-cache invalidation policy coverage added
- Added a pure blur-cache eviction selector and three unit tests covering clean live entries, dirty-region intersection, and dead source pixmap removal.
- Code commit: `9928a013133d04211c9f450bf160199bbc6df8c1`.
- GitHub Actions CI #1575 / run ID `50121589407` was queued when this handoff was written; do not treat the change as validated until both Rust and Arch Linux jobs finish successfully.
- This is policy-level unit coverage only. Translucent-window/XDamage integration, actual X resource accounting, recapture races and missed-Present stress remain outstanding.


### 2026-12-17 — compositor cache and retained-surface hardening
- Added a pure blur-cache invalidation selector with tests for live cache retention outside dirty regions, dirty-region intersection invalidation and dead source pixmap removal (`9928a013133d04211c9f450bf160199bbc6df8c1`).
- Fixed workspace-slide completion to release a superseded retained pixmap/picture once the incoming window has a fresh replacement capture; added a focused selection-policy unit test (`4b134c975c2a74d685d354cd7940f46d15e9f37f`).
- Applied rustfmt correction in `2e4e7424325563fd7e53aba5398311c1e6e55603` after CI #1580 caught formatting only.
- Full CI #1581 / run ID `50122013244` passed both Rust and Arch Linux jobs: https://github.com/manivelx/MRX-Desktop/actions/runs/50122013244. Rust passed formatting, workspace tests, Clippy, debug/release builds, Xvfb/Xephyr, compositor Present and forced timer fallback, IPC and packaging. Arch passed formatting, tests, Clippy, debug/release builds, Qt Quick/QML, Xvfb/Xephyr, compositor, Quickshell smoke and packaging.
- Remaining: actual X server resource-count/leak assertions, translucent-window/XDamage integration stress, controlled missed-Present-completion test and physical GT 740/NVIDIA 470 acceptance. Do not claim hardware validation from CI.


### 2026-12-18 — Claude Qt Quick shell performance patches integrated
- Integrated the three supplied patch files, originally based on 7f16a3c (verified as ancestor of claude/integration), into the active branch. The seven target files matched the expected patch-base content before modification.
- Updated prototype/qtquick/qml/design/DsGlyph.qml: replaced unconditional/rapid repaint polling with dot-key refresh, scheduled matrix-face blink, and animation timers only for modes that need frames.
- Updated DsControl.qml, DsProcesses.qml, DsSeekBand.qml and DsSettingsApp.qml to gate their recurring timers on the pooled popup window's visibility.
- Updated prototype/qtquick/main.cpp to stop outside-pointer polling on dismissal, start it only for pinned popups (including hover-to-pinned transition), and remove the 400 ms opaque-shape scan timer. Updated panel.qml to schedule region/shape refresh on status-island width changes.
- Seven sequential commits were pushed to claude/integration; final commit: 9e91e0f94628a866f6a9ea1e9b508b5a3897b8da. The branch is 54 commits ahead of the verified patch base; seven Qt Quick files are changed by this patch series.
- GitHub Actions CI #1593 / run ID 50138469308 was pending when this entry was written: https://github.com/manivelx/MRX-Desktop/actions/runs/50138469308. Do not call the patches build-verified until the run finishes and its job steps are inspected.
- No local Qt/C++ compilation or runtime measurements were performed during integration. Claude must independently compile the Qt Quick prototype, parse/load the affected QML, run functional tests and inspect regressions. User-side baseline/after compositor stats and fast-window-shaking ghost-text observations remain required.
- Known review focus: initial/resumed face blink after popup hide/show; whether every relevant timer/helper is truly suspended while hidden; hover-open versus pinned outside-click semantics; status-island input-region/shape correctness when widths change; QML binding/runtime warnings; C++ compile/link errors; CPU wakeups/process spawn rate and wallpaper repaint frequency.
- Preserve claude/ui-foundation and mrx/architecture-optimization; no changes were made to those branches. Physical CachyOS/GT 740/NVIDIA 470 acceptance remains a separate user-hardware gate.
