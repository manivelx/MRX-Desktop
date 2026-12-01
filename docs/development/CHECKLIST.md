# MRX Desktop — Development Checklist

> **Live status:** Phase 1 — Qt Quick host startup and QML correctness  
> **Last updated:** 2026-12-01  
> **Branch:** `mrx/ui-qtquick-prototype`  
> **Known baseline HEAD:** `56fe91b449f291cf3910cd27478d0136ddab587e`  
> **Latest inspected CI:** [Run #955](https://github.com/manivelx/MRX-Desktop/actions/runs/46578338351) — failed in Qt Quick Xvfb runtime smoke.

This is the live task ledger. Update it whenever a task is completed, newly discovered, or blocked. Keep completed items checked only when evidence is available.

## Current blocker — Qt Quick host does not reach startup log

- [ ] Reproduce and diagnose the Xvfb timeout waiting for `[MRX] X11 prototype started`.
- [ ] Capture the complete Qt process stdout/stderr, exit code and relevant environment on timeout.
- [ ] Identify and fix the actual cause (QPA/platform plugin, QML module/import, startup path, environment, or other evidence-backed cause).
- [ ] Keep the smoke test strict; do not replace the startup assertion with a weaker check.
- [ ] Confirm the application starts and loads QML under Xvfb software rendering.
- [ ] Confirm clean shutdown and useful failure diagnostics.

## Phase 1 — Qt Quick host and QML

- [x] Correct invalid Qt native-interface header include; use the supported QGuiApplication native interface path. Commit: `d0468d12ab138286daadad423e59c3ea75c5a9fc`.
- [x] Align Arch CI dependency assertion ordering. Commit: `19d8eec2e690aa33f6c6bea882d1857ce306ac6b`.
- [x] Make XCB atom fallback type explicit. Commit: `6309e0207c738f4b14b57a7e1ab9b248149b749b`.
- [x] Invoke qmllint from the Arch Qt tool directory. Commit: `56fe91b449f291cf3910cd27478d0136ddab587e`.
- [x] Qt Quick C++ host compiles and links in Arch CI #955.
- [ ] Resolve remaining qmllint unqualified-access warnings in `prototype/qtquick/qml/panel.qml` (`modelData.name`, `modelData.active`, `root.mrxIpc`, `modelData.id`).
- [ ] Pass the complete Qt Quick Xvfb runtime smoke test.
- [ ] Verify QML component creation and runtime bindings without warnings/errors.

## Phase 2 — IPC v3 integration

- [ ] Verify asynchronous IPC connection and subscription acknowledgement.
- [ ] Verify snapshot reception and state application.
- [ ] Verify request correlation and timeout/error handling.
- [ ] Verify 64 KiB frame limit and malformed/oversized frame rejection.
- [ ] Verify reconnection and stale/disconnected socket handling.
- [ ] Verify monitor-local workspace rendering and workspace-switch requests.
- [ ] Verify behavior against the real Rust WM, not only a mock.

## Phase 3 — X11 panel integration

- [ ] Verify XCB atom discovery and native connection lifecycle.
- [ ] Verify dock window type and EWMH hints.
- [ ] Verify partial and legacy struts and resulting workarea.
- [ ] Verify sticky/all-desktop and skip-taskbar/skip-pager behavior.
- [ ] Verify required properties are set before mapping.
- [ ] Verify compositor-selection detection and opaque fallback.
- [ ] Verify panel startup/update does not steal focus.
- [ ] Verify multiple monitors and monitor changes.

## Phase 4 — Popup and overlay lifecycle

- [ ] Verify reusable popup creation and repeated reuse.
- [ ] Verify pointer and keyboard grab acquisition/release.
- [ ] Verify Escape and outside-click dismissal.
- [ ] Verify managed utility-window fallback.
- [ ] Verify popup does not steal or strand focus.
- [ ] Verify no resource/grab/window leaks after repeated cycles.
- [ ] Verify behavior with and without a compositor.

## Phase 5 — Automated integration and regression

- [ ] Ensure smoke test prints full diagnostics on every failure.
- [ ] Pass Rust format, tests, Clippy and debug/release builds.
- [ ] Pass shell/static checks and existing Xvfb/Xephyr regressions.
- [ ] Pass Qt C++ build and qmllint without warnings.
- [ ] Pass Qt Quick Xvfb smoke on software rendering.
- [ ] Exercise OpenGL path where supported and report skips explicitly.
- [ ] Confirm tests do not alter host desktop configuration.

## Phase 6 — Physical GT 740 acceptance

- [ ] Test on GT 740 (GK107 / 10de:0fc8) with NVIDIA 470.256.02.
- [ ] Record CachyOS, kernel, Qt, QPA and renderer versions.
- [ ] Verify application startup and sustained stability.
- [ ] Verify panel, popup, focus and workspace behavior.
- [ ] Verify compositor interaction and monitor behavior.
- [ ] Compare OpenGL and Qt software rendering on target hardware.
- [ ] Measure idle CPU/RAM, startup time, frame pacing and interaction latency.
- [ ] Document failures and limitations.

## Phase 7 — Production-readiness decision

- [ ] Review all automated and physical test evidence.
- [ ] Reassess architecture only if evidence warrants it.
- [ ] Audit dependencies, security boundaries, failure recovery and maintainability.
- [ ] Document final architecture decision and remaining limitations.
- [ ] Obtain explicit approval before merging to `development` or `main`.

## CI evidence log

| Run / commit | Result | Evidence |
|---|---|---|
| CI #955 / `56fe91b` | **Failed** | Rust job passed; Qt C++ host built; qmllint exited 0 with warnings; Qt Quick Xvfb smoke timed out waiting for startup log. [Run](https://github.com/manivelx/MRX-Desktop/actions/runs/46578338351) |

## Session update log

| Date | Update |
|---|---|
| 2026-12-01 | Created durable development plan and live checklist. Recorded current Phase 1 blocker and CI #955 evidence. |
