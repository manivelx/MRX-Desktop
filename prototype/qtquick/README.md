# MRX Qt Quick hardware prototype

This is a disposable, non-installed prototype. It does not replace Quickshell, change the user's session, start the MRX WM, or modify compositor/SDDM/boot settings.

## Purpose

Validate Qt 6 Quick + QML on the actual GT 740 / NVIDIA 470 / CachyOS X11 stack before committing the production shell to Qt. It creates one panel window per monitor reported by MRX IPC v3 plus one shared reusable popup, using a shared QML engine. Each panel receives its monitor identity and geometry, renders that monitor's workspace list, and sends monitor-scoped workspace-switch requests. QML is packaged as a compiled `MRX.Probe` module. It detects the per-screen `_NET_WM_CM_Sn` selection at startup, uses opaque surfaces when no compositor is present, and supports both the OpenGL RHI backend and Qt Quick's built-in software renderer while recording the selected API, actual GL renderer and per-window frame swaps.

The X11 adapter borrows Qt's native XCB connection for EWMH atom discovery, compositor-selection lookup and panel property writes on the GUI thread. It never disconnects Qt's connection or consumes Qt-owned events. Qt documents `QNativeInterface::QX11Application` as a native interface but explicitly provides no source/binary compatibility guarantee for native interfaces, so this adapter must be revalidated on each supported Qt upgrade. Each monitor panel is created, receives its monitor-local dock/partial-strut/desktop/state properties, and is mapped in that order on the same connection; the host never reads events from Qt's connection.

The panel uses the XFixes 2.0 ShapeInput region on Qt's borrowed XCB connection. QML workspace and system-control MouseAreas define the interactive input rectangles; the region is refreshed after IPC snapshots, while the visible panel surface remains drawn across its full width. Without the runtime XFixes extension, the prototype logs a warning and retains the default full-window input behavior.

## Build on CachyOS

Install build dependencies using the system package manager after reviewing the package list:

```bash
sudo pacman -S --needed base-devel cmake ninja qt6-base qt6-declarative xcb-util libxcb
```

Build:

```bash
cmake -S prototype/qtquick -B build/qtquick-probe -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build/qtquick-probe

# The CI build also runs qmllint on both QML files.
```

Run only inside an X11 test session. Prefer Xephyr or another disposable X server first; physical GPU validation must run in a dedicated/disposable X11 session with both the MRX compositor enabled and disabled in separate runs. Do not start this on the daily desktop session until the surface-role behavior is understood.

```bash
./build/qtquick-probe/mrx-qtquick-probe --render-loop=auto --popup-mode=popup
./build/qtquick-probe/mrx-qtquick-probe --render-loop=basic --popup-mode=popup
./build/qtquick-probe/mrx-qtquick-probe --render-loop=threaded --popup-mode=popup

# Explicit software-rendering fallback (same QML and IPC client):
./build/qtquick-probe/mrx-qtquick-probe --graphics-api=software --render-loop=basic --popup-mode=utility
```

The default `--graphics-api=opengl` mode sets `QSG_RHI_BACKEND=opengl` and does not force a specific OpenGL version. `--graphics-api=software` selects `QSGRendererInterface::Software` and removes the OpenGL backend override. The host reports the selected API; the OpenGL path also reports GL vendor, renderer, version and maximum texture size. Visible frame swaps are recorded for both paths. The prototype QML intentionally avoids shader effects and continuous idle animations. A renderer such as llvmpipe/softpipe/swrast is software rendering and fails the GPU acceleration gate. The CI workflow runs `qmllint` and an Xvfb integration smoke test. The smoke creates two RandR logical monitors and verifies two independent Qt panel windows, their monitor-local `_NET_WM_STRUT_PARTIAL` x-ranges, root workarea, panel focus/state properties, blank-area click-through, monitor-scoped workspace switching, shared popup transient-parent/grab/dismissal/reuse, a 1,000-cycle open/close stress test that checks stable popup XID, window count, X input focus and RSS growth, monitor removal while the popup is open, dismissal/removal of the owning panel, and monitor re-addition with panel/popup recovery. It also verifies the no-compositor opaque-pixel fallback and IPC restart/resubscription. CI #1070 passed both Rust and Arch jobs, including the 1,000-cycle popup stress, two-monitor hotplug/popup Qt Quick smoke, zero-warning QML lint, Xvfb/Xephyr/Quickshell integration, release and package checks. CI uses Mesa/llvmpipe or Qt software rendering; these checks validate host/WM protocol behavior only and do not prove GT 740 acceleration or proprietary NVIDIA-driver compatibility.

## Evidence collection

Run the collector in another terminal while the probe is running:

```bash
bash scripts/collect-qtquick-evidence.sh --duration 60 --label idle

# Interact with the prototype, then run again:
bash scripts/collect-qtquick-evidence.sh --duration 60 --label active

# For the stability test:
bash scripts/collect-qtquick-evidence.sh --duration 3600 --label longrun
```

It writes under `~/Downloads/mrx-qtquick-evidence-<timestamp>/`, never under `/root`. It captures driver/kernel/X11/Qt versions, GLX renderer, NVIDIA state, Qt packages and running probe process memory. Review the report for secrets before sharing it.

## Required physical tests

- Run all three render-loop modes separately.
- Confirm GL_VENDOR is NVIDIA Corporation and GL_RENDERER identifies the GT 740/Kepler hardware, not a software renderer.
- Verify the Qt scene graph log says OpenGL and no unexpected Vulkan/Wayland backend is selected when testing the accelerated path.
- Observe panel and popup with the actual MRX compositor enabled and disabled: alpha/opaque fallback, rounded clipping, shadows, flicker and tearing.
- Verify both monitor-local panels, independent workareas, popup transient relationship to the invoking monitor panel, location, focus, keyboard input, Escape and outside-click behavior under the MRX WM.
- Add/remove a monitor while its panel and popup are active; confirm panel creation/removal, popup dismissal and clean re-registration after the monitor returns.
- Record idle and active PSS/RSS, CPU, GPU utilization and frame pacing.
- Run at least 60 minutes, repeatedly opening/closing the popup.
- Repeat with the compositor disabled only in the disposable test session to separate Qt surface behavior from compositor effects.

Xvfb/Xephyr tests can validate basic host startup and X11 protocol calls but cannot prove physical NVIDIA acceleration, real compositing or frame pacing.

## Important limitations

The prototype now creates one Qt panel per monitor in the MRX IPC snapshot and publishes monitor-local `_NET_WM_STRUT_PARTIAL` ranges; CI verifies two logical monitors and their independent panel windows. CI now verifies RandR logical-monitor removal while its popup is open, panel removal, and monitor re-addition with popup recovery. Repeating popup lifecycle tests with the MRX compositor remains blocked until that compositor is available. Physical multi-output hotplug, mixed vertical origins/negative monitor coordinates, and GT 740/NVIDIA 470 acceptance remain unverified. This is still prototype code, not the production panel manager. The IPC client uses `QLocalSocket` on the GUI event loop, newline-delimited protocol-v3 JSON, request correlation, a 64 KiB frame bound and exponential reconnect backoff; it does not block the UI while waiting for the WM. The panel and popup receive the same client as an explicit required root property, rather than relying on implicit QML context properties. The default `popup` mode uses a Qt override-redirect popup and MRX-owned pointer/keyboard grabs, Escape handling and outside-click dismissal. If either grab fails, the popup closes and reports the failure; rerun with `--popup-mode=utility` to test the managed utility fallback, which dismisses on focus loss. Neither mode is accepted as production-ready until tested with the real MRX WM and compositor. No application-window capture, compositor selection, WM policy or session installation is included.
