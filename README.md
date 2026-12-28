<div align="center">

<img src="assets/logo/mrx-emblem.png" alt="MRX Desktop" width="560">

**A dark, red-and-black desktop for Arch Linux and CachyOS.**
A Rust X11 window manager with its own compositor, a Qt Quick shell and a phone companion, installed with one command.

[![CI](https://github.com/manivelx/MRX-Desktop/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/manivelx/MRX-Desktop/actions/workflows/ci.yml)
[![Licenses: MIT + GPL-3.0](https://img.shields.io/badge/licenses-MIT%20%2B%20GPL--3.0-blue)](THIRD_PARTY_NOTICES.md)
[![Platform](https://img.shields.io/badge/platform-Arch%20%7C%20CachyOS-d71921)](#requirements)
[![Rust](https://img.shields.io/badge/core-Rust-orange?logo=rust&logoColor=white)](https://www.rust-lang.org/)
[![X11](https://img.shields.io/badge/display-X11-555555)](#how-it-fits-together)

[Screenshots](#screenshots) · [Install](#install) · [Highlights](#highlights) · [Keys](#keyboard-shortcuts) · [MRX Connect](#mrx-connect) · [Settings](#settings) · [Update](#update-and-remove) · [Troubleshooting](#troubleshooting) · [Development](#development)

</div>

> [!WARNING]
> **MRX is in active development.** The Rust window manager, the IPC layer and the installer have automated tests. The whole desktop (shell visuals, animations, GPU behaviour) is validated by hand on one machine: CachyOS, GT 740 with the nvidia-470xx driver, X11. Keep your current session available as a way back.

---

## Screenshots

![MRX desktop](docs/screenshots/desktop.jpg)

<table>
<tr>
<td width="50%" align="center"><a href="docs/screenshots/app-launcher.jpg"><img src="docs/screenshots/app-launcher.jpg" alt="App launcher"></a><br><sub>App launcher</sub></td>
<td width="50%" align="center"><a href="docs/screenshots/control-centre.jpg"><img src="docs/screenshots/control-centre.jpg" alt="Control centre"></a><br><sub>Control centre</sub></td>
</tr>
<tr>
<td width="50%" align="center"><a href="docs/screenshots/media-panel.jpg"><img src="docs/screenshots/media-panel.jpg" alt="Now-playing panel"></a><br><sub>Now-playing panel</sub></td>
<td width="50%" align="center"><a href="docs/screenshots/essential-space.jpg"><img src="docs/screenshots/essential-space.jpg" alt="Essential Space"></a><br><sub>Essential Space</sub></td>
</tr>
<tr>
<td width="50%" align="center"><a href="docs/screenshots/essential-apps.jpg"><img src="docs/screenshots/essential-apps.jpg" alt="Essential Apps"></a><br><sub>Essential Apps</sub></td>
<td width="50%" align="center"><a href="docs/screenshots/terminal-and-files.jpg"><img src="docs/screenshots/terminal-and-files.jpg" alt="Tiling: files and terminals"></a><br><sub>Tiling: files and terminals</sub></td>
</tr>
<tr>
<td width="50%" align="center"><a href="docs/screenshots/mrx-connect.jpg"><img src="docs/screenshots/mrx-connect.jpg" alt="MRX Connect"></a><br><sub>MRX Connect</sub></td>
<td width="50%" align="center"><a href="docs/screenshots/settings-appearance.jpg"><img src="docs/screenshots/settings-appearance.jpg" alt="Settings"></a><br><sub>Settings</sub></td>
</tr>
<tr>
<td width="50%" align="center"><a href="docs/screenshots/wifi-radar.jpg"><img src="docs/screenshots/wifi-radar.jpg" alt="Wi-Fi radar"></a><br><sub>Wi-Fi radar</sub></td>
<td width="50%" align="center"><a href="docs/screenshots/bluetooth-radar.jpg"><img src="docs/screenshots/bluetooth-radar.jpg" alt="Bluetooth radar"></a><br><sub>Bluetooth radar</sub></td>
</tr>
<tr>
<td width="50%" align="center"><a href="docs/screenshots/session-menu.jpg"><img src="docs/screenshots/session-menu.jpg" alt="Session menu"></a><br><sub>Session menu</sub></td>
</tr>
</table>

---

## Highlights

**Window manager and compositor, one Rust program**
Tiling and floating windows, workspaces per monitor, rounded corners, shadows, blur and open/close animations on X11. Several tiling layouts (dwindle, master-stack and more) and a game mode that gets out of the way.

**A complete shell**
Top bar with workspaces and a screenshot button, control centre (toggles, sliders, media, phone), right rail with now-playing, alerts, clipboard and notes, Essential Space, wallpaper changer, lock screen, session menu, a dock that shows the apps from every workspace, and a full Settings app.

**Notifications done properly**
Grouped by app, with the app's own icon, expandable text, action buttons that reach the app that sent them, Do Not Disturb, per-app clearing and a red count on the bell.

**Radios at a glance**
Wi-Fi and Bluetooth pages show a turning radar. Wi-Fi adds live upload and download packets; a connected Bluetooth device is tied to the centre by its own data link.

**Start and finish screens**
A splash when the session starts and a goodbye before logout, restart or shut down, each with a few different lines. An optional matching login screen (SDDM) is described below.

**MRX Connect, built in**
Your phone in the control centre (name, battery, clipboard, ring) and a full companion app: files, notifications, media, remote input, phone screen mirroring and remote desktop. Source is in [`apps/mrx-connect`](apps/mrx-connect) and is built and installed with MRX.

**Themed apps**
Thunar (details view, thumbnails, archives, terminal-here, send-to-phone), Kate, Firefox, VS Code, VLC, Qt dialogs, kitty, fish, starship and fastfetch share the same palette.

**One installer**
Checks the dependencies, builds everything, installs it in your home directory and applies the themes. It only asks yes or no questions.

---

## Requirements

- Arch Linux or CachyOS, X11 session
- A normal user account with `sudo` (only used by `pacman` for missing packages)
- About 4 GB of free disk space for the build

Other distributions and Wayland are not supported. NVIDIA drivers, kernels and bootloaders are never touched by the installer.

## Install

```bash
git clone https://github.com/manivelx/MRX-Desktop.git
cd MRX-Desktop
./install.sh
```

The installer walks through five steps:

| Step | What happens |
| --- | --- |
| 1. Dependencies | Checks every package MRX needs and lists what is missing. One yes installs them. |
| 2. Build | Builds the window manager, compositor, `mrxctl`, the Qt shell and MRX Connect, unless they are already built. |
| 3. Install | Copies programs, helper scripts, themes and wallpapers into `~/.local`. Replaced files keep one backup. |
| 4. Themes | Applies the MRX look to Thunar, Kate, Firefox, VS Code, VLC, Qt dialogs and the terminal. |
| 5. Optional extras | Separate yes/no questions: the ChatGPT desktop app, Chromium, and the MRX login screen for SDDM (default no, needs `sudo`). |

Then **log out and choose the MRX session**. `./install.sh --yes` answers yes to everything except the login screen, which is never changed unattended. `MRX_SKIP_DEPS=1`, `MRX_NO_BUILD=1` and `MRX_SKIP_THEMES=1` skip a step.

Make sure `~/.local/bin` is in your `PATH` (fish: `fish_add_path ~/.local/bin`).

## Keyboard shortcuts

Every shortcut can be changed in **Settings > Keyboard**, where you can also add your own keys for any app or command.

| Keys | Action |
| --- | --- |
| `Super` (tap) or `Super+Space` | Open or close the launcher |
| `Super+Return` / `Super+T` | Terminal |
| `Super+Q` | Close window |
| `Super+Tab` / `Super+Shift+Tab` | Focus next / previous window |
| `Super+1..9` · `Super+Shift+1..9` | Go to workspace · move window there |
| `Super+Left/Right` | Previous / next workspace (`Shift` takes the window along) |
| `Super+Shift+Space` | Toggle floating |
| `Super+Alt+Space` | Cycle layout |
| `Super+L` | Lock |
| `Super+N` / `Super+Shift+N` | Control centre / notifications |
| `Super+A` | Essential Space |
| `Super+V` | Clipboard history |
| `Super+X` | Session menu |
| `Super+I` | Settings |
| `Super+P` | Displays |
| `Super+/` | Wallpaper changer |
| `Super+B` | btop in a small floating window |
| `Super+E` / `K` / `W` / `C` | Thunar / Kate / Firefox / VS Code |
| `Super+D` | MRX Connect |
| `Super+G` | ChatGPT app (optional) |
| `Super+O` | Chromium (optional) |
| `Super+M` | Spotify in the browser |
| `Super+Shift+S` / `Print` | Screenshot region / screen |
| `Super+Shift+X` | Copy text from the screen (OCR) |
| `Super+Shift+G` | Glyph panel |
| `Super+Shift+C` | Dashboard |
| `Super+Alt+G` | Game mode |
| `Ctrl+Shift+Esc` | Processes |
| Media and volume keys, `Super+Alt+Arrows` | Volume, brightness, play/pause, next, previous |

## MRX Connect

MRX Connect links your Android phone to the desktop. It uses KDE Connect for the connection and adds its own interface in the MRX style.

- **In the control centre:** one row with your phone's name and battery, plus buttons to send the clipboard and ring the phone. With no phone it says *No device connected*.
- **`Super+D`:** opens the full app. Share files, read and answer notifications, control media, use the phone as a mouse and keyboard, browse its storage, mirror its screen and share your own screen.
- **Right-click in Thunar:** *MRX Connect* under *Send To* (works for any paired device, not only phones).
- **Settings:** the *Settings* tab belongs to the device you selected (its plugins, the phone's network watch, unpairing). The *Settings* button at the bottom of the sidebar is for this PC and the app (name shown to other devices, theme, accent, size, animations). `mrx-connect --page appsettings` opens the second one directly.

Everything is installed by `./install.sh` into `~/.local` (no `sudo` for MRX Connect itself). The extra packages it relies on are in the installer's dependency list: `kdeconnect sshfs scrcpy android-tools x11vnc openssl`.

To build or rebuild it on its own:

```bash
scripts/mrx-connect-setup all      # build, then install into ~/.local
scripts/mrx-connect-setup status   # is it installed?
```

Pair the phone once: install **KDE Connect** from the Play Store or F-Droid, put both devices on the same network and accept the request. Screen mirroring needs USB debugging enabled on the phone. See [`apps/mrx-connect/README.md`](apps/mrx-connect/README.md) and [`apps/mrx-connect/docs/INTEGRATION.md`](apps/mrx-connect/docs/INTEGRATION.md) for the details.

## Login screen (optional)

```bash
mrx-login-theme install    # asks for sudo; Orbital from the qylock collection (GPL-3.0), pinned revision
mrx-login-theme preview    # try it in a window
mrx-login-theme remove     # back to your previous SDDM theme
```

It copies one theme to `/usr/share/sddm/themes/mrx-orbital`, makes the end of the log-in animation black so it flows into the MRX splash, and writes `/etc/sddm.conf.d/10-mrx-theme.conf`. It never edits `/etc/sddm.conf`; if that file sets its own theme it takes priority and the script says so. The session itself appears in SDDM as **MRX**.

## Settings

Open it with `Super+I`. The search box finds any setting. Pages:

| Page | What it covers |
| --- | --- |
| Display | Resolution, refresh rate, brightness, night light, scaling |
| Sound | Output device, volume, microphone |
| Network | Wi-Fi networks, Bluetooth devices, your phone. **Advanced** opens inside the same window: addresses, DNS provider, renew connection |
| Windows | Gaps, rounding, animations, layouts, dock, edge panels |
| Keyboard | Every shortcut, with your own additions |
| Appearance | Accent colour, themes, wallpapers |
| System | Startup apps, updates, backups |
| Processes | CPU, memory and kill, like a task manager |

## Update and remove

```bash
mrx-update check      # is there a newer commit?
mrx-update apply      # fast-forward, rebuild, back up old binaries, reinstall
mrx-update rollback   # restore the binaries saved before the last apply
mrx-update auto on    # daily check and apply through a systemd user timer
```

Or use **Settings > System > Update**. Log out and back in afterwards so the new window manager starts.

```bash
./uninstall.sh        # removes the user-scoped install; backups of replaced files are restored
```

## Everyday commands

```fish
mrx-themes                      # re-apply app themes
mrx-thunar                      # re-apply the Thunar setup
mrx-integrations                # optional apps as yes/no questions
mrx-connect-setup all           # rebuild MRX Connect
mrx-login-theme status          # the optional SDDM login screen
scripts/mrx-terminal-setup --apply   # kitty, fish, starship, fastfetch
mrx-diagnose --output ~/mrx-diagnostics.txt
```

## Troubleshooting

| Problem | What to try |
| --- | --- |
| Something looks old after an update | Log out and back in. The window manager and shell only restart with the session. |
| `Super+B` or `Super+D` does nothing | Check `~/.local/bin` is in `PATH`; run `which mrx-connect kitty btop`. |
| Phone says *No device connected* | Pair it in KDE Connect on the phone; both must be on the same network. |
| Bluetooth is slow to connect | Leave the Network page open only when needed; scanning slows connections down. Use **SCAN** manually. |
| A notification says *Graphics are running in software mode* | The shell is drawing with the CPU. Check that your graphics driver is installed and loaded (`mrx-diagnose` lists the renderer); on NVIDIA Kepler cards see [docs/NVIDIA-KEPLER-X11.md](docs/NVIDIA-KEPLER-X11.md). |
| The first MRX Connect start is slow | `MRX_CONNECT_TRACE=1 mrx-connect` prints the time of each stage; send that output with a bug report. |
| MRX will not start | Pick another session at login, then run `mrx-diagnose --output ~/mrx-diagnostics.txt` and read the report. |

Logs and reports live in `~/.cache/mrx/`. The diagnostic report contains no window titles, app names or secrets.

---

## How it fits together

- **Rust owns policy:** window lifecycle, workspaces, monitor assignment, layouts and the authoritative state (`crates/mrx-wm`, `crates/mrx-core`).
- **The compositor** is built into the window manager: XComposite named pixmaps, XDamage and XRender.
- **Qt Quick owns presentation:** bar, panels, dock, lock screen, notifications and Settings (`prototype/qtquick`).
- **A local IPC (protocol v3)** connects them, so the shell reads MRX state instead of guessing. `mrxctl` talks to the same socket.
- **Helper scripts** in `scripts/` (`mrx-network`, `mrx-bluetooth`, `mrx-sound`, ...) do the system work for Settings and the control centre.

More in [Architecture](docs/ARCHITECTURE.md) and [Compositor architecture](docs/COMPOSITOR-ARCHITECTURE.md).

## Project status

| Component | Status |
| --- | --- |
| Window manager, workspaces, layouts | Implemented, tested on Xvfb and Xephyr, in daily use on one machine |
| IPC v3 | Implemented, with subscriptions and health reporting |
| Compositor | XRender path working; GLX acceleration not done |
| Qt shell | Implemented; checked by hand on one machine, no automated UI tests |
| MRX Connect | Integrated; depends on KDE Connect and the phone |
| Installer, updater | Tested in a temporary home directory; not yet on a clean VM |
| Other GPUs and distributions | Not tested |

See [Feature status](docs/FEATURE_STATUS.md), [Validation](docs/VALIDATION.md) and the [Roadmap](ROADMAP.md).

## Development

```bash
./install.sh --install-deps   # only the dependencies
./build.sh                    # format, tests, Clippy, build, static and Xvfb checks
```

Individual checks:

```bash
cargo fmt --all -- --check
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
bash tests/static-check.sh
bash tests/installer-sandbox.sh
bash tests/xvfb-smoke.sh
```

CI validates software behaviour only; it does not establish visual stability or hardware compatibility. See [Building](docs/BUILDING.md) and [Testing](docs/TESTING.md).

### Repository layout

```
crates/            Rust workspace: mrx-wm, mrx-core, mrxctl
prototype/qtquick/ Qt Quick shell (C++ host and QML)
apps/mrx-connect/  MRX Connect phone companion
scripts/           installer helpers, updater, theme and system helpers
config/            default settings, themes, terminal look
session/           session launcher and desktop entry
prototype/qtquick/ the Qt Quick shell (mrx-shell, lock screen)
docs/              architecture, status and testing notes
```

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md), include the commands you ran and their output, add tests for behaviour changes, and say clearly what you could not test. Security reports: [SECURITY.md](SECURITY.md).

## Credits and licence

MRX is inspired by [Nought](https://github.com/0xbbuddha/Nought) (MIT): the terminal settings are adapted from it and its two wallpapers are included with credit. All other MRX code is original. MRX Connect bundles [noVNC](https://github.com/novnc/noVNC) (MPL-2.0 and others, see its licence file).

MRX is MIT licensed. See [LICENSE](LICENSE) and [Third-party notices](THIRD_PARTY_NOTICES.md).
