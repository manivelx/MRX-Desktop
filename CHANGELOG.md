# Changelog

## Unreleased (cleanup and licences)

- Removed the old Quickshell frontend (`shell/`, 891 files) and every code path that started it: the `qs` fallback in the session script and installer, `MRX_SHELL=quickshell`, its tests and CI steps. `install.sh` deletes the leftover `~/.config/quickshell/mrx` once and stops with a clear message if `mrx-shell` is missing.
- Licences: `THIRD_PARTY_NOTICES.md` and the licence files were rewritten, with credit to Nought. Added the original wallpapers `mrx-dark.png` and `mrx-light.png`.

## Unreleased (performance pass, login screen, MRX Connect layout)

- Performance: the shell waits for hung `bluetoothctl`/`nmcli` calls instead of piling them up, saves Essential Space data once shortly after the last change instead of on every change, builds rarely used pages the first time they open, and no longer restacks the notification window on every update. Log lines that printed a literal `\n` are fixed.
- A warning (log and one notification) when the shell is drawing with the CPU because no graphics driver is active.
- The KDE Connect daemon starts with the session, so the first MRX Connect window does not wait for it. `MRX_CONNECT_TRACE=1 mrx-connect` prints where start-up time goes.
- Bluetooth radar uses the same turning sweep as Wi-Fi; the link between the centre and a connected device is unchanged.
- Splash and goodbye screens centre the whole block (mark, dots and line) and pick from several lines per action.
- Notifications: icons are also found through the application's desktop entry (Chromium and others no longer show a letter), pop-ups are solid, and the bell shows a red count.
- Thunar drag selection is translucent red instead of a solid block.
- Right-click in Thunar: *Send via MRX Connect*; *Send To* lists *MRX Connect* (any device, not only phones).
- The session is named *MRX* in SDDM.
- Optional MRX login screen (`mrx-login-theme`, offered once by the installer, default no): the Orbital clock from qylock at a pinned revision, finishing on black instead of white.
- MRX Connect: the Overview cards share the row height and spread their content; Settings from the tab is per device (plugins, phone network watch, unpair), Settings from the sidebar is for this PC and the app.

## Unreleased

- Fixed: a `gtk-black.css` import could turn the red accent teal in Chromium.
- Fixed: the send and progress window could appear as an empty strip on newer Qt.
- Folders sent to the phone are packed into a zip held in RAM.
- Compositor keeps damage as separate rectangles and asks X fewer questions; one easing curve. The shell no longer logs to disk every 5 s, and the wallpaper renders once a second.
- Wallpaper carousel turns round and round; a click during a slide lands on the clicked picture. The installer now installs PNG wallpapers too, and a picture present in two folders is listed once.
- Chromium, Chrome and Brave: black with red selection (GTK theme) instead of a tinted window. Run `mrx-chromium-theme` once with the browser closed.
- MRX Connect 0.6.0: its own "Send to phone" dialog and transfer progress window, replacing KDE's.
- Super+M opens Spotify in the browser. Spotify and Spicetify are no longer installed or themed.
- Settings: the MRX Connect startup toggle starts MRX Connect, not the KDE Connect app.

## Unreleased (mirror window, one phone app, desktop theme)

- The phone mirror floats at its own shape beside MRX Connect and follows rotation.
- MRX Connect 0.5.1, plus fixes: copy and pull no longer overwrite same-named files, browsing no
  longer drops a running transfer, SMS text is kept until it is sent.
- KDE Connect notifications appear as MRX Connect; notification headers show app logos.
- MRX icon theme (folders, Desktop, Trash); the GTK theme now applies when you have no custom CSS.
- gThumb is the image viewer (crop, rotate, colours); no duplicate Desktop bookmark.
- Dialogs are rounded; the workspace slide keeps corners, shadows and blur.
- Firefox draws no window frame of its own.
- MRX Connect and the phone mirror are now rounded and shadowed like other windows (their "MRX ..."
  titles were mistaken for shell surfaces). MRX Connect fills an empty workspace and floats when the
  workspace already has windows.
- Super + wheel switches workspaces; image viewers float; Super + right-drag resize is throttled.
- Closing no longer blinks; a new window waits a moment for its neighbours to make room; the
  screenshot flash no longer rebuilds blurred backdrops.
- Chromium theme colour is black (a red seed painted the whole window red).
- Pop-up notifications: icon centred, app name line; MRX notifications carry the MRX logo.
- Thunar menu, Kate and Qt dialogs restyled (rounded menus, tabs, toolbars, combo boxes).
- Top-bar screenshot button: left click takes the whole screen, right click selects an area.
- Control centre reopens on the tab it was left on; MRX Connect overview cards share one height.
- VLC starts with software decoding; mpv is the default video player when installed;
  `mrx-chromium-theme` installs the Chromium accent policy (needs sudo once).
- btop from the launcher floats like Super+B; the installer rebuilds stale binaries.

## Unreleased (Nought parity pass)

- Media cards: covers have four rounded corners; the control-centre card shows the cover behind it and its ruler moves with the music; the edge rail shows a blurred cover and real audio dots (needs `cava`, which runs only while a playing card is on screen). Track changes no longer carry the old time over, and two playing players no longer take turns.
- Window manager: a tile always wins over a client's minimum size. Firefox and other toolkit windows (450 px or more) no longer spill over their neighbours when many windows are open; covered by a new test.
- Installer: terminal UI (banner, steps, spinner). Missing packages are listed per group and installed after one question (`--yes` answers yes). `--update` (used by `mrx-update`) never asks about optional parts; app themes, default apps, Spotify/Spicetify and the ChatGPT/Chromium extras are offered once at first install and any time later with `mrx-integrations`.
- Backups: one automatic backup (binaries plus a settings profile named `auto-update`) that each update replaces; theme backups keep one `*.mrx-backup`; manual settings backups stay until removed, and Settings asks to confirm before making or restoring one.
- Settings > Screen: night light on/off and Warmth (K), monitor brightness and refresh rate rows.
- `mrx-display`: brightness goes to the monitor itself over DDC/CI when it answers (`mrx-display ddc-setup` once), software dimming otherwise; night light uses gammastep (RandR) with an xrandr fallback; `mode` forces a method.
- Themes: Thunar/GTK block is replaced on every run (it was never refreshed before) and covers the side pane, path bar, lists, menus and scrollbars; VLC gets the MRX palette through qt5ct; `Super+B` btop window gets an icon through a launcher entry.
- Settings rebuilt to the Nought page layout: Appearance gets accent colour and interface size (applied live to the whole shell); Input gets mouse and touchpad settings (`mrx-input`, libinput, applied at login) and the full shortcut list; Sound gets output device, output and microphone levels and mutes (`mrx-sound`); Network shows the connection and Bluetooth devices; new Hub page (power profile, load, temperatures, network speed); System gets startup apps (`mrx-startup`, run by the session after a short wait). The shell calls these helpers only through an allow-listed `helper()` method.
- kitty background opacity 0.95. Dock redrawn as the small near-black pill from the reference. Workspace chips react on press; wallpaper thumbnails are mipmapped.

## Unreleased (UI polish)

- Blur behind glass windows is off by default until it is proven flicker-free on slow GPUs (Settings > Appearance turns it on).
- Settings > Appearance: window shadows, blur behind glass windows and corner radius (0 = square) switch on and off live, no relogin.
- Settings > Displays: refresh rate chips, brightness (backlight, or software dimming on desktop monitors) and night-light intensity (xrandr, no extra package; `scripts/mrx-display`).
- Pointer focus: crossings right after windows re-tile are ignored, and nothing takes focus from the pointer while a shell popup is open (the control-centre buttons no longer close the popup they open).
- Space play/pause on the right rail now arms when the rail widens under a still pointer.
- Compositor: the blurred backdrop of a resting glass window (kitty) is cached until something behind it changes, so a blinking cursor no longer redoes the blur and repaints neighbouring windows each time.
- kitty and GTK text cursors are steady by default (a blink repainted the whole glass window every half second).
- Essential: mouse back button leaves the screenshot viewer; OPEN uses an installed image viewer instead of an application chooser.
- Control centre icons are drawn at 4x and the settings icon is a real gear.
- Compositor: MRX shell windows (bar, dock, rail, wallpaper, lock) no longer get a blur box, shadow or corner mask; the lock screen no longer blinks on unlock (shell windows are never handed back to the X server); new windows stay hidden until they have painted (no black flash); shadows are stronger and no longer rebuilt every animation frame; a resizing shell panel no longer shows a stretched sliver.
- Switching workspace now always focuses a window (under the pointer, else the most recent), so no click is needed. An old settings file that still has `focus_follows_pointer = false` is switched to true once by the installer.
- Side panels close faster; the wallpaper picker cards are drawn through a padded, smoothed layer so their tilted edges are no longer stair-stepped.
- Screenshots: Print saves the full screen, Super+Shift+S selects a region (maim + slop, saved to ~/Pictures/Screenshots and copied); the compositor flashes the screen after the picture is taken.
- Built-in compositor now draws antialiased rounded corners, soft shadows and blur behind translucent windows (`compositor.corner_radius`, `compositor.shadows`, `compositor.blur`). Picom is removed from the session, installer, dependencies, tests and docs.
- Session environment: GTK dark theme, X11 backends and cursor size are exported and handed to D-Bus/systemd-started apps. `mrx-themes` also writes GTK settings and applies Spicetify when Spotify's folder is writable (otherwise it prints the one sudo line).
- Bluetooth headset play/pause: every keycode that produces a media keysym is now bound (headsets send KEY_PLAYCD, a different key from the laptop media key).
- Space plays/pauses the music while the pointer is over the open edge rail.
- Right-rail now-playing card uses the same crisp rounded masks as the control centre.
- Kitty is the default terminal (translucent); the SDDM session is named "MRX Desktop".
- Installer, updater and terminal setup keep a single backup and replace the older one.
- Compositor: Super+drag follows the pointer without lag or traces; resizing panels (edge rail) keep the old picture until repainted instead of flashing.
- Dwindle is now a real split tree like Hyprland: a new window halves the focused tile, closing gives the space to the sibling, Super+right-drag moves only the nearest edge(s), Super+left-drag swaps tiles.
- Control centre: the first open used 550 px instead of 562, so the usage cells ran into the bottom row.
- `mrx-media` sends explicit Play/Pause, ignores the headset's BlueZ proxy player when a real player exists, drops a repeated play-pause within 350 ms and logs to `~/.cache/mrx/media.log`.
- Alacritty (the default terminal) gets the MRX theme and the Nought fonts.conf; fastfetch is back to the original layout with the MRX logo.
- Installer: Thunar, Kate, Firefox, Alacritty, VS Code and (through an AUR helper) Spotify + Spicetify are installed, themed and set as defaults; it asks before installing the ChatGPT window (`Super+G`) and Chromium (`Super+O`). `Super+M` opens Spotify; game mode moved to `Super+Alt+G`.
- Dwindle with 4+ windows splits into equal areas (balanced tree); 1-3 windows keep the classic spiral.
- Control centre opens at its final height the first time; media card shows the cover blurred behind it with rounded corners; play/pause now sends explicit Play/Pause (fixes Bluetooth headsets).
- Bar shows disk used percent instead of free gigabytes.
- `Super+B` opens btop; notifications moved to `Super+Shift+N`.
- Terminal: compact fastfetch with an MRX dot-matrix logo (no CachyOS mark).
- Essential: floating rounded panel, whole screenshot is draggable, icons for apps, compact presets. Wallpaper changer cards have rounded corners.
- Lock screen reveal/leave animation; logout, restart and shut down play a farewell screen first.

## Unreleased

- Media: players that start after the shell (Spotify in Firefox) are now found (the wildcard D-Bus watcher missed them); rail play icon follows playback.
- Clipboard history is kept across restarts (300 entries, owner-only file) and re-checked every 1.5 s.
- Control centre: bigger media card, compact usage rows; Bluetooth/Wi-Fi radar shows the name and the battery/signal in one pill outside the centre disc, red when connected; the disc shows only the state.
- Right rail: pin moved into the tab column with a divider, new Notes/Pin/Weather icons; Apps presets fill the panel.
- Top bar: hover cards removed (they made the bar flicker); panels slide down like a notch and rise back; the first popup is pre-built invisibly so it no longer flashes the wallpaper.
- Wallpaper changer on `Super+/` with seven generated red/black wallpapers.
- Installer installs packages automatically, applies app themes and the terminal look; compact fastfetch.

- Processes panel: CPU is now measured since the last refresh from /proc, as a share of the whole machine (it used `ps` pcpu, which is lifetime average CPU, so a long-running browser kept a high number).
- Windows are mapped after they have their tile, so no flash at the app's own size first; tiles are ordered by opening order, not by X window id (new apps in master-stack and dwindle now go to the stack/next split).
- Control centre: no seconds, tighter header, Main page fills its height, VRAM replaces GPU load (the 470 driver reports none), ZRAM removed; the joined Bluetooth or Wi-Fi name sits outside the disc as a dot with its battery or signal under it.
- Media: players are re-read every 2 s as a fallback for missed D-Bus signals, and read failures are logged.

- WM: sleeps on X and IPC wakeups instead of an 8 ms poll.
- Optional built-in XRender compositor with horizontal workspace slide (`compositor.backend`, default `picom`); Picom remains the default and the fallback. Xvfb-tested only.
- Essential page: screenshots list follows the folder live, in-panel viewer (copy, open, delete), region/screen buttons, OCR text saved as a note, notices when maim, tesseract, xclip or ffmpeg are missing, popups hidden before a capture. Fixed a screenshot filename bug (`%3N` was replaced by Qt's `arg`).
- Hover cards: readings redesigned (name, bar, detail per reading, hovered one lit, animated bars).
- Animations: hardcoded durations in toggles, session and radar now follow the Animations setting; bounce easing replaced.

## 0.1.0-alpha.11

- Publish `_NET_CLIENT_LIST_STACKING` using the X server's bottom-to-top root-child order, while retaining a separate MRX client map-order list for `_NET_CLIENT_LIST`.
- Track initial client mapping order and refresh both EWMH client lists on map, unmap, and destroy.
- Adopt already-viewable non-override-redirect top-level windows at WM startup, set their ICCCM `WM_STATE`, attach property notifications, and publish the initial active client.
- Extend static and Xvfb smoke-test assertions for the client-stacking property.
- This is not full RandR multi-monitor support; the current layout engine still arranges against one monitor rectangle.


## 0.1.0-alpha.9 — IPC isolation and runtime-path hardening

- Handle local IPC clients concurrently with a fixed maximum of 32 active client workers.
- Reject oversized and incomplete IPC frames; return an error for empty requests.
- Refuse to remove an existing IPC path unless it is a Unix socket.
- Keep the fallback runtime directory private without changing permissions on an existing XDG_RUNTIME_DIR.
- Align Cargo workspace version metadata with the alpha.9 source archive.
- Expand static checks for IPC concurrency and socket-path safety.
- Rust compilation and Quickshell runtime validation remain pending because the build tools are unavailable in this environment.

## 0.1.0-alpha.8 — EWMH metadata and client lifecycle increment

- Publish `_NET_DESKTOP_NAMES`, `_NET_WORKAREA`, `_NET_DESKTOP_VIEWPORT`, and `_NET_DESKTOP_GEOMETRY` from the configured workspace count and active X screen dimensions.
- Advertise implemented desktop metadata and hidden/fullscreen state atoms in `_NET_SUPPORTED`.
- Handle `_NET_WM_DESKTOP` requests for regular workspaces and synchronize visibility, ICCCM normal state, and EWMH hidden state.
- Track root `_NET_ACTIVE_WINDOW` on managed-window map and accepted focus/activation requests; clear it when changing workspaces.
- Add initial `UnmapNotify` withdrawal handling while excluding clients hidden on inactive workspaces.
- Extend static checks and the Xvfb smoke test for EWMH metadata and polite close behavior.
- Correct the MRX QML adapter's hidden-window flag and resolve workspace names from the snapshot.
- Rust compilation and the WM smoke test remain unverified in the authoring container because Cargo/rustc are unavailable.


All notable changes to MRX Desktop are documented here.

## 0.1.0-alpha.3 — X11 test environment and dependency hardening

- Added an Arch/CachyOS dependency installer for Rust, Quickshell/Qt, X11, Xvfb, Xephyr and end4-pC runtime helpers.
- Added isolated Xvfb server and MRX WM smoke-test scripts.
- Added a read-only hardware/driver report and NVIDIA Kepler/X11 compatibility notes.
- Documented the local Unix-socket IPC path; no TCP ports are required.
- Retired the old BSPWM session launch files and converted shell-level installer commands into wrappers for the MRX root scripts.
- Added a validation record distinguishing virtual-X11 checks from Rust, Quickshell and real NVIDIA hardware tests.

## Unreleased — next engineering milestone

- Initial public repository packaging.
- Rust workspace with core, X11 window-manager and CLI crates.
- Initial X11 workspace/window-management foundation and local IPC.
- Initial TOML settings persistence.
- Imported end4-pC X11 Quickshell/QML source and an early MRX adapter.
- Experimental isolated session files and developer scripts.
- Added contributor, security, testing, architecture and licensing documentation.

### Known gaps

- No verified complete build or runtime session.
- No dedicated workspace-slide renderer.
- Incomplete ICCCM/EWMH behavior, floating/transient/fullscreen handling and monitor support.
- QML integration still contains upstream compositor-specific assumptions and requires a systematic audit.
- Installer is not ready for daily-use systems.

## 0.1.0-alpha.2 — foundation hardening

- Added an explicit IPC snapshot protocol version.
- Made settings files tolerant of omitted fields so older user settings can inherit safe defaults.
- Added central settings validation for workspace count, animation duration, opacity, layout, master ratio and accent color.
- Changed settings persistence to validate first and write through a same-directory temporary file before atomic rename.
- Made the Rust settings path honor `MRX_CONFIG_HOME`, keeping the session's settings isolated.
- Changed setting updates to validate and persist a candidate copy before replacing live state.
- Rejected invalid workspace move targets rather than allowing an invalid desktop index.
- Added the missing static validation script referenced by the build workflow.

This is still an experimental foundation update. It is not a stable release and has not been compiled or exercised against a live X server in this environment.


### Validation for alpha.3

- Shell syntax checks: passed.
- TOML parsing: passed.
- Repository static checks: passed.
- Xvfb 1920x1080 X11 client test: passed.
- Picom XRender and GLX backends launched in Xvfb; GLX vsync was unavailable in the virtual server.
- Rust compilation, Quickshell runtime and NVIDIA GT 740 testing: not run in this environment.


## 0.1.0-alpha.4 — Phase 1 WM foundation increment

- Added a pure Rust layout geometry module for master/stack, columns and monocle layouts.
- Added unit tests for layout edge cases and non-zero geometry guarantees.
- Connected the WM arrange operation to the shared geometry module.
- Added an explicit Phase 1 acceptance report documenting protocol and runtime blockers.
- This release is not a completed or production-ready window manager.

## MRX alpha.5 identity pass

- Renamed project-owned identifiers, crates, executables, session files, IPC/config paths and documentation to MRX.
- Added a regression check preventing the former product identifier from returning.
- The historical Phase 0 source audit is preserved on the `archive/pre-cleanup-2026-12` branch; current feature and validation status lives in `docs/FEATURE_STATUS.md` and `docs/VALIDATION.md`.
- Phase 1 protocol and hardware gaps are tracked in `ROADMAP.md` and `docs/VALIDATION.md`.


## 0.1.0-alpha.6 — ICCCM/EWMH protocol increment

- Added ICCCM `WM_DELETE_WINDOW` polite-close requests with force-kill fallback only for clients that do not advertise the protocol.
- Identified `WM_TRANSIENT_FOR` windows and excluded them from tiled layout.
- Constrained ConfigureRequest handling for tiled windows while permitting floating-window geometry requests.
- Added initial EWMH root ClientMessage handling for `_NET_CLOSE_WINDOW`, `_NET_ACTIVE_WINDOW`, and `_NET_CURRENT_DESKTOP`.
- Added GitHub Actions CI for Rust formatting, tests, Clippy, build, static checks and Xvfb probes.
- Updated Phase 0/1 status documents: Phase 1 remains incomplete and is not a daily-driver release.
- Rust compilation and NVIDIA runtime validation remain outstanding because the build toolchain and target hardware are unavailable in this environment.

## 0.1.0-alpha.8 — EWMH metadata and client lifecycle increment

- Publish `_NET_DESKTOP_NAMES`, `_NET_WORKAREA`, `_NET_DESKTOP_VIEWPORT`, and `_NET_DESKTOP_GEOMETRY` from the configured workspace count and active X screen dimensions.
- Advertise the implemented `_NET_WM_STATE_HIDDEN` and desktop metadata atoms in `_NET_SUPPORTED`.
- Handle client `_NET_WM_DESKTOP` requests for non-sticky desktops and synchronize workspace visibility, `WM_STATE`, and hidden state.
- Track root `_NET_ACTIVE_WINDOW` on managed-window map and accepted activation/focus requests.
- Add initial `UnmapNotify` handling for client withdrawal while avoiding removal of clients hidden on inactive workspaces.
- Extend the Xvfb smoke test to inspect EWMH root metadata and exercise ICCCM close requests against xterm.

Validation boundary: shell/TOML/static checks and the standalone Xvfb server probe can run in the current build container. The Rust WM smoke test requires Cargo-built binaries and has not been run here.


## 0.1.0-alpha.10

- Added ICCCM focus negotiation using `WM_HINTS` InputHint and `WM_TAKE_FOCUS`.
- Preserved the existing IPC focus command and EWMH active-window request while routing focus through the ICCCM helper.
- Updated Phase 1 implementation and validation status.
- This revision is source-reviewed only; Rust build and Xvfb WM integration remain unverified until CI executes.


## 0.1.0-alpha.12 — 2026-11-20

- Fixed startup ordering so EWMH client-list properties populated during startup adoption are not immediately erased before the WM event loop begins.
- Kept ICCCM `WM_STATE` at `NormalState` when a client is moved to an inactive virtual desktop; EWMH hidden state represents desktop visibility.
- Added regression checks for startup property preservation and desktop-hidden ICCCM state.


## 0.1.0-alpha.12 — 2026-11-20

- Fixed startup ordering so EWMH client-list properties populated during startup adoption are not immediately erased before the WM event loop begins.
- Kept ICCCM `WM_STATE` at `NormalState` when a client is moved to an inactive virtual desktop; EWMH hidden state represents desktop visibility.
- Prevented the imported Hyprland-specific autostart helper from running in an MRX session.
- Added regression checks for startup property preservation, desktop-hidden ICCCM state, and MRX autostart isolation.
