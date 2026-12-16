# MRX UI design system

**Status:** Initial implementation contract  
**Reference:** Nought / Nothing OS visual language  
**Scope:** MRX-owned Qt Quick/QML shell; Rust remains authoritative for desktop state and actions.

## 1. Design intent

MRX should feel calm, precise, tactile and fast. Use Nothing-inspired visual cues without copying Nought source code or assets: high-contrast monochrome surfaces, disciplined typography, compact information density, rounded geometry, subtle borders, purposeful red accents and motion that communicates state.

The UI must remain legible and usable without transparency, blur or animation. Effects are progressive enhancement, never prerequisites for layout or interaction.

## 2. Core visual tokens

The first implementation uses a dark theme. Keep tokens centralized in one QML singleton; components must not invent local near-duplicate colors, radii or spacing values.

| Token family | Initial values | Rule |
|---|---|---|
| Base background | #0B0D11 | Desktop/background surfaces |
| Panel surface | #111318 | Opaque fallback and base surface |
| Elevated surface | #191C23 | Cards, popup and control tiles |
| Interactive surface | #242832 | Hoverable/pressed controls |
| Primary text | #F4F4F5 | Main labels |
| Secondary text | #B8BAC4 | Supporting information |
| Muted text | #858995 | Hints and metadata |
| Accent | #E5484D | Focus/important actions; use sparingly |
| Positive | #69B785 | Healthy/connected state |
| Warning | #E5B85C | Caution/disconnected fallback |
| Border | white at 12% alpha | Surface separation, not decoration |
| Radius scale | 8, 12, 16, 22, 28 px | Use named sizes consistently |
| Spacing scale | 4, 8, 12, 16, 20, 24, 32 px | Use a 4 px rhythm |

These are initial authored tokens, not immutable branding. Change them centrally after visual review.

## 3. Typography

- Use a readable sans-serif system font as the fallback; do not require a custom font to start the shell.
- Use a compact type scale: 11/12 px metadata, 13/14 px controls/body, 16 px section titles, 20/24 px primary headings.
- Reserve semibold/bold for hierarchy and active state; do not use weight as the only state indicator.
- Keep labels short; use consistent line heights and avoid clipping at fractional scaling.
- Custom fonts and Nothing-inspired dot-matrix treatments are optional accents, never the only readable font.

## 4. Geometry and surfaces

- Panels, cards and popups use the shared radius and spacing tokens.
- Rounded corners must be real clipping boundaries. Child content, hover fills, icons and shadows must not paint outside the rounded shape.
- Surface backgrounds must be explicit. Never rely on an uninitialized transparent clear color or an implicit platform default.
- The opaque fallback must use the same shape, radius, border, spacing and hierarchy as the translucent surface.
- Avoid full-window opaque rectangles behind rounded cards when the window itself is intended to be transparent.
- Keep panel dimensions responsive to monitor geometry and scale; do not hard-code screen-wide control positions.
- Use a single source of truth for elevation and border treatment.

## 5. Transparency, shadows and compositor contract

- Alpha surfaces require a verified X11 ARGB visual and a functioning compositing manager. QML alpha alone does not create desktop transparency.
- Verify alpha channel ordering/premultiplication, window clear color, surface format and compositor behavior as one end-to-end path.
- The UI host owns only its own panel/popup drawing. The independent MRX compositor owns shadows, blur behind windows and application-window composition.
- Do not fake blur with opaque black rectangles or expensive full-screen QML layers.
- When no compositor is present, use a deliberately opaque but correctly rounded surface.
- A black square, rectangular corner, halo, flicker or stale transparent region is a defect and requires a regression test.

## 6. Motion and interaction

- Motion should clarify state transitions, not run continuously for decoration.
- Use short, consistent transitions: roughly 100–160 ms for hover/press feedback, 160–220 ms for small panel changes and 200–280 ms for major popup transitions. Tune after visual review.
- Prefer opacity and small positional changes; avoid large blur, shader and full-screen transform effects on the initial target GPU.
- Stop animations when a surface is hidden; do not animate idle desktop widgets without a user-visible reason.
- Every control needs hover, pressed, focused, disabled and busy/error states where applicable.
- Keyboard navigation, Escape dismissal, focus restoration and outside-click behavior are required for overlays.
- A grab failure must enter the tested managed utility fallback; never leave an invisible grab or stuck popup.

## 7. Component contract

Build reusable QML components around these primitives:

1. MRXTheme — singleton tokens and motion constants.
2. MRXSurface — opaque/translucent surface, border, radius and clipping policy.
3. MRXButton — consistent pointer, keyboard, focus and disabled behavior.
4. MRXIcon — one icon sizing/alignment contract and fallback.
5. MRXSectionHeader and MRXMetric — hierarchy and compact system information.
6. MRXPanel — monitor-local panel composition.
7. MRXPopupSurface — reusable popup content surface; native popup lifecycle remains owned by the C++ host.

Components must not access X11 directly or bypass IPC. Desktop actions are exposed by the Rust core through IPC v3.

## 8. Accessibility and scaling

- Maintain readable contrast and do not encode status by color alone.
- Preserve keyboard focus visibility and predictable tab order.
- Respect text scaling and monitor scale factors without clipping.
- Keep hit targets comfortably usable; decorative density must not shrink controls below their interaction target.
- Respect reduced-motion preference when it can be obtained reliably.
- Support mixed monitor geometries and negative origins in the layout model.

## 9. Visual regression matrix

Every major component must be checked in these states:

- Compositor present: translucent surface, alpha edges, rounded corners, shadows.
- Compositor absent: opaque fallback with identical geometry and no black square corners.
- Popup: centered/anchored placement, all monitor edges, transient parent, focus, Escape and outside click.
- Scaling: 100%, 125%, 150% and mixed-monitor scaling where supported.
- Geometry: single monitor, two monitors, negative origin and monitor removal/re-addition.
- Interaction: idle, hover, pressed, focused, disabled, busy and error.
- Failure: compositor disappears, IPC disconnects/reconnects, grab fails and a monitor disappears while a popup is open.

Capture deterministic screenshots where the X server and renderer make them reproducible. Pair screenshots with geometry/property/input assertions; screenshots alone are not acceptance.

## 10. Performance rules

- One shared QML engine and reusable native surfaces.
- Lazy creation of pages, widgets and expensive models.
- No synchronous IPC or blocking I/O on the GUI thread.
- No busy polling, repeated shell command spawning or unbounded timers.
- Bound image/texture caches and release hidden/unused resources.
- Avoid perpetual animations and shader-heavy effects on the GT 740 target.
- Prefer model updates and targeted property changes over rebuilding entire component trees.
- Keep animation and visual effects capability-aware and easy to disable.
- Record performance later under a defined workload; do not defer implementation waiting for a benchmark.

## 11. Licensing and provenance

Nought and end-4 are references, not blanket permission to copy. Track every imported code file, QML component, icon and image with its source and licence. Prefer original MRX implementations and assets. Preserve required attribution and licence notices for any approved reuse. Do not silently mix incompatible licences.

## 12. Initial implementation order

1. Centralize the current prototype's palette, spacing, radii and type scale in MRXTheme.
2. Refactor panel and popup to consume those tokens without changing behavior.
3. Add shared surface/button/icon primitives and tests.
4. Rebuild the panel and system centre with the new design language.
5. Add launcher and notification centre.
6. Add widgets/Glyph-style modules and system integrations in isolated slices.
7. Add visual regression coverage for alpha, clipping, corner artifacts and popup geometry.
