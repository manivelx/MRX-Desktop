# MRX X11 compositor architecture

## Production path: compositor integrated into mrx-wm

`crates/mrx-wm/src/compositor.rs` is the production compositor path used by the MRX X11 session. `mrx-wm` starts it by default during WM initialization. It can be disabled for test sessions with `MRX_COMPOSITOR=off` or `MRX_COMPOSITOR=none`; it is not an opt-in backend in normal session startup.

The compositor has its own X11 connection and owns the screen-specific `_NET_WM_CM_Sn` selection, manual root-subwindow redirection, Composite Overlay Window, XRender pictures, named pixmaps and damage resources. It verifies selection ownership before redirecting. The overlay input shape is emptied for pointer passthrough. It supports damage-driven redraw, cached blur/shadow/corner resources, animation transitions and Present-aware pacing with a timer fallback. The WM continues managing windows without effects if compositor startup fails or the compositor exits.

The settings backend defaults to `mrx`. The legacy `picom` value is still accepted by settings validation for compatibility but is not a request to start Picom; both values use the built-in MRX compositor. The session does not start a separate Picom process or rewrite the user's Picom configuration.

Automated validation includes `tests/wm-compositor-slide.sh` and the relevant Xvfb integration coverage. These tests establish virtual X-server behavior, not physical GPU acceleration. Hardware acceptance on CachyOS with the GT 740/NVIDIA 470xx driver is still pending.

## Separate prototype: mrx-compositor

`crates/mrx-compositor` builds an independent standalone XRender compositor process. It is retained as a prototype/diagnostic implementation and is not started by `session/mrx-session`. Its historical Xvfb smoke test validated selection ownership, manual redirection, overlay rendering and pointer passthrough. That result is not evidence of hardware acceptance and does not make this binary the production session path.

Do not launch the standalone binary alongside the integrated `mrx-wm` compositor, Picom or any other compositor on the same X screen. Do not delete or consolidate this prototype until its remaining unique behavior and tests have been compared against the integrated implementation.

## Ownership and failure invariants

- Exactly one compositor may own `_NET_WM_CM_Sn` for a given X screen.
- The integrated compositor verifies selection ownership before requesting manual subwindow redirection.
- The compositor overlay has an empty XFixes input shape so pointer events pass through.
- The WM and compositor have separate X11 connections; compositor connection teardown lets the X server release compositor-owned redirection and overlay resources.
- A compositor failure must not terminate WM window management. The session can continue without shadows, blur, rounded corners and animations.
- The session must not mutate SDDM, the user's Picom configuration, lock-screen setup or unrelated desktop configuration.

## Remaining validation

- Add lifecycle stress coverage for rapid map/unmap/configure/destroy, pixmap recapture, blur-cache eviction and Present timeout/fallback.
- Verify alpha visuals, translucent surfaces, stacking and clipping under representative real applications.
- Measure startup, idle/active CPU, memory, damage area and frame-time distributions.
- Validate actual renderer/version, acceleration, sustained stability, output hotplug and fallback on physical GT 740/NVIDIA 470xx hardware.
- Keep Xvfb/Xephyr results explicitly separate from physical hardware results.
