# MRX Connect

Phone integration for MRX Desktop. KDE Connect's daemon (`kdeconnectd`) does the networking, pairing and encryption; MRX Connect is the interface, built with the MRX design system (Qt Quick 6, `Ds*` components, dot-matrix type, dark / light / manga modes).

It runs as its own app today and is written so the shell can embed it later (see `docs/INTEGRATION.md`).

![overview](docs/screenshots/dark-overview.png)

## Build and run (CachyOS / Arch, Fish over SSH)

Install dependencies once:

`sudo pacman -S --needed qt6-base qt6-declarative kdeconnect cmake ninja inter-font ttf-jetbrains-mono sshfs scrcpy android-tools x11vnc openssl`

Build:

`cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release && cmake --build build`

Look around with fake devices, no phone needed:

`./build/mrx-connect --demo`

Run for real (pair your phone from the app; the KDE Connect app must be installed on the phone):

`./build/mrx-connect`

Install system-wide:

`sudo cmake --install build`

## Command line

| Flag | What it does |
|---|---|
| `--demo` | Built-in fake devices and data; no daemon needed |
| `--background` | Start hidden |
| `--show` / `--toggle` | Show or toggle the running instance (single instance over D-Bus `org.mrx.Connect`) |
| `--webcam start\|stop\|toggle` | Phone camera as a webcam (works on the running instance too, so a key can start it: `mrx-connect --background --webcam toggle`) |
| `--popup` | Compact popup-sized window |
| `--page NAME` | Open on `overview`, `share`, `notifications`, `media`, `remote`, `commands`, `files`, `messages`, `screen`, `camera`, `settings` (the device's own), `appsettings` (this PC and the app) |
| `--theme dark\|light\|manga`, `--accent #hex`, `--scale 0.8-1.6` | Override look for this run (not saved) |

A hotkey to toggle it: `mrx-connect --toggle`.

## Features

Everything below goes through KDE Connect plugins; a page is greyed out when the paired device does not load that plugin.

- Devices: live list, connection state, pair / accept / reject / cancel / unpair, rename this PC
- Overview: battery in dot-matrix (charging state), mobile network type and signal, quick actions
- Share: send files (in-app picker and drag-and-drop), text, links; push the PC clipboard to the phone
- Notifications: phone notifications mirrored, dismiss, inline reply
- Media: remote control of the phone's players (play/pause/next/previous), phone volume, player switch
- Remote: touchpad with scroll strip and clicks, text typing, special keys
- Commands: run commands defined on the other device
- Files: mount phone storage (SFTP) and open it in the file manager
- Messages: send an SMS (send-only, experimental)
- Screen: mirror and control the phone's screen on this PC (scrcpy + adb, USB or wireless; the window opens in the phone's own shape), and a remote desktop that shows and controls this PC in the phone's browser over TLS (x11vnc plus a bundled noVNC; nothing else to install)
- Files: mount the phone, and a fast adb transfer browser (upload, download)
- Settings: theme mode, accent, size, animations, per-device plugin switches

## What was tested, and what was not

Tested here (Ubuntu sandbox, Qt 6.4.2, KDE Connect 23.08):

- Builds clean; all 9 pages render in all 3 theme modes, in a tiled-width window and in the compact layout (screenshots in `docs/screenshots`).
- `tests/run_tests.sh` runs the real app against a mock `kdeconnectd` on a private bus and checks 34 things, including that a signal from the daemon (device list or reachability change) makes the app re-read the device with no manual rescan, and the plugin names as the real daemon reports them (`kdeconnect_battery`, not `battery`): device listing, battery, notifications, commands, media reads, and ping, find-my-phone, clipboard, share text / link / file, dismiss, reply, media action and volume, run command, SFTP mount, remote input, SMS, rename. All pass.
- Starts and connects to the real `kdeconnectd` and shows the no-devices state.
- `tests/test_remote.sh` runs the remote desktop against a real `x11vnc` on a virtual X display: page only under the token, all 122 bundled noVNC files served intact, hardening headers, cross-site and token-less WebSocket refused, RFB over WebSocket with a real VNC password login (and a wrong password refused), TLS 1.3, plain HTTP gets nothing, and x11vnc stops with the app.
- `tests/test_fileops.sh` (12 checks): mkdir, upload, name clash keeps both, rename, download byte-identical, delete, and the refusals (outside the phone folder, through `..`, the mount root).
- `tests/test_fm_reload.sh`: files that appear after a folder was listed show up after Reload (a folder model does not notice them by itself).
- `tests/test_art.sh`: cover art whose file appears 2.5 s late still fills in (regression for "only after restarting").
- `tests/test_mirror_fit.sh`: under a real window manager (openbox), with a stand-in window, the mirror window gets min size = max size = phone shape.
- `tests/test_mirror_fit_noclass.sh`: the same when the window ignores the class request (found by title instead).
- `tests/test_camera_float.sh`: the self-view window opens, with fixed-size hints and the camera's shape, on a bare X server with a plain WM.
- `tests/test_camera.sh`: the camera list parser and the plain-language failure reasons, against saved scrcpy output.
- `tests/test_netparse.sh`: the 5G/4G reading and the hotspot address pick, against saved phone output.
- `tests/browser_check.py` (optional, needs `pip install PyQt6 PyQt6-WebEngine`) loads the link in a Chromium engine and confirms noVNC reports "Connected (encrypted)" and draws the screen; it passed.
- The phone mirror is exercised against fake `adb` and `scrcpy` (`tests/fakebin`): device listing and the exact scrcpy command line.
- The window carries the logo (`_NET_WM_ICON`) and class `mrx-connect`.

Not tested (no phone available here): real pairing, real file transfer, notification reading from an actual phone, media from a real player, SFTP mount, SMS, remote input on a real PC. The code calls the documented D-Bus interfaces, but your first real session is the real test. Newer KDE Connect on CachyOS may differ in small ways; if a feature misbehaves, `busctl --user tree org.kde.kdeconnect` shows the real object layout.

## Changes in 0.6.0

- **Phone as webcam, for meetings.** Its own **Camera** tab (separate from Screen, which stays for mirroring only). The phone's camera is read by scrcpy over adb and written into a v4l2loopback device, which Meet, Zoom, Teams, Discord, OBS and browsers list as a camera called "MRX Phone Camera". Everything is chosen from the PC: camera (front, back, or any other the phone lists, read with `scrcpy --list-cameras`), size, frame rate, quality (4, 8 or 16 Mbit/s), rotation, left-right flip, a floating self-view window, on by default (small, bottom-right, fixed size so the window manager floats it, own class `mrx-camera`; switch it off to stream with no window), and the virtual webcam on or off. A change made while live restarts the stream after 0.7 s (several clicks restart it once). scrcpy cannot change the camera while streaming, so the meeting app may freeze for a second or two at that moment. Failures are explained in plain words (Android older than 12, scrcpy older than 2.2, camera busy, size not offered, phone unplugged, no write access to the device). A desktop notification says when the camera goes live or dies unexpectedly, and scrcpy is killed with the app, so the camera never stays on by itself. Settings are written only when changed. Needs scrcpy 2.2+, Android 12+ and the `v4l2loopback` kernel module; the card shows the setup commands (install `v4l2loopback-dkms` and the headers of your running kernel, one `modprobe`, optionally two lines to load it at boot) and never runs them. The phone microphone is not used: the PC microphone stays the meeting's microphone.
- Not testable here: the real camera, the real v4l2loopback device and the exact text of a real phone's `--list-cameras` output (the parser reads the format scrcpy documents and shows Front and Back when it recognises nothing). Tests use a fake scrcpy and saved sample output (`tests/test_camera.sh`, extra lines in `tests/run_tests.sh`).
- Fixes: file copy and the size measurement no longer delete their own `cp` and `du` process from inside its `finished` handler (a latent crash risk); a second click on Mirror while the phone size is being read no longer starts a second mirror that kills the first; typing, keys and links go to the phone being mirrored, not the first phone adb lists; switching phones clears the whole media card (cover and album stayed); stopping remote desktop no longer freezes the window for up to 2.5 s; the dead `m_openAfterMount` flag is gone.
- Lighter: the network watcher wrote its settings file on every poll while on wireless adb (now only when the phone changes) and polled every 5 s even with the window hidden (now 5 s visible with a phone, 20 s hidden, 10 s or 60 s with no phone on adb); a phone's media card now reads again only when a KDE Connect player changes, not for every desktop player (Spotify, Firefox); the hotspot check slows to 30 s once the phone is connected; the three copies of the "run adb and wait" code are one (`src/proc.h`); scrcpy is no longer started at app launch, only when the camera page or a camera start needs it.

## Changes in 0.5.1

- Network card and header no longer change shape, and no longer use red. The big label, the detail line and the SIM rows now all come from the same latest reading (before, the big label waited ten seconds for confirmation while the detail line updated at once, so you could see "5G" above "4G (LTE)"). Only the desktop notification waits for the change to hold. The card has the same four parts live or not live, with a fixed-height note. The live reading is used only for a phone, and each SIM row takes the live type when it can be matched.
- Remote keyboard: new **adb (any keyboard)** way of typing. KDE Connect's own typing only arrives while its Remote Keyboard is the phone's active keyboard (that is how KDE Connect works, not a bug in this app), and the app gets no error when it is not. With the phone on adb, `Auto` (default) types with `adb shell input text` into the focused field whatever keyboard is showing, and the Enter, Backspace, Tab, Esc, Delete and arrow buttons use adb key events. Plain English letters, digits and symbols only; other scripts need the KDE Connect keyboard. The choice (Auto, adb, KDE Connect keyboard) is saved.
- Send link to phone (remote desktop): the PC side was working (the "Link sent" message appears only after KDE Connect accepted it). Since Android 10 an app in the background may not open a page, so the link often arrives only as a notification. The button now opens the link on the phone through adb when the phone is on adb, and falls back to KDE Connect when it is not (then tap the KDE Connect notification, or give KDE Connect "Display over other apps").
- New checks in `tests/run_tests.sh` for adb typing, keys and link opening.

## Changes in 0.5.0

- Mirror window: found by scrcpy's process id, class or title, not only by class. In 0.4.0 the fit silently did nothing whenever the scrcpy/SDL build ignored the requested class (the likely reason the window still tiled); `tests/test_mirror_fit_noclass.sh` reproduces that case, and 0.4.0 fails it while 0.5.0 passes. The Screen page now says what happened ("Window fitted ..." or "Could not find the mirror window ..."). New option **Lock window shape**: on (default) writes fixed-size hints so a window manager that floats fixed-size windows floats it; off writes only the wanted size and position, so the window can follow the phone when it rotates. Use off together with the window-manager rule in `docs/WM-MIRROR-RULE.md`, which is the dependable fix and is written to be handed to the agent that edits MRX-Desktop.
- Real 5G / 4G indicator (`NetWatch`): KDE Connect reports 5G in non-standalone mode as LTE, so the app now asks the phone over adb (`dumpsys telephony.registry`) every 5 seconds. It reads the packet-data registration (NR means standalone 5G), the display info's `overrideNetwork` and `nrState` (non-standalone 5G, what the status bar's 5G icon follows), and, only when those do not say, a carrier name containing "5G" (for example "Jio True5G"). The data SIM is chosen on a dual-SIM phone. The result shows in the header (`5G` in the accent colour), the Overview "Mobile network" card and Settings. A change is announced (in-app toast and desktop notification) only after it has held for about 10 seconds. Needs the phone on adb (USB or Go wireless). Settings has the two switches.
- Trusted hotspot: set a hotspot name (or press Trust this network while the PC is on it), turn on Auto-connect, and the app runs `adb connect <gateway>:5555` by itself whenever the PC is on that network (the phone is the gateway on its own hotspot), and does nothing on any other network. One USB "Go wireless" is still needed after each phone restart.
- Go wireless now finds the phone's address on any interface (Wi-Fi client, hotspot `swlan0`/`ap0`, ...) and skips mobile-data and tunnel interfaces. It used to read only `wlan0`, which fails exactly when the phone is the hotspot.
- Fast transfer: folders that are symbolic links on the phone (common on Android) now list and open as folders; a broken link no longer fails the whole listing.
- The app waits briefly for scrcpy to exit when it closes.
- New tests: `tests/test_netparse.sh` (against saved phone output in `tests/samples`), `tests/test_mirror_fit_noclass.sh`. New test aids: `--netparse FILE`, `--ipparse FILE`.
- Not verified on a real phone: the exact field names in your phone's `dumpsys telephony.registry` vary by Android version and maker. The reader is written for the AOSP layout and checked against samples built from the output you pasted. If your phone shows the wrong generation, run `adb shell dumpsys telephony.registry > dump.txt` and `mrx-connect --netparse dump.txt` to see what it reads.

## Changes in 0.4.0

- Phone mirror: the window is now given a fixed, phone-shaped size (ICCCM min size = max size, then positioned), so a tiling window manager floats it at exactly that size instead of stretching it into a tile. No empty bands around the phone, no window-manager change needed: MRX-Desktop's WM already floats fixed-size windows and re-checks when the size hints change (read in `crates/mrx-wm/src/main.rs`). Docking the mirror inside the app was considered and rejected: a docked foreign window cannot be clipped by the UI, hides popups, steals keyboard focus and breaks on Wayland. Needs `libxcb` (already on any Qt desktop); `--mirror` starts mirroring at launch.
- File manager: mounted phone storage now opens in an in-app manager (browse, filter, sort, select files and folders, Copy to PC, Upload, New folder, Rename, Delete with confirmation, progress with speed). Changes and deletions are refused outside the mounted folder. "Open in system file manager" remains as a secondary button.
- Media: the cover art square no longer stays empty when the picture file is still downloading (it retries, and paints again once readable); the card's backdrop is drawn with all four corners rounded.
- Mobile network: every SIM is listed with its own network type and signal. KDE Connect's single value is the SIM with the best signal, which on a dual-SIM phone need not be the data SIM (that was the "LTE while my phone says 5G" report); the header now reads for example `5G · LTE`. KDE Connect does not say which SIM carries data, and a 5G network in non-standalone mode is reported by Android as LTE.

## Changes in 0.3.0

- Remote desktop replaces the old unencrypted screen stream: this PC appears in the phone's browser and can be controlled with touch and the phone keyboard. The browser client (noVNC) and a TLS/WebSocket bridge are built into the app, so there is no `novnc` or `websockify` package to install; only `x11vnc` (and `openssl`, used once to make the certificate).
- Fixed: album art. The cover comes from the MPRIS player that kdeconnectd publishes on the PC (that is where your shell reads it too).
- Fixed: scrolling. The phone only scrolls after about 500 units accumulate; deltas are scaled, and Scroll up / Scroll down buttons were added.
- Fixed: SMS sending. Current KDE Connect needs address structures (older two-string call kept as fallback).
- Keyboard: the phone ignores typed text unless KDE Connect Remote Keyboard is its active keyboard with a text field focused; the page now explains how to set that up.
- Files: "mounted" shows at once with a progress timer and the folder opens automatically; new Fast transfer (adb) browser for uploads and downloads, which skips the phone's slow SSH server.
- Mirror: window opens in the phone's shape (no wallpaper bands), window class `mrx-mirror` for a float rule, optional frameless window, and a Back to USB only button to leave plain wireless mode.

## What is encrypted

| Path | Protection |
|---|---|
| KDE Connect link (pairing, share, notifications, clipboard, media, input) | TLS between paired devices, handled by KDE Connect |
| Storage mount | SSH, handled by KDE Connect (slow because of the phone's SSH server) |
| Remote desktop (this PC in the phone's browser) | TLS 1.2 or newer (TLS 1.3 in tests), random one-time path, one-time VNC password, VNC server bound to localhost, auto-stop. The certificate is self-signed, so the browser warns once; compare the fingerprint shown in the app. |
| Phone mirror over USB | Local cable, not on the network |
| Phone mirror / fast transfer over "Go wireless" | Plain adb over the network: authenticated by the phone's key prompt but not encrypted. Press Back to USB only when finished. |
| Phone mirror over Android Wireless debugging (Android 11+) | TLS, but the switch only works while the phone is on Wi-Fi |

## Changes in 0.2.1

- File picker: the stock dialog is replaced by an in-app picker in the MRX style: places, clickable path, filter, sort, multi-select across folders, a footer with the count and total size, and it remembers the last folder. It needs the `Qt.labs.folderlistmodel` QML module, which ships with `qt6-declarative` on Arch.

## Changes in 0.2.0

- New app icon: the MRX logo (transparent background), compiled into the binary as the window icon and installed into the icon theme, so panels and workspace bars show it.
- Media: album art (when KDE Connect provides it), soft art backdrop, a dot-matrix visualizer along the bottom (decorative: KDE Connect sends no audio data, so it follows play and pause, not the sound), and a denser dotted volume slider.
- Files: when mounting fails the page now shows the plugin's own reason, which storage locations the phone offers, and whether `sshfs` and `fusermount3` are installed, with the steps to fix it and how to capture sshfs's own message.
- Screen: new page with phone mirroring and PC-to-phone sharing (see Features and Known limits).

## Changes in 0.1.1

- Fixed: every feature showed as unsupported. kdeconnectd names plugins `kdeconnect_battery`; the app compared against `battery`. Names are now normalised, so tiles, tabs, battery and signal work.
- Fixed: devices only appeared after Rescan. The one catch-all D-Bus subscription did not deliver; each daemon signal is now subscribed by name, plus a 20 s safety refresh while the window is visible.
- Fixed: tabs were disabled when a plugin looked missing. Tabs are always clickable; a missing feature gets a "Not available" page with a way to Settings. Tabs and quick-action tiles have icons; tabs collapse to icons (selected one keeps its label) when the window is narrow, and scroll with the mouse wheel.
- Fixed: flicker. The device list no longer resets when order changes (row moves instead), and the UI is only notified when something actually changed (devices, media, notifications, commands). A failed plugin query no longer blanks the plugin list.
- Rescan and Settings now span the sidebar width; the logo is white `MR` with a red `X`.

## Known limits

- No system tray icon. Use `--background` plus `--toggle`.
- Messages is send-only; there is no conversation list yet.
- The Commands page only shows commands defined by the other device; phones usually define none. An editor for commands the phone can run on this PC is not built.
- Telephony alerts (incoming calls) are shown by `kdeconnectd` itself, not by this app.
- Window decorations come from your window manager (no custom title bar).
- Phone mirroring needs `scrcpy` and `adb` and opens scrcpy's own window; it is not docked inside the app. It is untested with a real phone (tested against fake `adb`/`scrcpy` only).
- The remote desktop was tested end to end in a desktop Chromium engine, not on an Android phone browser; touch behaviour on your phone is untested. It has no sound, and works on X11 only (x11vnc).
- The mirror fit was tested under openbox with a stand-in window, and the MRX window manager's behaviour was read from its source, not run; the first real mirror on your desktop is the real test. The window class stays `mrx-mirror` if you ever want an explicit rule.
- The media visualizer is decorative (no audio data is available).
- Album art only shows if your KDE Connect version exposes it; otherwise a placeholder is drawn.
- Storage mounting was reported failing with `sshfs finished with exit code 1` on a real phone. The cause is not confirmed; the Files page now reports the plugin's reason and the likely fixes.
- Run from the build folder, Qt may print `Failed to register with host portal ... App info not found`. It is harmless and goes away after `sudo cmake --install build`, which installs the .desktop file.

## Layout

```
src/        C++ backend (QtDBus): dbus.cpp async helpers, backend.cpp, models.cpp, main.cpp
qml/        Main.qml, pages, Ds* design components (copied from MRX-Desktop), small C* widgets
tests/      mock_kdeconnect.py, run_tests.sh
packaging/  .desktop, systemd user unit; PKGBUILD in the root
docs/       INTEGRATION.md, screenshots
```

License: MIT (see `LICENSE`). The `Ds*` files come from MRX-Desktop (MIT). No code from Nought or Caelestia is used.
