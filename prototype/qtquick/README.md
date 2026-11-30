# MRX Qt Quick hardware prototype

This is a disposable, non-installed prototype. It does not replace Quickshell, change the user's session, start the MRX WM, or modify compositor/SDDM/boot settings.

## Purpose

Validate Qt 6 Quick + QML on the actual GT 740 / NVIDIA 470 / CachyOS X11 stack before committing the production shell to Qt. It creates one panel-like window and one transient popup, requests the OpenGL RHI backend, records the actual GL renderer and reports frame swaps.

## Build on CachyOS

Install build dependencies using the system package manager after reviewing the package list:

```bash
sudo pacman -S --needed base-devel cmake ninja qt6-base qt6-declarative qt6-shadertools xcb-util
```

If the distribution splits QML runtime modules into additional packages, install the Qt Quick and Qt Quick Effects QML modules required by the imports.

Build:

```bash
cmake -S prototype/qtquick -B build/qtquick-probe -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build/qtquick-probe
```

Run only inside an X11 test session. Prefer Xephyr or another disposable X server first; physical GPU validation must run in a dedicated/disposable X11 session with the MRX compositor available. Do not start this on the daily desktop session until the surface-role behavior is understood.

```bash
./build/qtquick-probe/mrx-qtquick-probe --render-loop=auto
./build/qtquick-probe/mrx-qtquick-probe --render-loop=basic
./build/qtquick-probe/mrx-qtquick-probe --render-loop=threaded
```

The host forces `QSG_RHI_BACKEND=opengl`. It reports GL vendor, renderer, version, maximum texture size and visible frame swaps. A renderer such as llvmpipe/softpipe/swrast is software rendering and fails the GPU acceleration gate. CI also runs a separate Xvfb smoke test using software GL; that test only validates QML/host startup and is not evidence of GT 740 acceleration.

## Evidence collection

Run the collector in another terminal while the probe is running:

```bash
bash scripts/collect-qtquick-evidence.sh --duration 60 --label idle\n# Interact with the prototype, then run again:\nbash scripts/collect-qtquick-evidence.sh --duration 60 --label active\n# For the stability test, use --duration 3600 --label longrun
```

It writes under `~/Downloads/mrx-qtquick-evidence-<timestamp>/`, never under `/root`. It captures driver/kernel/X11/Qt versions, GLX renderer, NVIDIA state, Qt packages and running probe process memory. Review the report for secrets before sharing it.

## Required physical tests

- Run all three render-loop modes separately.
- Confirm GL_VENDOR is NVIDIA Corporation and GL_RENDERER identifies the GT 740/Kepler hardware, not a software renderer.
- Verify the Qt scene graph log says OpenGL and no unexpected Vulkan/Wayland backend is selected.
- Observe panel and popup with the actual MRX compositor: alpha, rounded clipping, shadows, flicker and tearing.
- Verify popup transient relationship, location, focus, keyboard input, Escape and outside-click behavior under the MRX WM.
- Record idle and active PSS/RSS, CPU, GPU utilization and frame pacing.
- Run at least 60 minutes, repeatedly opening/closing the popup.
- Repeat with the compositor disabled only in the disposable test session to separate Qt surface behavior from compositor effects.

Xvfb/Xephyr tests can validate basic host startup and X11 protocol calls but cannot prove physical NVIDIA acceleration, real compositing or frame pacing.

## Important limitations

The prototype's EWMH panel strut is a simple single-monitor top reservation. It is not the production multi-monitor panel manager. Popup dismissal and focus policy are deliberately under test. No application-window capture, compositor selection, WM policy or session installation is included.
