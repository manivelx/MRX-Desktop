# Task for the MRX-Desktop window manager: float the MRX Connect phone mirror

Hand this file to the AI agent that edits the MRX-Desktop repository (`crates/mrx-wm/src/main.rs`).
It describes what MRX Connect (v0.5.0 and later) puts on the mirror window and what the window manager
has to do with it. Nothing here needs a change in MRX Connect.

## Why this is needed

MRX Connect starts `scrcpy` to show the phone's screen in its own window. A tiling window manager tiles
that window, stretches it, and leaves empty bands around the phone picture. MRX Connect already asks for a
phone-shaped size (for example 450 x 1000 for a 9:20 phone) and tries to lock it with fixed-size hints,
but the window manager is the only part that can decide to float it and keep that size. A rule in the
window manager is the dependable fix.

## How to recognise the window

MRX Connect makes the mirror window identifiable in three ways. Match any of them:

1. `WM_CLASS` instance or class equals `mrx-mirror` (set through the `SDL_VIDEO_X11_WMCLASS` environment
   variable; some scrcpy/SDL builds ignore it, which is why the others exist).
2. The window title (`_NET_WM_NAME`, falling back to `WM_NAME`) starts with `MRX Mirror - `
   (for example `MRX Mirror - Moto g34 5G`). scrcpy always honours this, so it is the reliable match.
3. Optional: a window whose `WM_NORMAL_HINTS` has minimum size equal to maximum size (a fixed-size window)
   is a dialog-like window and should float. MRX Connect sets this when its "Lock window shape" option
   is on (the default).

## What the window manager must do

1. **Float it.** Do not tile it. It is a normal client window, not a dock or a panel.
2. **Keep the size it asks for.** Use the window's own width and height, taken from the geometry it has at
   map time (MRX Connect creates it with `--window-width` and `--window-height`) or from `WM_NORMAL_HINTS`
   (`PSize` / `USSize`). Do **not** use the 58% x 64% rectangle from `centered_float_rect`; that shape is
   not phone-shaped and brings the empty bands back. Only shrink it, keeping its aspect ratio, if it
   is taller than about 95% of the work area.
3. **Centre it** in the work area (or honour a user-specified position, `USPosition`, if present).
4. **Keep it above tiled windows**, like other floating windows, and let it receive focus normally.
5. **Honour later size requests from the window itself.** When the phone rotates, scrcpy resizes its
   window (portrait to landscape). For a floating mirror window, accept `ConfigureRequest` width and
   height changes and keep the window centred on its old centre. Do not clamp it back to the first size.
   (If "Lock window shape" is on, fixed-size hints deliberately forbid this; the user turns that option
   off when a rule exists.)
6. When the mirror window closes, the tiled windows reflow as for any other floating window.
7. Do not change the behaviour of `mrx-btop` or of the shell's own windows.

## Where to look in the repository

Found with `grep -rniE "maprequest|map_request|wm_class|floating|float" --include=*.rs .`:

- `crates/mrx-wm/src/main.rs` around line 1290: `const FLOATING_CLASSES: &[&str] = &["mrx-btop"];`
  and `fn is_floating_class`. Add `"mrx-mirror"` here.
- Around line 1328 to 1375: `read_wm_class`, `wm_class_floats`, `parse_wm_class`. `wm_class_floats` decides
  floating from the class only. Extend it (or add a sibling `title_floats`) so a title starting with
  `MRX Mirror - ` also floats. Read the title with `get_property` on `_NET_WM_NAME` (type `UTF8_STRING`),
  falling back to `WM_NAME`.
- Around line 2246 to 2360: the map handler that computes `floating` (`dock || ... || wm_class_floats(...)`),
  builds the client, calls `restore_geometry.insert(window, (original, floating))`, and sets the
  geometry of floating windows. This is where the size must come from the window instead of from
  `centered_float_rect` when the window is a mirror window.
- The `ConfigureRequest` handler (search for `ConfigureRequest`): add the rule in point 5.

Suggested shape, adapt names to the real code:

```rust
const FLOATING_CLASSES: &[&str] = &["mrx-btop", "mrx-mirror"];
/// Floating windows that keep the size they ask for instead of the compact centred rectangle.
const KEEP_OWN_SIZE_CLASSES: &[&str] = &["mrx-mirror"];
const KEEP_OWN_SIZE_TITLE_PREFIXES: &[&str] = &["MRX Mirror - "];

fn is_mirror_window(class_parts: &[String], title: &str) -> bool {
    class_parts.iter().any(|c| KEEP_OWN_SIZE_CLASSES.contains(&c.as_str()))
        || KEEP_OWN_SIZE_TITLE_PREFIXES.iter().any(|p| title.starts_with(p))
}
```

When `is_mirror_window` is true: `floating = true`, and the floating rectangle is the window's current
geometry (clamped as in point 2) centred in the work area, not `centered_float_rect(area)`.

## How to check it

Run these on the PC (X11). The stand-in `xeyes` window needs `x11-apps`; `xdotool` and `xwininfo` need
`xdotool` and `x11-utils`.

1. Class match, phone-shaped size:
   `xeyes -name mrx-mirror -geometry 450x1000 &`
   The window must float, be about 450 x 1000, sit centred, and no other window may be resized to fit it.
2. Title match when the class is something else:
   `xeyes -name some-other-class -title "MRX Mirror - Test" -geometry 450x1000 &`
   Same result.
3. Not matching:
   `xeyes -name plain -geometry 450x1000 &`
   It tiles like any normal window.
4. Rotation: with the mirror window from step 1 open, run
   `xdotool search --name "MRX Mirror" windowsize 1000 450`
   The window must become 1000 x 450 and stay centred.
5. Real use: start MRX Connect, open the Screen page, turn **Lock window shape** off, press Mirror on a
   phone connected by adb. The scrcpy window must open phone-shaped and floating, without empty bands.
   Rotate the phone to landscape: the window follows.
6. `cargo build` and `cargo test` for the workspace still pass.

## What MRX Connect does on its side (for reference, no change needed)

- Starts scrcpy with `--window-title "MRX Mirror - <phone model>"`, `--window-width`, `--window-height`,
  `--window-x`, `--window-y`, and `SDL_VIDEO_X11_WMCLASS=mrx-mirror`.
- Finds the window by scrcpy's process id, class, or title, and sets its position and size.
- With **Lock window shape** on, also writes fixed-size `WM_NORMAL_HINTS` (min = max). With it off, it
  writes only the wanted size and position so the window can resize.
- The Screen page shows what happened ("Window fitted ..." or "Could not find the mirror window ...").

## The camera preview window (MRX Connect 0.6.0)

The phone-as-webcam card can open a small self-view. It is also an scrcpy window, but real scrcpy builds
ignore `SDL_VIDEO_X11_WMCLASS` and report class `scrcpy`, and they set no fixed size (only 16:9 aspect hints), so
neither a class rule nor the fixed-size rule can catch it. Its identity is the title `MRX Camera - <phone model>`.
`mrx-wm` floats any window with that title (or class `mrx-camera`) as a mini window: at most 40% of the work area
in each direction, in the camera's shape, at the spot MRX Connect asks for (bottom right, 320 px wide) when that
spot is on screen. `tests/wm-camera-xvfb.sh` runs the real WM against a window with scrcpy's real properties.
Other window managers need a title-based rule for `MRX Camera - *`.
