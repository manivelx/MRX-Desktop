#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "$0")" && pwd)"

case "${1:-}" in
  --install-deps)
    exec "$ROOT/scripts/install-deps-arch.sh"
    ;;
  --help|-h)
    cat <<'MSG'
MRX Desktop installer

Usage:
  ./install.sh                 Install already-built MRX files for this user
  ./install.sh --install-deps  Install build/runtime dependencies on Arch/CachyOS
  ./build.sh                   Format, test and build the Rust workspace
  ./tests/xvfb-smoke.sh        Test the WM in an isolated Xvfb server
  ./tests/compositor-xvfb-smoke.sh  Test the compositor in an isolated Xvfb server

The dependency installer never installs or changes NVIDIA drivers, kernels,
bootloaders, SDDM themes, BSPWM sessions or the existing lock screen.
MSG
    exit 0
    ;;
  "") ;;
  *) echo "Unknown option: $1 (use --help)" >&2; exit 2 ;;
esac

# Packages the desktop needs are installed automatically on Arch/CachyOS (compulsory), unless
# MRX_SKIP_DEPS=1 (isolated tests, packagers). Drivers and kernels are never touched.
if [[ "${MRX_SKIP_DEPS:-0}" != 1 ]] && command -v pacman >/dev/null 2>&1 && [[ -x "$ROOT/scripts/install-deps-arch.sh" ]]; then
  echo "Installing the packages MRX needs (pacman asks for your password if something is missing)..."
  "$ROOT/scripts/install-deps-arch.sh" || { echo "Package installation failed; fix it and run ./install.sh again." >&2; exit 1; }
fi

# MRX_BIN_DIR is primarily useful for isolated installer tests and packagers.
BIN="${MRX_BIN_DIR:-$ROOT/target/release}"
if [[ -z "${MRX_BIN_DIR:-}" && ! -x "$BIN/mrx-wm" && -x "$ROOT/bin/mrx-wm" ]]; then
  BIN="$ROOT/bin"
fi
USER_BIN="${HOME}/.local/bin"
USER_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/mrx"
QS_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/mrx"
SESSION_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/xsessions"

# MRX's own shell: built from source, or shipped in a release's bin directory.
SHELL_SRC="${MRX_SHELL_BIN:-$BIN/mrx-shell}"
if [[ -z "${MRX_SHELL_BIN:-}" && -z "${MRX_BIN_DIR:-}" && -x "$ROOT/build/qtquick-probe/mrx-qtquick-probe" ]]; then
  SHELL_SRC="$ROOT/build/qtquick-probe/mrx-qtquick-probe"
fi
if [[ ! -x "$SHELL_SRC" ]] && ! command -v qs >/dev/null 2>&1; then
  echo "No MRX shell found. Run ./build.sh first (dependencies: ./install.sh --install-deps)." >&2
  exit 1
fi

[[ -x "$BIN/mrx-wm" && -x "$BIN/mrxctl" && -x "$BIN/mrx-compositor" ]] || {
  echo "Release binaries are missing. Run ./build.sh first." >&2
  exit 1
}

# Quickshell's X11 frontend needs the XCB QPA plugin. Do not alter global Qt
# plugin paths or replace the user's installed Qt/Quickshell packages.
if [[ "${QT_QPA_PLATFORM:-xcb}" != "xcb" ]]; then
  echo "Warning: QT_QPA_PLATFORM is '${QT_QPA_PLATFORM}', expected xcb for MRX X11." >&2
fi

mkdir -p "$USER_BIN" "$USER_CONFIG" "$SESSION_DIR"

# Keep pre-existing user files recoverable before replacing project-owned paths.
backup_if_different() {
  local source="$1" destination="$2"
  if [[ -e "$destination" ]] && ! cmp -s "$source" "$destination"; then
    # One backup only: the previous one is replaced, so updates do not pile up copies.
    rm -f "${destination}".backup "${destination}".backup.*
    local backup="${destination}.backup"
    cp -a "$destination" "$backup"
    echo "Backed up existing file: $backup"
  fi
}
for pair in mrx-wm mrxctl mrx-compositor; do
  backup_if_different "$BIN/$pair" "$USER_BIN/$pair"
done
if [[ -x "$SHELL_SRC" ]]; then
  backup_if_different "$SHELL_SRC" "$USER_BIN/mrx-shell"
  install -m755 "$SHELL_SRC" "$USER_BIN/mrx-shell"
  # The screen locker is the same program started under another name.
  ln -sf mrx-shell "$USER_BIN/mrx-lock"
else
  echo "Warning: MRX's own shell is not built; the session will fall back to Quickshell." >&2
fi
backup_if_different "$ROOT/session/mrx-session" "$USER_BIN/mrx-session"
backup_if_different "$ROOT/session/mrx-wm-supervisor" "$USER_BIN/mrx-wm-supervisor"
backup_if_different "$ROOT/scripts/mrx-diagnose.sh" "$USER_BIN/mrx-diagnose"
install -m755 "$BIN/mrx-wm" "$USER_BIN/mrx-wm"
install -m755 "$BIN/mrxctl" "$USER_BIN/mrxctl"
install -m755 "$BIN/mrx-compositor" "$USER_BIN/mrx-compositor"
install -m755 "$ROOT/session/mrx-session" "$USER_BIN/mrx-session"
install -m755 "$ROOT/session/mrx-wm-supervisor" "$USER_BIN/mrx-wm-supervisor"
install -m755 "$ROOT/scripts/mrx-diagnose.sh" "$USER_BIN/mrx-diagnose"
install -m755 "$ROOT/scripts/mrx-update" "$USER_BIN/mrx-update"
install -m755 "$ROOT/scripts/mrx-brightness" "$USER_BIN/mrx-brightness"
install -m755 "$ROOT/scripts/mrx-display" "$USER_BIN/mrx-display"
install -m755 "$ROOT/scripts/mrx-media" "$USER_BIN/mrx-media"
install -m755 "$ROOT/scripts/mrx-themes" "$USER_BIN/mrx-themes"
install -m755 "$ROOT/scripts/mrx-defaults" "$USER_BIN/mrx-defaults"
install -m755 "$ROOT/scripts/mrx-extras" "$USER_BIN/mrx-extras"
install -m755 "$ROOT/scripts/mrx-chatgpt" "$USER_BIN/mrx-chatgpt"
THEME_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/mrx/themes"
mkdir -p "$THEME_DIR"
for f in "$ROOT"/config/themes/*; do [[ -f "$f" ]] && install -m644 "$f" "$THEME_DIR/$(basename "$f")"; done
# Wallpapers for the Super+/ carousel (the two built-in ones are inside the shell).
WALL_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/mrx/wallpapers"
mkdir -p "$WALL_DIR"
for pic in "$ROOT"/assets/wallpapers/*.jpg; do
  [[ -e "$pic" ]] && install -m644 "$pic" "$WALL_DIR/$(basename "$pic")"
done
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
install -m644 "$ROOT/session/systemd/mrx-update.service" "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/mrx-update.service"
install -m644 "$ROOT/session/systemd/mrx-update.timer" "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/mrx-update.timer"
# Remember which checkout to update from; the timer stays off until `mrx-update auto on`.
if [[ ! -e "$USER_CONFIG/update.conf" ]]; then
  printf 'REPO="%s"\nBRANCH="%s"\nAUTO="off"\n' "$ROOT" \
    "$(git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo claude/ui-foundation)" >"$USER_CONFIG/update.conf"
fi
[[ -e "$USER_CONFIG/settings.toml" ]] || install -m644 "$ROOT/config/settings.toml" "$USER_CONFIG/settings.toml"
# Compositing is built into mrx-wm; there is no compositor config to install.
# Settings migration, once: the first MRX release shipped focus-follows-pointer off. Hovering a
# window focuses it now, so an old file that still says false is switched on (one backup kept).
if [[ ! -e "$USER_CONFIG/.migrated-focus-follows" ]]; then
  if grep -qE '^focus_follows_pointer *= *false' "$USER_CONFIG/settings.toml" 2>/dev/null; then
    cp -p "$USER_CONFIG/settings.toml" "$USER_CONFIG/settings.toml.backup"
    sed -i -E 's/^focus_follows_pointer *= *false/focus_follows_pointer = true/' "$USER_CONFIG/settings.toml"
  fi
  : > "$USER_CONFIG/.migrated-focus-follows"
fi

# The older Quickshell frontend (adapted from a Hyprland shell) is installed only
# when MRX's own shell is not available, or when explicitly requested.
if [[ ! -x "$SHELL_SRC" || "${MRX_INSTALL_QUICKSHELL:-0}" == 1 ]]; then
  if [[ -d "$QS_CONFIG" ]]; then
    rm -rf "${QS_CONFIG}.backup" "${QS_CONFIG}".backup.*
    cp -a "$QS_CONFIG" "${QS_CONFIG}.backup"
  fi
  mkdir -p "$QS_CONFIG"
  cp -a "$ROOT/shell/." "$QS_CONFIG/"
  : >"$QS_CONFIG/.mrx-installed"
fi

# Display managers do not search ~/.local/bin, so the entry needs absolute paths.
# No TryExec: SDDM checks it as its own user, which cannot look inside a private
# (mode 700) home directory, and would hide the session.
SESSION_ENTRY="$(mktemp)"
trap 'rm -f "$SESSION_ENTRY"' EXIT
# SDDM splits Exec on spaces without removing quotes, so quote only when required.
EXEC_PATH="$USER_BIN/mrx-session"
if [[ "$EXEC_PATH" =~ [^A-Za-z0-9_./+@-] ]]; then
  echo "NOTE: $EXEC_PATH has special characters; SDDM may not be able to start this session." >&2
  EXEC_PATH="\"$EXEC_PATH\""
fi
sed -e "s|^Exec=.*|Exec=$EXEC_PATH|" -e "/^TryExec=/d" \
  "$ROOT/session/mrx.desktop" >"$SESSION_ENTRY"
if [[ -e "$SESSION_DIR/mrx.desktop" ]] && ! cmp -s "$SESSION_ENTRY" "$SESSION_DIR/mrx.desktop"; then
  rm -f "$SESSION_DIR"/mrx.desktop.backup "$SESSION_DIR"/mrx.desktop.backup.*
  cp -a "$SESSION_DIR/mrx.desktop" "$SESSION_DIR/mrx.desktop.backup"
fi
install -m644 "$SESSION_ENTRY" "$SESSION_DIR/mrx.desktop"

# System-wide display-manager registration is deliberately opt-in.
if [[ -d /usr/share/xsessions ]]; then
  echo "To register MRX system-wide in SDDM, run explicitly:"
  echo "  sudo install -Dm644 '$SESSION_DIR/mrx.desktop' /usr/share/xsessions/mrx.desktop"
fi

# App themes and the terminal look. Existing files are backed up first (*.mrx-backup).
if [[ "${MRX_SKIP_THEMES:-0}" != 1 ]]; then
  MRX_THEME_SRC="$THEME_DIR" "$USER_BIN/mrx-themes" || echo "Some app themes could not be applied (non-fatal)."
  [[ -x "$ROOT/scripts/mrx-terminal-setup" ]] && "$ROOT/scripts/mrx-terminal-setup" --apply || true
fi

# Spicetify (Super+M opens Spotify with it) is AUR-only: install it through an AUR helper when
# one exists, then theme it. Without a helper this is skipped with a note.
if [[ "${MRX_SKIP_DEPS:-0}" != 1 ]] && command -v pacman >/dev/null 2>&1; then
  if ! command -v spicetify >/dev/null 2>&1; then
    helper="$(command -v paru || command -v yay || true)"
    if [[ -n "$helper" ]]; then
      echo "Installing Spotify and Spicetify from the AUR with $(basename "$helper")..."
      "$helper" -S --needed spotify spicetify-cli || echo "Spicetify was not installed (non-fatal)."
    else
      echo "Spicetify is AUR-only and no AUR helper (paru or yay) was found; skipping it."
    fi
  fi
  [[ "${MRX_SKIP_THEMES:-0}" != 1 ]] && MRX_THEME_SRC="$THEME_DIR" "$USER_BIN/mrx-themes" >/dev/null 2>&1 || true
fi

# Thunar, Kate, KDE Connect and Firefox become the default apps; the optional extras
# (ChatGPT window, Chromium) are offered last.
if [[ "${MRX_SKIP_THEMES:-0}" != 1 ]]; then
  "$USER_BIN/mrx-defaults" || true
  "$USER_BIN/mrx-extras" || true
fi

cat <<MSG
MRX user files installed.
Ensure $USER_BIN is in PATH.
Build validation commands: cargo test --workspace and ./tests/xvfb-smoke.sh.
Your existing BSPWM session, SDDM theme and lock-screen directory were not edited.
MSG
