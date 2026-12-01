# MRX Desktop — Development Checklist

> **Live phase:** Phase 1 — Qt Quick host startup and QML correctness  
> **Branch:** `mrx/ui-qtquick-prototype`  
> **Latest inspected branch HEAD before this checklist update:** `18722ef115a86cfa9368e7b941b4bf3d224f3237`  
> **Latest inspected CI:** [Run #979](https://github.com/manivelx/MRX-Desktop/actions/runs/46685033305) on `1c1219f` — Rust job passed; Arch Qt build and zero-warning QML lint passed. Lifecycle trace proves a spontaneous panel `closeEvent` occurs immediately after entering `app.exec()`, followed by `lastWindowClosed`, `aboutToQuit`, and clean return. The panel is initially visible but not yet exposed. New diagnostics now record its XID, MRX WM close/unmap/destroy events, and WM stdout/stderr; CI is pending.

This is the authoritative live task ledger. Read it together with [PLAN.md](PLAN.md) before every MRX task. Update it immediately whenever work is completed, blocked or newly discovered. Mark items complete only with evidence.

## Current blocker — Qt Quick host startup under Xvfb

CI #979's window-lifecycle trace identifies the immediate trigger: after `panel.show()` reports visible (but not exposed), the panel receives a spontaneous close event as soon as the event loop starts. Its visibility changes to false, then `QGuiApplication::lastWindowClosed` and `aboutToQuit` fire; `app.exec()` returns 0. This establishes that Qt's default last-window-closed behavior is ending the event loop in response to an external close event. It does not yet identify which X11 participant sent/delivered that close. Do not disable `quitOnLastWindowClosed` or weaken the startup assertion. The next run logs the panel XID, MRX WM ICCCM close requests, UnmapNotify/DestroyNotify, and the WM's complete output so the sender can be identified.

- [x] Diagnose Run #969 CI failure: unsupported `qmllint --warnings-as-errors` option prevented the Xvfb smoke step from running.
- [x] Replace the unsupported lint flag with documented `qmllint --max-warnings 0`; commit and CI verification pending.
- [x] Verify Arch accepts `qmllint --max-warnings 0`; Run #971 passed with zero warnings.
- [x] Run #971 Xvfb smoke and capture the actual observed state: Qt process exited status 0; captured Qt log was empty; startup marker absent.
- [x] Harden smoke diagnostics: explicitly set Qt debug/info/warning/critical logging rules, print all QT_* variables, and add a shell-side launch sentinel. Commit: `d1b4f3162f60ef3458a6f46af7bfa61e3b22d650`.
- [x] Add direct `stderr` lifecycle markers at `main()` entry, after `QGuiApplication` construction, after X11 adapter validation, before `app.exec()`, and after its return. Commits: `b898328`, `88a6cc8`.
- [x] Run CI against independent lifecycle markers. CI #977 proves `app.exec()` returns 0 immediately after successful main/QGuiApplication/X11 initialization; the timer does not fire.
- [x] Add direct window-lifecycle diagnostics for panel closeEvent, visibility changes, `lastWindowClosed`, and `aboutToQuit`. Commit: `897426a`.
- [x] Add panel XID, MRX WM ICCCM close-request/unmap/destroy logging, and print the WM log on Qt smoke failure. Commits: `f7cddcd`, `353746c`, `18722ef`.
- [ ] Run CI against X11/WM lifecycle diagnostics and identify which participant sends the panel close.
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
- [x] Configure qmllint to fail on warnings using a zero-warning threshold. Initial `--warnings-as-errors` flag was unsupported by the installed Arch qmllint; corrected to documented `--max-warnings 0` in the latest workflow commit (verify below).
- [x] Verify Arch qmllint accepts `--max-warnings 0` and the updated QML is warning-free (CI #971).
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
| [CI #955](https://github.com/manivelx/MRX-Desktop/actions/runs/46578338351) | Failed | Rust job passed. Arch Qt host compiled; qmllint emitted unqualified-access warnings; Xvfb smoke timed out waiting for host startup marker. |
| [CI #969](https://github.com/manivelx/MRX-Desktop/actions/runs/46581410498) | Failed | Rust job passed; Arch Qt host compiled; `qmllint --warnings-as-errors` failed with `Unknown option`; Xvfb and subsequent Arch tests were skipped. |
| [CI #971](https://github.com/manivelx/MRX-Desktop/actions/runs/46587710749) | Failed | Rust job fully passed. Arch job passed Rust checks, Qt build and zero-warning QML lint. Deterministic smoke saw host exit 0 with empty stdout/stderr and no startup marker; later Arch tests skipped. |
| [CI #973](https://github.com/manivelx/MRX-Desktop/actions/runs/46659198980) | Failed | Rust job fully passed. Arch job passed Rust checks, Qt build and zero-warning QML lint. The shell launch sentinel and controlled Qt logging environment were confirmed, but the Qt process exited status 0 almost immediately with no process remaining and no Qt output; later Arch tests skipped. |
| [CI #977](https://github.com/manivelx/MRX-Desktop/actions/runs/46676637654) | Failed | Rust job passed; Arch build and zero-warning QML lint passed. Direct stderr markers show `main()`, `QGuiApplication`, and X11 adapter all succeed; `app.exec()` returns 0 immediately before the graceful-exit timer. Window lifecycle remains under investigation. |
| [CI #979](https://github.com/manivelx/MRX-Desktop/actions/runs/46685033305) | Failed | Rust job passed; Arch build and zero-warning QML lint passed. A spontaneous panel closeEvent immediately after entering the event loop triggers `lastWindowClosed` and `aboutToQuit`; panel was visible but not yet exposed. Added XID and MRX WM close/unmap/destroy diagnostics plus WM log capture for next run. |
| `4dbac80` | Committed | Replaced unsupported qmllint flag with `--max-warnings 0`. |
| `d1b4f31` | Committed | Controlled Qt logging rules and added shell-side launch sentinel plus Qt environment diagnostics to startup smoke. |
| `b898328` | Committed | Added direct stderr markers around main entry, QGuiApplication construction, X11 adapter validation and event-loop entry/return to bypass Qt logging. |
| `88a6cc8` | Committed | Corrected diagnostic marker newline formatting. |
| `897426a` | Committed | Added panel closeEvent, visibility, lastWindowClosed and aboutToQuit tracing to identify the clean event-loop exit trigger. |
| `f7cddcd` | Committed | Log panel X11 window ID for correlation with WM events. |
| `353746c` | Committed | Log WM ICCCM close requests and X11 UnmapNotify/DestroyNotify events. |
| `18722ef` | Committed | Include MRX WM process state and full WM log in Qt startup failure diagnostics. |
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
