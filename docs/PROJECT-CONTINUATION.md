# MRX Desktop — Project Continuation State

Last reconciled: 2026-12-17
Repository: https://github.com/manivelx/MRX-Desktop
Authoritative work branch: `mrx/architecture-optimization`
Latest verified code-validation checkpoint: `c6344e0b2e37971cd2d47a6709d69c302b05e20b`.
Latest full CI: [Run #1532](https://github.com/manivelx/MRX-Desktop/actions/runs/50042318339) — both Rust and Arch Linux jobs succeeded on that exact commit. The branch may advance with later documentation-only commits; always fetch its live HEAD.

This file is the handover entry point for future ChatGPT/Codex/Claude sessions. Read it together with `ROADMAP.md`, `docs/ARCHITECTURE_OPTIMIZATION_PLAN.md`, `docs/IPC-STATE-PUBLICATION-AUDIT.md` and `docs/PERFORMANCE-BASELINE.md` before proposing or making changes. The repository at the current branch HEAD is the source of truth; this document is a dated checkpoint, not a substitute for re-verifying live GitHub state.

## 1. Branch and scope rules

- Continue on `mrx/architecture-optimization`.
- Do not create another integration branch unless the user explicitly asks.
- `claude/ui-foundation` is a read-only reference. Do not push, merge, rebase, reset, or otherwise modify it.
- Do not modify `development` or `main` as part of this optimization work.
- The optimization branch was intentionally established as a clean source-tree snapshot based on `development`; it does not inherit the Claude branch's commit ancestry or contributor/co-author trailers. Do not attempt a history merge with the Claude branch.
- Preserve the existing Qt Quick UI work. Do not replace or redesign it as part of core optimization.
- Preserve Rust as the primary language for WM/core/compositor/services, X11 as the target, and IPC v3 compatibility.
- Do not rewrite the desktop or perform broad refactors. Make small, cohesive, test-backed changes.
- Do not alter the user's kernel, NVIDIA driver, bootloader, SDDM/Orbital setup, existing lock screen, Picom configuration, or unrelated desktop configuration. Never start a second compositor alongside the integrated MRX compositor.
- The user has reported that the tearing issue was fixed with `ForceFullCompositionPipeline`. Do not reopen that issue without new evidence.
- Never claim physical GPU/hardware validation from Xvfb, Xephyr, container, or software-renderer tests.

## 2. Verified current checkpoint

The latest verified full-validation checkpoint is `c6344e0b2e37971cd2d47a6709d69c302b05e20b` (short SHA `c6344e0`). It includes the pushed layout module, corrected generation-driven IPC snapshot publisher, two-second safety reconciliation, 16 ms drag throttle, idle subscriber regression tests, RAM-backed session logs, slow-event diagnostics, and the RAM-buffered evidence collector. Run #1532 passed on this exact SHA.

CI run #1532 is completed and successful on the exact checkpoint `c6344e0`:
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

1. Read this file, `ROADMAP.md`, `docs/ARCHITECTURE_OPTIMIZATION_PLAN.md`, `docs/IPC-STATE-PUBLICATION-AUDIT.md` and relevant module/test files.
2. Query GitHub for the current head of `mrx/architecture-optimization`, latest commits, open PRs and latest CI. Do not assume the checkpoint SHA remains current.
3. Inspect the diff since the last recorded checkpoint. Other agents or the user may have completed tasks after this document was written.
4. Reconcile checklist state from code, tests, CI and hardware evidence. Update this document and `ROADMAP.md` in the same logical change when completion status changes.
5. Work only on `mrx/architecture-optimization` unless the user explicitly redirects.
6. Before editing, identify files likely to be concurrently changed. Avoid conflicting edits, especially broad `main.rs` refactors.
7. Make the smallest test-backed change that advances the highest-priority unfinished item. Do not repeat completed work.
8. Run relevant targeted tests, then the full configured CI-equivalent gates. Inspect job steps and logs, not just the badge.
9. Commit and push only to the authorized branch. Never claim a push, test, benchmark or hardware validation that did not actually occur.
10. Update checkboxes only with evidence: code/tests for implementation, exact CI run for CI, and attached physical logs for hardware.

## 6. Continuation prompt for a new chat

Copy the following prompt into a new ChatGPT chat:

> Continue my MRX Desktop project from the repository, not from guesses or an old chat summary.
>
> Repository: https://github.com/manivelx/MRX-Desktop
> Work branch: `mrx/architecture-optimization`.
> Read `docs/PROJECT-CONTINUATION.md`, `ROADMAP.md`, `docs/ARCHITECTURE_OPTIMIZATION_PLAN.md`, `docs/IPC-STATE-PUBLICATION-AUDIT.md` and relevant source/tests first.
>
> Before changing anything, fetch the live branch HEAD, latest commits, open PRs and latest GitHub Actions status. Compare them with the checkpoint in the continuation document and reconcile completed work. The last full-validation code checkpoint is `c6344e0b2e37971cd2d47a6709d69c302b05e20b` with CI run #1532 green. Later documentation-only commits may advance the branch HEAD; always fetch the live ref.
>
> Continue on `mrx/architecture-optimization`. Do not create a new integration branch. Do not modify `claude/ui-foundation`, `development` or `main`. Preserve existing UI work, Rust-first core, X11 target and IPC v3 compatibility. Do not rewrite the desktop or repeat completed tasks.
>
> Important: the IPC idle rebuild defect was corrected and validated at `c6344e0` (CI #1532). Subscribers build initially, then on generation changes, with a two-second safety reconciliation; 100 ms timeouts only probe disconnects. Missed notifications are logged and signalled. Managed-drag publication is capped at 16 ms. The idle IPC integration test and safety/drag unit tests pass. Do not revert to the earlier unconditional 100 ms rebuild loop.
>
> Current unfinished priorities: (1) reproducible idle/active performance baselines on the target session, (2) dedicated compositor blur-cache/resource-leak/Present-timeout stress, (3) Qt Quick native-surface and hidden-work profiling, and (4) physical CachyOS + GT 740 + NVIDIA 470xx validation. Keep further WM extraction paused until measurements identify a worthwhile target. Also maintain the broader release gates in ROADMAP.md.
>
> Work autonomously and persistently, but do not make broad or risky changes without inspecting the exact code. Make one cohesive, test-backed change at a time. Run relevant tests and the full CI-equivalent suite; inspect logs. Update the checklists and this continuation document with exact commit/CI/benchmark evidence after each completed work package. Push only to the authorized optimization branch. Never claim hardware validation from virtual CI. Keep the user's existing kernel, NVIDIA driver, SDDM/Orbital, lock screen, Picom configuration and unrelated desktop settings untouched.
>
> At the end of each session, leave the repository with an accurate handover: what changed, commit SHA, CI run, tests, remaining tasks, blockers and the exact next action. If no code change is justified, explain the evidence and select the next genuinely unfinished task rather than inventing work.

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
