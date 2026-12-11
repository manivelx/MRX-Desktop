#!/usr/bin/env bash
# Install MRX's Arch/CachyOS build and runtime dependencies.
# Deliberately does NOT install, remove, rebuild, or reconfigure graphics drivers.
set -euo pipefail

if ! command -v pacman >/dev/null 2>&1; then
  echo "This dependency installer supports Arch Linux and CachyOS only." >&2
  exit 1
fi

packages=(
  # Rust/C/C++ build toolchain
  base-devel rust cargo git clang cmake ninja pkgconf python
  # X11 server, diagnostics and isolated test servers
  xorg-server xorg-server-xephyr xorg-server-xvfb xorg-xrandr xorg-xprop
  xorg-xwininfo xorg-xinput xorg-xdpyinfo xorg-xset xorg-xsetroot
  xdotool xsettingsd xterm xorg-xmessage xorg-fonts-misc
  # Quickshell / Qt QML frontend (X11/XCB)
  quickshell qt6-base qt6-declarative qt6-svg qt6-5compat qt6-positioning syntax-highlighting gtk4 libadwaita
  libsoup3 libportal-gtk4 cairo dbus dconf pkgconf
  # Compositing and session utilities
  libxcomposite libxdamage libxrender picom xss-lock libnotify xdg-utils xdg-user-dirs xdg-desktop-portal
  xdg-desktop-portal-gtk gammastep
  # Desktop integrations used by the shell
  pipewire pipewire-pulse wireplumber playerctl cava
  libdbusmenu-gtk3 networkmanager bluez bluez-utils upower brightnessctl
  ddcutil gnome-keyring polkit-gnome
  # Helper tools, file manager, media and image utilities
  jq imagemagick ffmpeg matugen feh maim xclip slop
  tesseract tesseract-data-eng translate-shell libqalculate
  thunar eza fish alacritty kitty starship fastfetch coreutils curl wget ripgrep rsync
  # Apps MRX themes (see scripts/mrx-themes). Spicetify is AUR-only and is themed when present.
  kate kdeconnect firefox code python-pillow xdg-utils shared-mime-info
  # Fonts (official repositories only: one unknown name aborts the whole transaction)
  fontconfig ttf-jetbrains-mono-nerd inter-font
  # X11 and software rendering diagnostics
  pciutils kmod mesa-utils
)

printf 'Installing MRX build/runtime dependencies with pacman...\n'
printf 'NVIDIA drivers, kernel packages, bootloader and existing desktop sessions will NOT be changed.\n'

# Ask only for what is not already satisfied. `pacman -T` honours "provides", so
# an installed variant (for example a Picom fork) is never offered for replacement.
# A Picom the user built or installed outside pacman must be left alone: asking
# pacman for "picom" would install the repository package over it.
if command -v picom >/dev/null 2>&1; then
  keep=()
  for name in "${packages[@]}"; do
    [[ "$name" == picom ]] || keep+=("$name")
  done
  packages=("${keep[@]}")
  echo "Picom is already on PATH ($(command -v picom)); it will not be installed or replaced."
fi

status=0
unsatisfied="$(pacman -T "${packages[@]}")" || status=$?
if [[ "$status" != 0 && "$status" != 127 ]]; then
  echo "Could not check installed packages (pacman -T exit $status)." >&2
  exit "$status"
fi
if [[ -z "$unsatisfied" ]]; then
  echo "All dependencies are already installed."
else
  mapfile -t missing <<<"$unsatisfied"
  printf 'Missing packages: %s\n' "${missing[*]}"
  sudo pacman -S --needed "${missing[@]}"
fi

cat <<'MSG'

Dependencies installed.
Next steps:
  1. Run ./check-deps.sh
  2. Run ./build.sh
  3. Run ./tests/xvfb-smoke.sh

Quickshell must provide its X11/XCB backend. The installer does not replace
Quickshell or your NVIDIA driver; it uses the versions already supplied by
Arch/CachyOS repositories.
MSG
