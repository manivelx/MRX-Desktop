# MRX Desktop — Project Continuation State

Last reconciled: 2026-12-17
Repository: https://github.com/manivelx/MRX-Desktop
Authoritative work branch: `mrx/architecture-optimization`
Latest branch HEAD after handover documentation commits: `1109f6505591aa86f3e14d5b18b519fe8cd4bf20`.
Latest fully successful code-validation baseline: [Run #1495](https://github.com/manivelx/MRX-Desktop/actions/runs/49994732377) — success on code commit `8b910f14e5a9ef93cf6d24f3dd00e3a66962468d`. Subsequent commits through `1109f65` are documentation-only.

This file is the handover entry point for future ChatGPT/Codex/Claude sessions. Read it together with `ROADMAP.md`, `docs/ARCHITECTURE_OPTIMIZATION_PLAN.md` and `docs/IPC-STATE-PUBLICATION-AUDIT.md` before proposing or making changes. The repository at the current branch HEAD is the source of truth; this document is a dated checkpoint, not a substitute for re-verifying live GitHub state.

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

The branch ref was checked directly through GitHub after documentation updates and points to `1109f6505591aa86f3e14d5b18b519fe8cd4bf20` (short SHA `1109f65`). The code-validation baseline immediately before the documentation handover was `8b910f14e5a9ef93cf6d24f3dd00e3a66962468d` (short SHA `8b910f1`), whose message is `docs: record compositor lifecycle and IPC fanout test coverage`. The commits after that baseline add the continuation handover, correct the stale IPC feature-status description, and link the handover from `ROADMAP.md`; they do not change code.

CI run #1495 is completed and successful on the exact code-validation baseline `8b910f1`:
- Rust job: success; formatting, workspace tests, Clippy, build, static checks, Xvfb/Xephyr integration, IPC protocol smoke, compositor smoke/slide, release build and packaging all passed.
- Arch Linux job: success; formatting, workspace tests, Clippy, Qt Quick host build, QML lint, software-renderer Xvfb host smoke, ARGB/rounded-transparency checks, IPC, WM input, compositor, Xephyr, Quickshell smoke, release build and packaging all passed.
- The documentation pushes triggered runs #1496 and #1497, which were cancelled by GitHub Actions during the rapid successive documentation commits. They do not indicate code/test failures. No code changed after the successful #1495 baseline.
- This is automated CI/container/virtual-X evidence. It is not physical CachyOS/GT 740/NVIDIA 470 validation.

Useful source of truth:
- `ROADMAP.md`: project-wide phased checklist.
- `docs/ARCHITECTURE_OPTIMIZATION_PLAN.md`: optimization observations, implementation notes, priorities and acceptance.
- `docs/IPC-STATE-PUBLICATION-AUDIT.md`: source-level mutation inventory and IPC publication concurrency contract.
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

Evidence for these completions is in the roadmap, architecture plan, IPC audit and CI run #1495. Do not downgrade these items to pending or implement them again unless a regression is demonstrated.

## 4. Remaining work — current priority order

### P0 — Reproducible performance baseline
- [ ] Run `scripts/collect-mrx-core-evidence.sh` on the target live session and retain the evidence directory.
- [ ] Record exact tested commit, kernel, NVIDIA driver, GLX renderer, monitor topology, compositor state and workload.
- [ ] Capture comparable idle and active runs with 0, 1 and as many IPC subscribers as practical.
- [ ] Record process CPU deltas, RSS/PSS/private-dirty memory, snapshot build/serialization counts and timings, idle wait timeouts, compositor frame-time/damage metrics and thread/socket counts.
- [ ] Keep before/after comparisons on the same machine, workload and display configuration. Do not infer performance gains without measurements.

### P1 — Finish WM modularization
- [ ] Inspect current `crates/mrx-wm/src/main.rs` and existing extracted modules before choosing the next boundary.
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
> Before changing anything, fetch the live branch HEAD, latest commits, open PRs and latest GitHub Actions status. Compare them with the checkpoint in the continuation document and reconcile completed work. The last code-validation checkpoint was `8b910f14e5a9ef93cf6d24f3dd00e3a66962468d` with CI run #1495 green; the current documentation-only branch HEAD at handover time is `1109f6505591aa86f3e14d5b18b519fe8cd4bf20`. Do not assume either is still the latest.
>
> Continue on `mrx/architecture-optimization`. Do not create a new integration branch. Do not modify `claude/ui-foundation`, `development` or `main`. Preserve existing UI work, Rust-first core, X11 target and IPC v3 compatibility. Do not rewrite the desktop or repeat completed tasks.
>
> Important: event-driven IPC snapshot publication is already implemented, including the shared generation/condition-variable signal, WM/X11, shell and notification mutation wakeups, coalescing, and bounded 100 ms idle disconnect detection. Snapshot/geometry/monitor extraction, health metrics, evidence collector, Qt Quick timer guard, compositor ownership documentation, integrated compositor lifecycle smoke and IPC multi-subscriber/expiry tests are also already present. Verify these facts in source and tests; do not treat them as unfinished.
>
> Current unfinished priorities: (1) reproducible idle/active performance baselines, (2) incremental WM modularization, (3) dedicated compositor blur-cache/resource-leak/Present-timeout stress, (4) Qt Quick native-surface and hidden-work profiling, and (5) physical CachyOS + GT 740 + NVIDIA 470xx validation. Also maintain the broader release gates in ROADMAP.md.
>
> Work autonomously and persistently, but do not make broad or risky changes without inspecting the exact code. Make one cohesive, test-backed change at a time. Run relevant tests and the full CI-equivalent suite; inspect logs. Update the checklists and this continuation document with exact commit/CI/benchmark evidence after each completed work package. Push only to the authorized optimization branch. Never claim hardware validation from virtual CI. Keep the user's existing kernel, NVIDIA driver, SDDM/Orbital, lock screen, Picom configuration and unrelated desktop settings untouched.
>
> At the end of each session, leave the repository with an accurate handover: what changed, commit SHA, CI run, tests, remaining tasks, blockers and the exact next action. If no code change is justified, explain the evidence and select the next genuinely unfinished task rather than inventing work.

## 7. Status update log

### 2026-12-17 — code checkpoint at 8b910f1; documentation handover at 1109f65
- Verified branch HEAD: `8b910f14e5a9ef93cf6d24f3dd00e3a66962468d`.
- Verified CI run #1495 green on the exact HEAD (Rust and Arch Linux jobs).
- Commit records integrated compositor lifecycle Xvfb stress and IPC multi-subscriber/notification-expiry coverage.
- Confirmed event-driven IPC publication is already implemented; measured performance baselines remain outstanding.
- Added `docs/PROJECT-CONTINUATION.md`, corrected the stale IPC description in `docs/FEATURE_STATUS.md`, and linked this handover from `ROADMAP.md`.
- Documentation commits: `243c83d` (handover), `9b7f941` (IPC status correction), `1109f65` (roadmap link). CI runs #1496/#1497 were cancelled during rapid pushes; code-validation run #1495 remains green for unchanged code.
- This document is the new continuation entry point. Future sessions must append dated updates and keep checklists synchronized.
