# MRX Qt Quick hardware prototype

This is a disposable, non-installed prototype. It does not replace Quickshell, change the user's session, start the MRX WM, or modify compositor/SDDM/boot settings.

## Purpose

Validate Qt 6 Quick + QML on the actual GT 740 / NVIDIA 470 / CachyOS X11 stack before committing the production shell to Qt. It creates one panel-like window and one popup using a shared QML engine, packages QML as a compiled `MRX.Probe` module, subscribes asynchronously to MRX IPC v3, exposes monitor-local workspaces and sends workspace-switch requests. It detects the per-screen `_NET_WM_CM_Sn` selection at startup, uses opaque surfaces when no compositor is present, and supports both the OpenGL RHI backend and Qt Quick's built-in software renderer while recording the selected API, actual GL renderer and per-window frame swaps.

The X11 adapter borrows Qt's native XCB connection for EWMH atom discovery, compositor-selection lookup and panel property writes on the GUI thread. It never disconnects Qt's connection or consumes Qt-owned events. Qt documents `QNativeInterface::QX11Application` as a native interface but explicitly provides no source/binary compatibility guarantee for native interfaces, so this adapter must be revalidated on each supported Qt upgrade. The panel is created, receives its initial dock/strut/desktop/state properties, and is mapped in that order on the same connection; the host never reads events from Qt's connection.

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

The default `--graphics-api=opengl` mode sets `QSG_RHI_BACKEND=opengl` and does not force a specific OpenGL version. `--graphics-api=software` selects `QSGRendererInterface::Software` and removes the OpenGL backend override. The host reports the selected API; the OpenGL path also reports GL vendor, renderer, version and maximum texture size. Visible frame swaps are recorded for both paths. The prototype QML intentionally avoids shader effects and continuous idle animations. A renderer such as llvmpipe/softpipe/swrast is software rendering and fails the GPU acceleration gate. The CI workflow is configured to run `qmllint` and an Xvfb integration smoke test using both OpenGL with Mesa/llvmpipe and Qt Quick's built-in software graphics API. The integration test starts the Rust WM with an isolated runtime/config directory, checks the panel dock role, struts, workarea, focus and sticky/all-desktop/skip-taskbar/skip-pager EWMH state, verifies blank-area click-through to an underlying X11 input probe while workspace controls remain interactive, and verifies the IPC subscription, changes workspace through the QML control, exercises popup opening, panel transient-parent publication, exclusion from the WM-managed stacking list, no-compositor opaque-pixel fallback, Escape/outside-click dismissal and 25 repeated pooled open/close cycles, then tests WM restart/resubscription and a command peer that withholds its response while popup interaction remains responsive before recovery to the real WM. The Xvfb scenario runs without a compositor, verifies that no compositor selection owner is present, and samples the panel background to confirm the opaque `#111318` fallback. CI #1035 passed the Arch Qt build, zero-warning QML lint, and both OpenGL/llvmpipe and Qt software API Xvfb smoke paths; CI #1028, #1029, #1030, #1032, #1035 and #1042 also passed the full workflow. These checks validate host/WM protocol behavior and software rendering only; they do not prove GT 740 acceleration or proprietary NVIDIA-driver compatibility.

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
- Verify popup transient relationship, location, focus, keyboard input, Escape and outside-click behavior under the MRX WM.
- Record idle and active PSS/RSS, CPU, GPU utilization and frame pacing.
- Run at least 60 minutes, repeatedly opening/closing the popup.
- Repeat with the compositor disabled only in the disposable test session to separate Qt surface behavior from compositor effects.

Xvfb/Xephyr tests can validate basic host startup and X11 protocol calls but cannot prove physical NVIDIA acceleration, real compositing or frame pacing.

## Important limitations

The prototype's EWMH panel strut is a simple single-monitor top reservation. It is not the production multi-monitor panel manager. The IPC client uses `QLocalSocket` on the GUI event loop, newline-delimited protocol-v3 JSON, request correlation, a 64 KiB frame bound and exponential reconnect backoff; it does not block the UI while waiting for the WM. The panel and popup receive the same client as an explicit required root property, rather than relying on implicit QML context properties. The default `popup` mode uses a Qt override-redirect popup and MRX-owned pointer/keyboard grabs, Escape handling and outside-click dismissal. If either grab fails, the popup closes and reports the failure; rerun with `--popup-mode=utility` to test the managed utility fallback, which dismisses on focus loss. Neither mode is accepted as production-ready until tested with the real MRX WM and compositor. No application-window capture, compositor selection, WM policy or session installation is included.
