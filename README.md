<div align="center">

<img src="assets/logo/mrx-logo.svg" alt="MRX Desktop" width="420">

**A dark, red-and-black desktop for Arch Linux and CachyOS: a Rust X11 window manager with its own compositor and a Qt Quick shell.**

[![CI](https://github.com/manivelx/MRX-Desktop/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/manivelx/MRX-Desktop/actions/workflows/ci.yml)
[![Licenses: MIT + GPL-3.0](https://img.shields.io/badge/licenses-MIT%20%2B%20GPL--3.0-blue)](THIRD_PARTY_NOTICES.md)
[![Platform](https://img.shields.io/badge/platform-Arch%20%7C%20CachyOS-d71921)](#platform)
[![Rust](https://img.shields.io/badge/core-Rust-orange?logo=rust&logoColor=white)](https://www.rust-lang.org/)
[![X11](https://img.shields.io/badge/display-X11-555555)](#architecture)

[Overview](#overview) · [Install](#installation) · [What you get](#what-you-get) · [Keybindings](#keybindings-built-in) · [Features](#features) · [Configuration](#configuration) · [Roadmap](#roadmap)

</div>

> [!WARNING]
> **MRX is still in active development.** The Rust window manager and installer have automated tests, but the whole desktop has only been validated by hand on one machine (CachyOS, GT 740 with the nvidia-470xx driver, X11). Keep your existing session as a recovery path.

## What you get

- **Window manager and compositor in one Rust program** - tiling and floating windows, per-monitor workspaces, rounded corners, shadows, blur and smooth open/close animations on X11.
- **A complete shell** - top bar with workspaces, control centre, right rail with now-playing, alerts, clipboard and notes, Essential Space, wallpaper changer, lock screen, session menu, dock with every running app, and a full **Settings** app.
- **Notifications** grouped by app with icons, expandable text, action buttons that reach the sending app, Do Not Disturb and per-app clearing.
- **MRX Connect** - your phone in the control centre (battery, clipboard, ring) and in Settings > Network, using KDE Connect underneath. `Super+D` opens the MRX Connect app.
- **Themed apps** - Thunar (details view, thumbnails, archive, terminal-here and send-to-phone actions), Kate, Firefox, VS Code, VLC, Qt dialogs, kitty/fish/starship.
- **One installer** that checks, builds, installs and themes everything, and only asks yes or no questions.

---

## Overview

MRX is an experimental desktop-environment project for Arch Linux and CachyOS, currently targeting X11. It is under active development: its window manager, shell integration, graphics path, installer and session behavior are incomplete. The current implementation combines a purpose-built **Rust X11 window manager** with a **Quickshell/QML desktop shell** adapted from end4-pC for X11.

The goal is a keyboard-first desktop with predictable window management, monitor-local workspaces, configurable behavior and a coherent shell experience.

- **Rust owns policy:** window lifecycle, workspaces, monitor assignment, layouts and the authoritative state.
- **Quickshell owns presentation:** panels, bars, controls and desktop interaction.
- **A local IPC contract connects them:** the shell should consume MRX state instead of guessing what another window manager is doing.

The project is developed in public and in phases. Features listed below distinguish implementation from release readiness.

## Development status

MRX is being developed in public, phase by phase. The repository includes implementation work, experiments and automated test coverage; these are not evidence that a complete desktop session is finished. Screenshots are intentionally omitted from this README until they can be captured from a real, working MRX session. Do not interpret design references or imported shell assets as proof of runtime functionality.

## Features

### Window management

- Rust-based X11 window manager with a shared, authoritative window-state model.
- Master/stack, columns and monocle layout geometry.
- Floating behavior for transient and fixed-size clients.
- ICCCM-aware polite close, focus negotiation, urgency and common size hints.
- EWMH desktop metadata, client lists, fullscreen, horizontal/vertical maximize, minimize/restore, ABOVE/BELOW state requests and initial dock handling.
- Per-monitor window assignment and tiling.

### Multi-monitor and workspaces

- RandR 1.5 monitor discovery and topology refresh.
- Monitor-local active workspaces with separate state per output.
- Monitor-targeted workspace IPC and Quickshell workspace-bar routing.
- Client migration when a monitor disappears, with floating-window clamping.
- Initial EWMH dock strut/workarea support.

### Desktop shell

- Quickshell/QML interface adapted from the supplied end4-pC X11 port, with MRX-specific monitor geometry, static wallpaper and screen-recording paths.
- MRX-specific backend for monitor, workspace and window information.
- Compatibility dispatch for a limited, explicit set of supported actions.
- Imported upstream modules remain under audit; unsupported compositor actions are not claimed as implemented.

### MRX shell (Qt Quick, X11)

- Top bar with workspaces, clock, status readings (click for the control centre) and a pinnable right rail: now playing, weather, alerts, clipboard, notes and system.
- Control centre (`Super+N`): quick toggles, usage (CPU, RAM, VRAM, SSD), network, sound and Bluetooth with a radar for nearby devices. Panels drop out of the bar like a notch.
- Media: any MPRIS player (Spotify in Firefox, mpv, ...), including players that start after the shell.
- Essential Space (`Super+A`): notes, screenshots (region, screen, recording), OCR, local-only AI, apps and presets. Screenshots live in the Space feed.
- Clipboard (`Super+V`): the whole copy history, newest first, kept across restarts in `~/.local/share/mrx/clipboard-history.json` (owner-only file, 300 entries; "clear" empties it).
- Wallpaper changer (`Super+/`): coverflow carousel of the bundled wallpapers (generated by `scripts/make-wallpapers.py`), the two Nought wallpapers and anything in `~/Pictures/Wallpapers`.
- Lock screen, session menu (`Super+X`), notifications (`Super+Shift+N`), btop (`Super+B`), process list, display and game helpers, dock.
- Terminal look (kitty, fish, starship, compact fastfetch with the CachyOS mark) from `scripts/mrx-terminal-setup`; app themes (Kate, MRX Connect, Thunar and GTK, Firefox, VS Code, Spicetify) from `scripts/mrx-themes`.

### Developer experience

- `mrxctl` command-line client.
- Standalone `mrx-compositor` binary with compositor-selection ownership, managed-client redirection, named-pixmap capture, damage tracking and an initial XRender output path.
- Versioned local IPC (v3) with request IDs, bounded socket I/O and persistent snapshot subscriptions (`mrxctl subscribe`).
- Typed settings with candidate validation and atomic persistence, plus developer build helpers.
- Automated formatting, tests, Clippy, build, installer sandbox and Xvfb integration.

## Project status

MRX is not a finished desktop environment yet. The table reflects the implementation status rather than marketing completion.

| Component | Status |
|---|---|
| Rust workspace | Builds and passes tests in the recorded CI baseline |
| X11 window manager | Core path implemented; experimental |
| ICCCM/EWMH | Partial; maximize, minimize/restore, initial-state adoption, ABOVE/BELOW stacking and transient/modal focus handling implemented; advanced withdrawal and state-restoration edge cases remain |
| RandR | Discovery, topology refresh and virtual-monitor Xvfb coverage |
| Per-monitor workspaces | Implemented with monitor-aware IPC and shell routing |
| Dock workareas | Initial partial/legacy strut support; complex panel geometry remains |
| IPC | Protocol v3 request/reply, persistent change-only snapshot subscriptions, structured async operation results, health reporting and subscriber backpressure metrics |
| Quickshell/QML | MRX IPC adapter plus X11 wallpaper/recording paths and mocked backend tests; complete shell runtime remains unverified |
| Graphics/compositor | Independent X11 compositor baseline uses XComposite named pixmaps, XDamage and XRender; Xvfb output/lifecycle acceptance passed both Arch and Rust CI jobs in [run #1247](https://github.com/manivelx/MRX-Desktop/actions/runs/47283196218). GLX acceleration, effects, frame pacing and physical hardware acceptance remain pending |
| Installer | Experimental; isolated temporary-home regression tests only |
| NVIDIA 470 / GT 740 | Not tested |

See [Feature status](docs/FEATURE_STATUS.md), [Phase 1 status](docs/PHASE-1-STATUS.md), [Validation](docs/VALIDATION.md) and the [Roadmap](ROADMAP.md).

## Architecture

```text
                    Quickshell / QML
                           │
                    MRX shell adapter
                           │
                  Versioned local IPC
                           │
              ┌────────────┴────────────┐
              │                         │
           mrxctl                 Rust desktop core
                                        │
                                Rust X11 window manager
                                        │
                   ┌────────────────────┼────────────────────┐
                   │                    │                    │
                 ICCCM                 EWMH                 RandR
                   │                    │                    │
                   └────────────────────┼────────────────────┘
                                        │
                                      X11
```

**Design principle:** Rust is the source of truth for window state and window-management policy. QML presents state and sends supported actions through the MRX API. It must not silently issue compositor-specific commands that MRX does not implement.

### Built-in compositor

The window manager contains the compositor (`crates/mrx-wm/src/compositor.rs`, XRender). **Picom is no longer used or installed.** It draws:

- the workspace slide, window open/close and tile glide animations;
- antialiased rounded corners on ordinary windows (`compositor.corner_radius`, default 10; 0 = square);
- soft shadows behind ordinary windows (`compositor.shadows`, default on);
- blur behind translucent windows such as the translucent kitty terminal (`compositor.blur`, default on).

The shell's own panels (popups, rail, dock) draw their own rounding. Change a setting with `mrxctl set compositor.blur false`, then log out and in. A stale `compositor.backend = "picom"` from an old settings file is treated as the built-in compositor. `MRX_COMPOSITOR=off` disables it for a test session.

- It runs on its own thread and X connection, repaints only damaged areas into a back buffer, draws nothing while the screen is idle, hands a full-screen opaque window back to the X server, and paces frames with the Present extension when available. Shadows and blur are built at quarter resolution to stay cheap; blur and shadows apply to resting windows (during an open animation the corners and blur appear when it settles).
- The slide uses `animation.workspace_duration_ms` (default 280 ms) and turns off with `animation.enabled = false`.
- Verified only on Xvfb (software): `tests/wm-compositor-slide.sh` and a rendered screenshot. Frame times, tearing, vsync and CPU/GPU cost on the GT 740 / NVIDIA 470 are **unmeasured**.

### Independent compositor safety

`mrx-compositor` is a separate X11 process; it is not launched automatically by the MRX session or installer. It claims `_NET_WM_CM_Sn`, refuses to start when another compositor owns the selection, and uses XComposite manual redirection plus XDamage/XRender. The current renderer is an initial XRender baseline, not the planned GLX-accelerated production renderer. Do not run it alongside another compositor. Test it in Xvfb first.

## Installation

### Platform

The initial development target is:

- Arch Linux
- CachyOS
- X11
- Stable Rust toolchain
- Quickshell and required Qt/QML modules for the shell

Other distributions, Wayland sessions and GPU configurations are not currently supported claims.

### Install (one command)

```bash
git clone https://github.com/manivelx/MRX-Desktop.git
cd MRX-Desktop
git checkout claude/ui-foundation
./install.sh
```

The installer does everything and only asks **yes or no** questions:

1. **Dependencies** - checks every package MRX needs (build tools, X11, Qt 6, audio, network, Bluetooth, Thunar and its plugins, the core apps, fonts). If something is missing it lists it and asks once; pacman's own menus are answered with sensible defaults. NVIDIA drivers, kernels and bootloaders are never touched.
2. **Build** - builds the window manager, compositor, `mrxctl` and the Qt shell when they are not built yet.
3. **Install** - copies the programs, helpers, themes and wallpapers into your home directory (one backup of each replaced file).
4. **Themes** - applies the MRX look to Thunar, Kate, Firefox, VS Code, VLC, Qt dialogs and the terminal.
5. **Optional apps** - three separate questions: **Spotify with Spicetify**, the **ChatGPT desktop app** (Super+G) and **Chromium** (Super+O). Everything else is a built-in part of MRX and is installed with the dependencies.

Then log out and choose the **MRX** session. Run `./install.sh --yes` to answer yes to everything.

To update later: `mrx-update apply` (or Settings > System > Update), then log out and back in.

### Developer build

```bash
./install.sh --install-deps   # only the dependencies
./build.sh                    # format, test, Clippy, build, static and Xvfb checks
```

See [Building](docs/BUILDING.md).

### Binary release archive

When a versioned GitHub Release is published, download the matching `mrx-desktop-<version>-linux-<arch>.tar.gz` archive and its `.sha256` file from [GitHub Releases](https://github.com/manivelx/MRX-Desktop/releases). Verify the checksum before extracting:

```bash
sha256sum -c mrx-desktop-<version>-linux-<arch>.tar.gz.sha256
tar -xzf mrx-desktop-<version>-linux-<arch>.tar.gz
cd mrx-desktop-<version>-linux-<arch>
./install.sh --install-deps
./install.sh
```

The tag-triggered release workflow publishes archives only when the pushed tag exactly matches the Cargo workspace version. No public binary release is available until that version tag is pushed.

### Remove

Remove the user-scoped installation with:

```bash
./uninstall.sh
```

Set `MRX_SKIP_DEPS=1`, `MRX_NO_BUILD=1` or `MRX_SKIP_THEMES=1` to skip those steps.

> [!CAUTION]
> The installer is still experimental. Its sandbox test uses a temporary home directory; it is not a disposable Arch/CachyOS VM test. Do not use it on your daily driver yet. Keep your current BSPWM session, SDDM theme, Quickshell lock screen and a known recovery path untouched. System-wide session registration is deliberately not automatic.

## Startup diagnostics

If MRX fails to start, the session launcher attempts to save a privacy-conscious report under `~/.cache/mrx/`. After installation, a report can also be generated manually:

```bash
~/.local/bin/mrx-diagnose --output ~/mrx-diagnostics.txt
```

The report includes MRX IPC health, monitor/workspace counts, XRandR topology, relevant process names and the tail of the MRX WM log. It does not include window titles, application names or environment secrets, and it runs without elevated privileges.

## Configuration

MRX reads its own configuration and settings. The live settings surface is still being expanded; not every imported shell setting is backed by a working MRX runtime option.

Useful places to start:

- `config/` — default configuration.
- `session/` — session launcher and desktop entry.
- `shell/services/MRXBackend.qml` — shell-to-WM adapter.
- `docs/BUILDING.md` — build and dependency guidance.

### Keybindings (built in)

| Keys | Action |
| --- | --- |
| `Super+Return` / `Super+T` | Terminal |
| `Super+Space` | Launcher |
| `Super+1..9` / `Super+Shift+1..9` | Go to / move window to workspace |
| `Super+Left` / `Super+Right` | Previous / next workspace (`Shift` moves the window) |
| `Super+Tab` (`Shift`) | Focus next / previous window |
| `Super+Q` | Close window |
| `Super+Shift+Space` | Toggle floating |
| `Super+Alt+Space` | Cycle layout (dwindle, master-stack, ...) |
| `Super+L` | Lock |
| `Super+N` / `Super+Shift+C` | Control centre |
| `Super+A` | Essential Space |
| `Super+V` | Clipboard history |
| `Super+B` | btop in a terminal |
| `Super+Shift+N` | Notifications |
| `Super+X` | Session menu |
| `Super+/` | Wallpaper changer |
| `Super+I` | Settings |
| `Super+P` / `Super+Alt+G` | Displays / game mode |
| `Super+G` | ChatGPT app (optional) |
| `Super+M` | Spotify with Spicetify |
| `Super+E` / `Super+K` / `Super+D` / `Super+W` / `Super+C` / `Super+O` | Thunar / Kate / MRX Connect / Firefox / VS Code / Chromium (optional extra) |
| `Super+Shift+S` / `Print` | Screenshot region / screen |
| `Super+Shift+X` | OCR from screen |
| `Super+Shift+G` | Glyph panel |
| `Ctrl+Shift+Esc` | Processes |
| `Super+W / O / E / K / C / D` | Firefox / Chromium / Thunar / Kate / VS Code / MRX Connect |
| Media and volume keys, `Super+Alt+Arrows` | Volume, brightness, play/pause, next, previous |

### Everyday commands

```fish
mrx-update check            # is there a newer commit on the branch?
mrx-update apply            # fast-forward, rebuild, back up old binaries, reinstall
mrx-update rollback         # restore the binaries saved before the last apply
mrx-update auto on          # daily check and apply through a systemd user timer
scripts/mrx-terminal-setup --apply   # kitty, fish, starship, fastfetch (backs up first)
mrx-themes                  # theme Kate, MRX Connect, Thunar, Firefox, VS Code, Spicetify
mrx-thunar                  # (re)apply the Thunar setup: view, thumbnails, places, right-click actions
mrx-integrations            # the optional apps (Spotify, ChatGPT, Chromium) as yes/no questions
mrx-diagnose --output ~/mrx-diagnostics.txt
```

Chromium is themed through a managed policy; the installer asks before writing it (it needs sudo).

## Development and testing

The automated checks can also be run independently:

```bash
cargo fmt --all -- --check
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cargo build --workspace
bash ./tests/static-check.sh
bash ./tests/installer-sandbox.sh
bash ./tests/xvfb-server-check.sh
bash ./tests/xvfb-smoke.sh
bash ./tests/compositor-xvfb-smoke.sh
bash ./tests/wm-compositor-slide.sh
```

The compiled-WM integration suite exercises virtual RandR monitors, monitor-local workspaces, simultaneous top/vertical docks, dock-removal workarea restoration, ICCCM urgency, transient/modal dialogs, client lifecycle, IPC subscriptions and supervisor recovery. CI runs it on both Xvfb and nested Xephyr; mixed-resolution dock geometry also has unit coverage.

### Latest CI baseline

The CI badge above tracks the default-branch workflow. Exact validation evidence, the tested commit and known limitations are maintained in [Validation](docs/VALIDATION.md). A green CI run does not establish physical hardware compatibility.

CI validates automated software behavior only; it does not establish full visual/interactive shell stability or physical hardware compatibility.

## Roadmap

- **Phase 0 — Foundation:** repository, contributor documentation and CI.
- **Phase 1 — Window manager:** ICCCM/EWMH correctness, RandR, workspaces, layouts and real-client validation.
- **Phase 2 — Desktop core:** IPC events, typed settings, health and recovery.
- **Phase 3 — Graphics:** independent compositor ownership, managed-client capture, damage tracking, XRender correctness baseline, then GLX acceleration and visual effects.
- **Phase 4 — Shell:** complete QML audit, MRX-backed actions, accessibility and visual consistency.
- **Phase 5 — Release:** installer/rollback, VM validation, diagnostics and reproducible artifacts.

Follow the live checklists in [ROADMAP.md](ROADMAP.md). The phases are deliberately not marked complete until their acceptance criteria have evidence.

## Documentation

- [Architecture](docs/ARCHITECTURE.md)
- [Feature status](docs/FEATURE_STATUS.md)
- [Roadmap](ROADMAP.md)
- [Phase 1 status](docs/PHASE-1-STATUS.md)
- [Building](docs/BUILDING.md)
- [Testing](docs/TESTING.md)
- [Validation record](docs/VALIDATION.md)
- [Contributing](CONTRIBUTING.md)
- [Security policy](SECURITY.md)

## Credits and upstream

The shell design and some QML modules/assets are derived from the supplied [end-4 dots-hyprland](https://github.com/end-4/dots-hyprland) project and its X11 adaptation. Preserve the upstream license and attribution notices when modifying imported files. The MRX Rust window manager and integration layers are developed separately.

## Contributing

Contributions are welcome in Rust/X11 protocol correctness, IPC, testing, accessibility, QML integration and documentation.

1. Read [CONTRIBUTING.md](CONTRIBUTING.md).
2. Check the [Roadmap](ROADMAP.md) and [Feature status](docs/FEATURE_STATUS.md).
3. Include the exact commands run and their outputs.
4. Add tests for behavioral changes.
5. Clearly state any runtime or hardware assumptions that remain untested.

## License

Original MRX code outside `shell/` is licensed under MIT. The `shell/` subtree retains the upstream GPL-3.0 terms for end4-pC-derived QML and its modifications. See [LICENSE](LICENSE), [Third-party notices](THIRD_PARTY_NOTICES.md) and [shell/LICENSE](shell/LICENSE).
