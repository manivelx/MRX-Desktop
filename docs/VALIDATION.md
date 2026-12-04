# Validation record

## Latest successful main validation

PASS — GitHub Actions [run #827](https://github.com/manivelx/MRX-Desktop/actions/runs/44924513931) passed both Ubuntu and Arch Linux jobs on main commit `075465c53bd1b143f1c3711d783bba6111f9f6ef` on 2026-11-21.

| Check | Result |
|---|---|
| `cargo fmt --all -- --check` | PASS |
| `cargo test --workspace` | PASS |
| `cargo clippy --workspace --all-targets -- -D warnings` | PASS |
| `cargo build --workspace` | PASS |
| `bash ./tests/static-check.sh` | PASS |
| `bash ./tests/installer-sandbox.sh` | PASS |
| `bash ./tests/xvfb-server-check.sh` | PASS |
| `bash ./tests/xvfb-smoke.sh` | PASS |
| `bash ./tests/xephyr-smoke.sh` | PASS |
| `bash ./tests/quickshell-smoke.sh` (Arch) | PASS |
| `cargo build --release --workspace` | PASS |
| `bash ./tests/package-release.sh` | PASS |

The Arch Quickshell smoke test installed MRX into a temporary HOME, launched the session under Xvfb and private D-Bus, verified MRX IPC health and Quickshell within the session's descendant process tree, then stopped that process tree before removing temporary files. This is a real configuration-startup/IPC test, not a visual or physical-hardware test.

Run #800 on merge commit `d336326` initially exposed a cleanup race after the Quickshell startup/IPC assertions had passed. The process-tree-scoped cleanup and liveness checks were verified by green main run #824 and revalidated by run #827.


## Quickshell MRX X11 action validation

PASS — GitHub Actions [PR #20 run](https://github.com/manivelx/MRX-Desktop/actions/runs/44914024803) passed on branch commit `73cff5cdd7435f16c7781a106f84bbb2c4ee0a06`.

The run passed formatting, workspace tests, Clippy, build, static shell/QML checks, the mocked MRX shell backend test, installer sandbox and both Xvfb/Xephyr integration suites.

The mocked helper test verifies:
- MRX, BSPWM, Niri and Hyprland session detection.
- MRX monitor names, focused monitor and monitor geometry through `mrxctl snapshot`.
- X11 root geometry via xdotool.
- X11 session classification without invoking `hyprctl`.

The shell scripts now use the MRX/X11 path for static wallpaper placement and screen recording. Video wallpapers are explicitly unsupported in the current X11 backend. This does not replace a live Quickshell test: visual rendering, interactive controls, actual recording, wallpaper application and full session stability remain to be tested on CachyOS-LTS.

## XComposite and XDamage prototype branch validation

PASS — GitHub Actions [PR #19 run](https://github.com/manivelx/MRX-Desktop/actions/runs/44912799891) passed on branch commit \`b63a00f4ed1e4c9558922dca809ec3bf845438f8\` on 2026-11-21.

The run passed formatting, workspace tests, Clippy with warnings denied, debug build, static checks, installer sandbox, Xvfb server probe, Xvfb integration smoke and the complete nested Xephyr integration smoke.

The standalone \`mrx-graphics-probe\` produced these results on both Xvfb and nested Xephyr:

- XComposite 0.4 successfully redirected one disposable test window and named a 64×64 off-screen pixmap.
- XDamage 1.1 delivered a non-empty damage event after a deterministic window update.
- The probe released the Damage object, named pixmap, redirection and temporary window.

This verifies the protocol path only. The production WM does not redirect managed client windows, and the test does not validate GLX, GPU acceleration, frame pacing or a user-visible compositor.

## Nested Xephyr and dock geometry validation

PASS — GitHub Actions [PR #18 run](https://github.com/manivelx/MRX-Desktop/actions/runs/44912263933) passed on branch commit \`f908e9bd9eb66448340f1b6bc643aa073cbeba55\`.

The run passed formatting, workspace tests, Clippy with warnings denied, debug build, static checks, installer sandbox, Xvfb server probe, the compiled-WM Xvfb smoke suite and the complete compiled-WM smoke suite inside nested Xephyr.

The suite exercises simultaneous top/vertical dock struts, same-edge maximum reservations and workarea restoration after dock removal. Mixed-resolution monitor strut intersection is covered by Rust unit tests. Xephyr also exposed and verified a fix for RandR servers that report an automatic root/output monitor alongside explicit RandR 1.5 monitor objects.

## Reproducible release archive validation

PASS — GitHub Actions [PR #25 run #627](https://github.com/manivelx/MRX-Desktop/actions/runs/44918737282) passed both Ubuntu and Arch Linux jobs on the release-packaging PR head `6a5bbc9f602335573d55487bb6e00d6f39173baf`.

Both jobs built the optimized workspace and ran the release archive test. The test verified archive contents, SHA-256 checksum validation and byte-for-byte reproducibility across two package builds. The tag-triggered GitHub Release publication workflow is configured but has not been triggered; no public release has been created.

## Startup diagnostics validation

PASS — GitHub Actions [PR #26 run #658](https://github.com/manivelx/MRX-Desktop/actions/runs/44919566237) passed both Ubuntu and Arch Linux jobs. The mocked diagnostic tests verified IPC health reporting, monitor/workspace summaries, window-title redaction, mode-0600 output, unavailable-IPC handling and automatic report generation when the session launcher cannot find `mrx-wm`.

## XRender capture-probe validation

PASS — GitHub Actions [PR #27 run #672](https://github.com/manivelx/MRX-Desktop/actions/runs/44920294014) passed both Ubuntu and Arch Linux jobs on the graphics-probe PR head. The Xvfb and nested Xephyr smoke tests verified XComposite named-pixmap capture, XDamage notification delivery, off-screen XRender composition and non-empty destination pixel readback.

This is not a production compositor test: no compositor-manager selection is acquired, managed clients are not redirected, and the Composite overlay is not presented to the desktop.

## Installer rollback and backup restoration

PASS — GitHub Actions [PR #30 run #726](https://github.com/manivelx/MRX-Desktop/actions/runs/44921214407) passed both Ubuntu and Arch Linux jobs on the final PR head. The installer sandbox verified install/reinstall, restoration of pre-existing `mrx-wm`, `mrx-diagnose`, session desktop and Quickshell config backups, and preservation of user-editable MRX settings and Picom configuration after uninstall.

This is isolated user-space testing; disposable Arch/CachyOS-LTS VM rollback and SDDM coexistence remain release gates.

## Extracted release install/uninstall validation

PASS — GitHub Actions [PR #32 run #759](https://github.com/manivelx/MRX-Desktop/actions/runs/44921817724) passed both Ubuntu and Arch Linux jobs. The release test extracted the generated archive, installed it into an isolated HOME/XDG environment, verified binaries/config/session files, ran uninstall and confirmed that pre-existing files were restored and user settings preserved.

## Integration coverage

- IPC startup, health, subscriptions, structured operation results and orderly shutdown.
- WM supervisor crash recovery and clean restart behavior.
- Virtual RandR monitor objects, monitor-local workspaces and monitor geometry refresh.
- EWMH desktop metadata, maximize/restore, minimize/restore, ABOVE/BELOW stacking and dock workareas.
- ICCCM urgency, pre-existing clients, transient/modal dialogs, focus redirection and client lifecycle.
- Settings persistence, undo/reset and named profile import/export.
- Isolated XComposite named-pixmap capture and XDamage event delivery.

## Validation environment

- GitHub-hosted Ubuntu runner.
- Xvfb at 1920x1080x24.
- Nested Xephyr at 1920x1080, backed by a separate host Xvfb display.
- X11 test clients, xwininfo and RandR utilities.
- Rust stable with rustfmt and Clippy.
- X11 development libraries, Xvfb and Xephyr installed by CI.

## Not implemented / not validated by CI

- Complete visual/interactive Quickshell/QML session; current CI proves configuration startup and IPC connectivity only.
- Real physical multi-monitor hotplug, reconnect, EDID, mixed DPI or mixed resolutions.
- Physical overlapping/multiple dock geometry and mixed-DPI behavior on actual Xorg sessions.
- NVIDIA 470 / GeForce GT 740 proprietary driver, real GLX acceleration or animation frame pacing.
- Production managed-client XComposite capture lifecycle, XDamage-driven redraw, renderer recovery and workspace animation performance.
- Suspend/resume, power management and long-running session stability.
- Install/upgrade/removal in a disposable Arch/CachyOS VM; current installer test is a temporary-home sandbox.

## Arch Linux native-container validation

PR #21 adds a dedicated `archlinux:latest` container job alongside Ubuntu. Both jobs are configured to run formatting, workspace tests, Clippy, debug and release builds, static checks, shell helper tests, installer sandbox and Xvfb/Xephyr integration. The Arch job installs its X11/Xephyr dependencies with pacman. This improves distro parity but is not a booted Arch/CachyOS VM test; it does not validate SDDM, logind, kernel modules, NVIDIA drivers or a full desktop session. The merged main baseline is now green on both Ubuntu and Arch in run #824. This remains a native Arch container test, not a booted Arch/CachyOS VM test; it does not validate SDDM, logind, kernel modules, NVIDIA drivers or a full physical desktop session.

## Local reproduction

On an Arch/CachyOS development machine with Rust, Quickshell and X11 test dependencies installed:

\`\`\`bash
./check-deps.sh
cargo fmt --all -- --check
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cargo build --workspace
bash ./tests/static-check.sh
bash ./tests/mrx-shell-backend.sh
bash ./tests/installer-sandbox.sh
bash ./tests/xvfb-server-check.sh
bash ./tests/xvfb-smoke.sh
bash ./tests/xephyr-smoke.sh
cargo build --release --workspace
\`\`\`

Or run the complete sequence with \`./build.sh\`. Use a disposable VM or nested X server for manual session tests. Keep the current desktop session and recovery path untouched.

## Interpretation

The main commit and prototype branches named above passed their recorded automated workflows. This does not establish physical hardware compatibility or full-session runtime behavior. MRX remains experimental until Quickshell, physical display paths, graphics fallback/recovery and Arch/CachyOS VM installation/rollback have been validated.


## Independent MRX X11 compositor baseline

The new mrx-compositor is an independent process, separate from the WM and Qt/QML host. It claims _NET_WM_CM_Sn, refuses conflicting ownership, manually redirects root subwindows, captures named pixmaps, tracks XDamage and composites the root background plus managed windows bottom-to-top with XRender. It is not auto-started and must not be run alongside Picom.

The initial XRender backend is a correctness baseline. GLX acceleration, partial damage repaint, vblank/frame pacing, opacity/effects and physical GT 740/NVIDIA 470 acceptance remain pending. See COMPOSITOR-ARCHITECTURE.md and the compositor Xvfb smoke test.


## Independent MRX X11 compositor XRender baseline — CI #1247

PASS — GitHub Actions [run #1247](https://github.com/manivelx/MRX-Desktop/actions/runs/47283196218), run ID `47283196218`, passed both Arch Linux and Rust jobs on commit `db96c892eb3763c70309e3d1630bb74f398b8f5f`.

The independent `mrx-compositor` process now has an XRender output baseline and an isolated Xvfb acceptance test. The smoke test verifies:

- Exclusive `_NET_WM_CM_Sn` selection ownership and rejection of a second compositor.
- Root-background output and a mapped client's pixels on the Composite Overlay Window.
- XDamage-driven client redraw after changing the client from white to red.
- Pointer passthrough to the actual client window.
- Client destruction revealing the root desktop.
- Compositor stop/restart and reacquisition of the selection.

A real CI failure exposed that the Composite Overlay Window's default input shape was not reliably transparent. The compositor now uses XFixes to assign an empty `ShapeInput` region; the test confirms the client XID is returned as the pointer child after warping into the client.

Both jobs passed the compositor smoke, formatting, workspace tests, Clippy, debug/release builds, and the remaining configured integration and packaging checks. The earlier run #1246 correctly failed because the pointer was intercepted; it is retained as diagnostic history, not counted as acceptance.

**Acceptance boundary:** this is Xvfb/llvmpipe software-rendering evidence. It does not validate GLX acceleration, frame pacing, partial-damage repaint, visual effects, translucent/ARGB client edge cases, renderer recovery, physical CachyOS Xorg behavior or the GT 740/NVIDIA 470.256.02 target. The compositor is not auto-started and must not run alongside Picom. See [COMPOSITOR-ARCHITECTURE.md](COMPOSITOR-ARCHITECTURE.md).
