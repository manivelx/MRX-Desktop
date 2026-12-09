# MRX X11 compositor architecture

## Status

The repository contains an independent mrx-compositor process with an initial XRender composition backend. Its rendering/lifecycle Xvfb smoke passed both Arch and Rust jobs in [CI #1247](https://github.com/manivelx/MRX-Desktop/actions/runs/47283196218) on commit `db96c892eb3763c70309e3d1630bb74f398b8f5f`. This is a functioning software-server baseline, not a production-complete or hardware-accepted compositor.

## Built-in compositor in mrx-wm

Since alpha.12 the WM can run an XRender compositor in-process (`crates/mrx-wm/src/compositor.rs`), selected with `compositor.backend = "mrx"`. It is separate from the standalone `mrx-compositor` below and is off by default. Verified on Xvfb only (`tests/wm-compositor-slide.sh`); hardware acceptance on the GT 740 / NVIDIA 470 is pending. Details are in the README.

## Ownership and conflict safety

- The compositor claims the screen-specific _NET_WM_CM_Sn selection and verifies ownership before redirecting any root subwindows.
- It sends the ICCCM MANAGER announcement.
- It refuses to start if another compositor already owns the selection.
- It requests XComposite manual subwindow redirection only after ownership succeeds.
- The Composite Overlay Window is reserved for final output. Its input shape is explicitly set to an empty XFixes `ShapeInput` region so it cannot intercept pointer events; this behavior is covered by the pointer-child Xvfb assertion. The process does not alter Picom configuration or auto-start from the session.
- When the X connection closes, the X server releases the selection, redirection and overlay reference. An orderly SelectionClear path performs explicit cleanup.

## Capture and composition pipeline

1. Negotiate XComposite, XDamage and XRender.
2. Obtain the screen's Composite Overlay Window and set its XFixes `ShapeInput` region to empty for pointer passthrough.
3. Create XRender pictures for the root drawable and overlay.
4. Enumerate root children in server stacking order.
5. For each viewable InputOutput client, name its redirected window pixmap, create a picture using the window visual's XRender format and attach an XDamage tracker.
6. On map/configure/unmap/destroy/circulate/damage/expose events, update the resource set and/or stacking order.
7. Render the root background first, then composite client pictures bottom-to-top with PictOp::OVER.
8. Flush the completed frame to the overlay.

The initial renderer redraws the complete screen after relevant events. This is deliberately simple and correctness-oriented; damage-region partial repaint, GLX texture-from-pixmap, vblank/presentation scheduling and effects are follow-up work.

## Lifecycle and failure handling

- Map: capture the newly viewable client.
- Configure: release the old picture/damage/pixmap resources and capture the resized client.
- Unmap/destroy: destroy damage tracking and release picture/pixmap resources.
- Damage: subtract the accumulated damage and schedule a composition pass.
- Stacking: refresh from the root's authoritative child order.
- SelectionClear: stop composing and release resources.
- Connection loss or process termination: rely on X server client teardown to release server-owned resources and undo manual redirection; the server-owned overlay and its input shape are released with the client connection.

Race conditions with windows being destroyed during enumeration are treated as normal lifecycle races; such windows are skipped rather than crashing the compositor.

## Rendering backend roadmap

- Implemented and CI-validated baseline: XRender composition of named pixmaps onto the Composite Overlay Window, with explicit empty input shape and pointer passthrough.
- Next: visual/pixel tests for map/unmap/destroy/resize, alpha visuals, translucent client surfaces, stacking and clipping.
- Next: GLX renderer using the target NVIDIA 470-compatible GLX path, with a tested XRender fallback.
- Later: damage-region partial repaint, frame pacing/presentation, opacity, shadows, blur, shape support and effect capability negotiation.
- Hardware gate: real CachyOS Xorg testing on the GT 740/NVIDIA 470 target, including renderer/version, sustained stability, frame times, CPU and memory.

## Safety and deployment

Do not run mrx-compositor alongside Picom or another compositor. The installer makes the binary available but does not start it. Do not enable it in the session autostart until GLX/hardware acceptance, compositor recovery and integration tests pass. The user's Picom configuration and current desktop session remain untouched.
