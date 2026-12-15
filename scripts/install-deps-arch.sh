#!/usr/bin/env bash
# Install MRX's Arch/CachyOS build and runtime dependencies, asking first.
#   install-deps-arch.sh            show what is missing, ask once, install it
#   install-deps-arch.sh --yes      do not ask
#   install-deps-arch.sh --check    only report; exit 1 when something required is missing
# Deliberately does NOT install, remove, rebuild, or reconfigure graphics drivers, kernels,
# bootloaders or desktop sessions.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/mrx-ui.sh
. "$ROOT/scripts/lib/mrx-ui.sh"

check_only=0
for arg in "$@"; do
  case "$arg" in
    --yes|-y) MRX_ASSUME_YES=1 ;;
    --check) check_only=1 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done
export MRX_ASSUME_YES="${MRX_ASSUME_YES:-0}"

if ! command -v pacman >/dev/null 2>&1; then
  ui_err "This dependency installer supports Arch Linux and CachyOS only."
  exit 1
fi

# name|description|packages (official repositories only: one unknown name aborts pacman)
groups=(
  "Build tools|Rust, C++, CMake and friends to build MRX|base-devel rust cargo git clang cmake ninja pkgconf python"
  "X11 session|X server, xrandr/xinput tools, test servers|xorg-server xorg-server-xephyr xorg-server-xvfb xorg-xrandr xorg-xprop xorg-xwininfo xorg-xinput xorg-xdpyinfo xorg-xset xorg-xsetroot xdotool xsettingsd xterm xorg-xmessage xorg-fonts-misc"
  "Qt shell|Qt 6 / QML runtime for the MRX shell|quickshell qt6-base qt6-declarative qt6-svg qt6-5compat qt6-positioning syntax-highlighting gtk4 libadwaita libsoup3 libportal-gtk4 cairo dbus dconf"
  "Session services|compositing libraries, lock/idle, portals, notifications|libxcomposite libxdamage libxrender xss-lock libnotify xdg-utils xdg-user-dirs xdg-desktop-portal xdg-desktop-portal-gtk gammastep"
  "Hardware|audio, network, Bluetooth, power, brightness|pipewire pipewire-pulse wireplumber playerctl cava libdbusmenu-gtk3 networkmanager nm-connection-editor bluez bluez-utils rfkill upower brightnessctl gnome-keyring polkit-gnome"
  "Monitor control|brightness through the monitor itself (DDC/CI)|ddcutil i2c-tools"
  "Tools|screenshots, OCR, images, shells and prompt|jq imagemagick ffmpeg matugen feh maim xclip slop tesseract tesseract-data-eng translate-shell libqalculate eza fish alacritty kitty starship fastfetch coreutils curl wget ripgrep rsync btop"
  "Core apps|file manager, editor, Firefox, VS Code, VLC, phone link (MRX Connect uses KDE Connect underneath)|thunar kate kdeconnect firefox code vlc python-pillow shared-mime-info qt5ct qt6ct papirus-icon-theme"
  "MRX Connect|phone link, file sharing, screen mirroring and remote desktop|kdeconnect sshfs scrcpy android-tools x11vnc openssl qt6-base qt6-declarative"
  "Files|Thunar extras: archives, thumbnails, phone and USB drives, network shares|thunar-archive-plugin thunar-volman thunar-media-tags-plugin tumbler ffmpegthumbnailer gvfs gvfs-mtp gvfs-smb gvfs-afc file-roller gthumb udisks2 zip unzip p7zip libarchive"
  "Fonts|icons and text|fontconfig ttf-jetbrains-mono-nerd inter-font"
  "Diagnostics|hardware and rendering checks|pciutils kmod mesa-utils"
)

ui_step "Checking what is installed"
declare -a todo_names=() todo_pkgs=()
total_missing=0
for g in "${groups[@]}"; do
  IFS='|' read -r gname gdesc gpkgs <<<"$g"
  # shellcheck disable=SC2086
  status=0; unsatisfied="$(pacman -T $gpkgs)" || status=$?
  if [[ "$status" != 0 && "$status" != 127 ]]; then ui_err "Could not check packages (pacman -T exit $status)."; exit "$status"; fi
  if [[ -z "$unsatisfied" ]]; then
    ui_ok "$(printf '%-18s' "$gname") ${C_DIM}all installed${C_OFF}"
  else
    mapfile -t miss <<<"$unsatisfied"
    ui_warn "$(printf '%-18s' "$gname") missing ${#miss[@]}: ${miss[*]}"
    todo_names+=("$gname"); todo_pkgs+=("${miss[@]}"); total_missing=$((total_missing + ${#miss[@]}))
  fi
done

if [[ "$total_missing" -eq 0 ]]; then
  ui_ok "Everything MRX needs is already installed."
  exit 0
fi
[[ "$check_only" == 1 ]] && { ui_warn "$total_missing package(s) missing."; exit 1; }

printf '\n'
ui_info "$total_missing package(s) are missing (${todo_names[*]})."
ui_info "They come from the official Arch/CachyOS repositories. MRX picks the defaults itself, so there are no menus - only this question."
ui_info "NVIDIA drivers, kernels, the bootloader and your other sessions are not touched."
if ! ui_ask "Install these $total_missing packages now?" y; then
  ui_warn "Skipped. MRX may not build or run until they are installed: sudo pacman -S --needed ${todo_pkgs[*]}"
  exit 1
fi

# Names that do not exist in the repositories are dropped (and reported) so one stale name
# cannot abort the whole transaction.
declare -a install_pkgs=() unknown=()
for p in "${todo_pkgs[@]}"; do
  if pacman -Si "$p" >/dev/null 2>&1 || pacman -Sgq "$p" >/dev/null 2>&1; then install_pkgs+=("$p"); else unknown+=("$p"); fi
done
[[ ${#unknown[@]} -gt 0 ]] && ui_warn "Not in your repositories, skipped: ${unknown[*]}"

if [[ ${#install_pkgs[@]} -gt 0 ]]; then
  # pacman needs the terminal for sudo's password prompt, so it runs without the spinner.
  sudo pacman -S --needed --noconfirm "${install_pkgs[@]}" || { ui_err "pacman failed; fix the error above and run the installer again."; exit 1; }
fi
ui_ok "Dependencies installed."
