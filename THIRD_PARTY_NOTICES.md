# Licences and third-party notices

## MRX Desktop

All MRX-authored source code and the original artwork in `assets/` are released under the
MIT licence in `LICENSE` (Copyright (c) 2026 Manivel R and the MRX Desktop contributors).
The code was written for this project; it does not include source files from other desktop
shells or rice projects. Settings and palettes that resemble other projects are plain
configuration values, not copied files.

## Bundled third-party code

| Component | Where | Licence |
|---|---|---|
| noVNC | `apps/mrx-connect/third_party/novnc` | MPL-2.0 for noVNC's own files, with its HTML/CSS/images under more permissive licences, the Orbitron font (SIL OFL-1.1) and the pako library (MIT/Zlib), all as described in `LICENSE.txt` and `vendor/pako/LICENSE` in that folder. Installed as `share/licenses/mrx-connect/LICENSE-noVNC.txt`. |

MRX Connect (`apps/mrx-connect`) is original MRX code (MIT, see `apps/mrx-connect/LICENSE`).
It talks to KDE Connect (`kdeconnectd`) and scrcpy as separate programs and contains none
of their code.

## Rust dependencies

The workspace links crates from crates.io. A `cargo metadata` check of the resolved
dependency tree lists only permissive licences: MIT, Apache-2.0 (also with the LLVM
exception), Unlicense, Unicode-3.0, and one crate that is dual-licensed MIT / Apache-2.0 /
LGPL-2.1-or-later (used under MIT). Regenerate the list before a binary release:

    cargo metadata --format-version 1 | python3 -c "import json,sys,collections as c; m=json.load(sys.stdin); print(c.Counter(p.get('license') for p in m['packages'] if p.get('source')))"

## System libraries

The Qt Quick shell (`mrx-shell`) and MRX Connect link dynamically against Qt 6 (LGPL-3.0 /
GPL / commercial) and other system libraries (PAM, D-Bus, X11, PipeWire and similar) that the
user installs from their distribution. They are not copied into this repository. Release
archives built by `scripts/package-release.sh` contain no Qt libraries.

## Fonts and icons

The only bundled font file is Orbitron inside noVNC (above). The terminal and shell configuration name JetBrainsMono Nerd Font
and Inter, which the user installs separately (OFL-1.1). The MRX logo and icon in `assets/logo`
are original MRX artwork.

## Wallpapers

See `assets/wallpapers/LICENSE`. Only original, code-generated artwork is kept in the repository.

## Rule for new assets

Before adding code, fonts, icons, wallpapers, screenshots, translations or other media, record
its source and licence here. Remove assets whose redistribution rights cannot be established.
