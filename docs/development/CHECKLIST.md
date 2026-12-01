# MRX Desktop — Development Checklist

> **Live phase:** Phase 1 — Qt Quick host startup and QML correctness  
> **Branch:** `mrx/ui-qtquick-prototype`  
> **Latest inspected branch HEAD before this checklist update:** `e777f124da32c58e6a7f4bf9e7175a08a1f03eda`  
> **Latest inspected CI baseline:** [Run #955](https://github.com/manivelx/MRX-Desktop/actions/runs/46578338351) — Rust job passed; Arch job failed in Qt Quick Xvfb startup smoke.

This is the authoritative live task ledger. Read it together with [PLAN.md](PLAN.md) before every MRX task. Update it immediately whenever work is completed, blocked or newly discovered. Mark items complete only with evidence.

## Current blocker — Qt Quick host startup under Xvfb

The previous smoke test waited for `[MRX] X11 prototype started` and timed out. The job log confirms the C++ host compiled and linked. QML lint ran but emitted unqualified-access warnings. The smoke failure output did not preserve enough host diagnostics to identify the root cause. The host was launched directly; it did not accept timeout exit 124 as success. Cleanup killed it, and no deterministic graceful-exit test existed.

- [ ] Run CI on the latest implementation commits and capture complete smoke failure output.
- [ ] Identify actual startup failure: Qt QPA plugin, QML module/import, X11 initialization, environment, process exit or other evidence.
- [ ] Keep the startup assertion strict; do not weaken it.
- [ ] Verify host startup and QML loading under Xvfb.
- [ ] Verify graceful shutdown exits naturally with status 0.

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
- [x] Make qmllint warnings fatal in CI with `--warnings-as-errors`. Commit: `50ab587ead823ad30c346db937ca4ec2513b1b4e`.
- [ ] Verify the installed Qt's qmllint accepts `--warnings-as-errors` and that the updated QML is warning-free.
- [ ] Pass deterministic startup/shutdown test in CI.
- [ ] Pass full interactive Qt Quick Xvfb smoke test.
- [ ] Diagnose and fix the actual startup failure from complete logs.
- [ ] Verify no QML runtime warnings/errors.

### Early target hardware checkpoint

- [ ] Run graphics probe on actual GT 740 / NVIDIA 470 system for about 10 minutes.
- [ ] Record QSG_INFO, graphics API, GL vendor/renderer/version/profile, stability and fallback.
- [ ] Keep this separate from final Phase 6 hardware acceptance.

## Phase 2 — IPC v3 integration

- [ ] Verify asynchronous IPC connection and subscription acknowledgement.
- [ ] Verify snapshot reception/application and request correlation.
- [ ] Verify frame-size limit and malformed/oversized frame rejection.
- [ ] Verify timeout, disconnection, reconnection and stale-socket handling.
- [ ] Verify monitor-local workspace display and switching against real Rust WM.
- [ ] Stall/unavailable command endpoint; prove GUI input/rendering remains responsive and verify recovery.

## Phase 3 — X11 panel and Rust WM integration

- [ ] Reuse Qt's native XCB connection for atom discovery and EWMH operations; remove redundant discovery connection without disconnecting Qt-owned connection.
- [ ] Preserve create → EWMH properties → map/show ordering; current code already does this.
- [ ] Verify dock window type, partial/legacy struts, sticky/all-desktop and skip-taskbar/skip-pager.
- [ ] Verify root workarea reflects strut.
- [ ] Verify compositor detection and opaque fallback.
- [ ] Verify panel does not steal focus.
- [ ] Verify click-through outside interactive controls.
- [ ] Verify multi-monitor layout and monitor hotplug, including popup-open case.
- [ ] Add/execute Rust WM tests for dock/strut, override-redirect, popup stacking, focus and monitor behavior.

## Phase 4 — Popup and overlay lifecycle

- [ ] Verify existing pointer/keyboard grab acquisition and release on target X server.
- [ ] Verify Escape and outside-click dismissal.
- [ ] Verify grab-failure path and utility-window fallback.
- [ ] Verify transient parent, popup stacking and focus preservation.
- [ ] Run dedicated 1,000-cycle popup stress test; verify pooled window reuse, no stale grabs/windows/focus leaks/resource growth.
- [ ] Verify compositor and no-compositor behavior.
- [ ] Verify monitor hotplug while popup is open.
- [ ] Repeat with MRX compositor when available.

## Phase 5 — Automated integration and regression

- [ ] Run full CI after latest commits; record new run and outcome.
- [ ] Pass Rust format, tests, Clippy, debug and release builds.
- [ ] Pass shell/static and existing Xvfb/Xephyr regressions.
- [ ] Pass Qt C++ build and warning-free qmllint.
- [ ] Pass Qt Quick startup/shutdown and interactive Xvfb smoke tests.
- [ ] Exercise OpenGL and Qt software API paths where supported; report skips.
- [ ] Confirm tests do not alter host desktop configuration.
- [ ] Keep 1,000-cycle stress test as dedicated/manual test, not routine fast CI.

## Phase 6 — Physical GT 740 acceptance

- [ ] Test actual GT 740 GK107 / 10de:0fc8 with NVIDIA 470.256.02.
- [ ] Record CachyOS, kernel, Qt, QPA and renderer versions.
- [ ] Verify startup and sustained stability.
- [ ] Verify panel, popup, focus, workspace and compositor behavior.
- [ ] Verify click-through and monitor hotplug.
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
| [CI #955](https://github.com/manivelx/MRX-Desktop/actions/runs/46578338351) | Failed | Rust job passed. Arch Qt host compiled; qmllint emitted warnings; Xvfb smoke timed out waiting for host startup marker. |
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
