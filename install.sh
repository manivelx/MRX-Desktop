#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "$0")" && pwd)"

UPDATE=${MRX_UPDATE:-0}
for arg in "$@"; do
  case "$arg" in
    --install-deps) exec "$ROOT/scripts/install-deps-arch.sh" ;;
    --update) UPDATE=1 ;;
    --yes|-y) export MRX_ASSUME_YES=1 ;;
    --help|-h)
      cat <<'MSG'
MRX Desktop installer

Usage:
  ./install.sh                 Install MRX for this user (checks dependencies and asks before installing them)
  ./install.sh --yes           Same, answering "yes" to every question
  ./install.sh --update        Update mode used by mrx-update: no optional questions
  ./install.sh --install-deps  Only check and install the build/runtime dependencies
  ./build.sh                   Format, test and build the Rust workspace
  mrx-integrations             Optional app themes, default apps and extras (any time, separately)

The dependency installer never installs or changes NVIDIA drivers, kernels,
bootloaders, BSPWM sessions or the existing lock screen. The optional login screen
(mrx-login-theme) is only installed when you ask for it.
MSG
      exit 0 ;;
    *) echo "Unknown option: $arg (use --help)" >&2; exit 2 ;;
  esac
done
export MRX_UPDATE="$UPDATE"
# shellcheck source=scripts/lib/mrx-ui.sh
. "$ROOT/scripts/lib/mrx-ui.sh"
if [[ "$UPDATE" == 1 ]]; then
  ui_banner "MRX update" "Reinstalling files; optional integrations are not asked again"
  ui_steps 4
else
  ui_banner "MRX Desktop installer" "Dependencies, files, themes and optional extras"
  ui_steps 5
fi

# Packages the desktop needs: everything missing is listed, then you are asked once. Skipped with
# MRX_SKIP_DEPS=1 (isolated tests, packagers). Drivers and kernels are never touched.
ui_step "Dependencies"
if [[ "${MRX_SKIP_DEPS:-0}" != 1 ]] && command -v pacman >/dev/null 2>&1 && [[ -x "$ROOT/scripts/install-deps-arch.sh" ]]; then
  "$ROOT/scripts/install-deps-arch.sh" || { ui_err "Dependencies are missing; install them (or answer yes above) and run ./install.sh again."; exit 1; }
else
  ui_info "Skipped (not Arch/CachyOS, or MRX_SKIP_DEPS=1)."
fi

# Build what is missing (Rust workspace and the Qt shell). A release archive already contains the
# binaries, so nothing is built there. MRX_NO_BUILD=1 skips this (isolated tests, packagers).
ui_step "Building MRX"
need_build=0
[[ -z "${MRX_BIN_DIR:-}" && ! -x "$ROOT/bin/mrx-wm" ]] && {
  [[ -x "$ROOT/target/release/mrx-wm" && -x "$ROOT/target/release/mrxctl" ]] || need_build=1
  [[ -x "$ROOT/build/qtquick-probe/mrx-qtquick-probe" ]] || need_build=1
}
# Binaries from before the last `git pull` would otherwise be installed again. Rebuilding is
# incremental, so it costs seconds when nothing changed.
rebuild=0
[[ -z "${MRX_BIN_DIR:-}" && ! -x "$ROOT/bin/mrx-wm" && "$need_build" == 0 && -d "$ROOT/.git" ]] && command -v cargo >/dev/null 2>&1 && rebuild=1
need_connect=0
[[ -z "${MRX_BIN_DIR:-}" && -d "$ROOT/apps/mrx-connect" && ! -x "$ROOT/build/mrx-connect/mrx-connect" ]] && need_connect=1
if [[ "${MRX_NO_BUILD:-0}" != 1 && "$rebuild" == 1 ]]; then
  ui_run "Bringing the build up to date" bash -c "cd '$ROOT' && cargo build --release --workspace && cmake --build build/qtquick-probe" || exit 1
  [[ -d "$ROOT/apps/mrx-connect" ]] && { ui_run "Building MRX Connect" "$ROOT/scripts/mrx-connect-setup" build || ui_warn "MRX Connect could not be built; the previous copy stays."; }
fi
if [[ "${MRX_NO_BUILD:-0}" == 1 || "$need_build$need_connect" == 00 ]]; then
  [[ "$rebuild" == 1 ]] || ui_info "Binaries are present; nothing to build."
else
 if [[ "$need_build" == 1 ]]; then
  ui_ask "MRX is not built yet. Build it now (a few minutes)?" y || { ui_err "MRX needs to be built; run ./build.sh and then ./install.sh."; exit 1; }
  ui_run "Building the window manager, compositor and mrxctl" bash -c "cd '$ROOT' && cargo build --release --workspace" || exit 1
  ui_run "Configuring the shell" bash -c "cd '$ROOT' && cmake -S prototype/qtquick -B build/qtquick-probe -G Ninja -DCMAKE_BUILD_TYPE=Release" || exit 1
  ui_run "Building the shell" bash -c "cd '$ROOT' && cmake --build build/qtquick-probe" || exit 1
 fi
 if [[ "$need_connect" == 1 ]]; then
  ui_run "Building MRX Connect" "$ROOT/scripts/mrx-connect-setup" build || ui_warn "MRX Connect could not be built; the phone features fall back to KDE Connect."
 fi
fi

ui_step "Installing MRX files"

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

[[ -x "$BIN/mrx-wm" && -x "$BIN/mrxctl" ]] || {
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
    ui_info "backup (one, replaced on update): $backup"
  fi
}
for pair in mrx-wm mrxctl; do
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
install -m755 "$ROOT/session/mrx-session" "$USER_BIN/mrx-session"
install -m755 "$ROOT/session/mrx-wm-supervisor" "$USER_BIN/mrx-wm-supervisor"
install -m755 "$ROOT/scripts/mrx-diagnose.sh" "$USER_BIN/mrx-diagnose"
install -m755 "$ROOT/scripts/mrx-update" "$USER_BIN/mrx-update"
install -m755 "$ROOT/scripts/mrx-brightness" "$USER_BIN/mrx-brightness"
install -m755 "$ROOT/scripts/mrx-display" "$USER_BIN/mrx-display"
for helper in mrx-connect-setup mrx-input mrx-sound mrx-startup mrx-btop mrx-shortcuts mrx-network mrx-phone mrx-bluetooth mrx-thunar mrx-icons mrx-chromium-theme mrx-send mrx-spotify mrx-login-theme; do install -m755 "$ROOT/scripts/$helper" "$USER_BIN/$helper"; done
# MRX Connect (built above) goes into ~/.local with its launcher entry and icons.
if [[ "${MRX_NO_BUILD:-0}" != 1 && -z "${MRX_BIN_DIR:-}" && -x "$ROOT/build/mrx-connect/mrx-connect" ]]; then
  "$ROOT/scripts/mrx-connect-setup" install >/dev/null 2>&1 && ui_ok "MRX Connect installed" || ui_warn "MRX Connect could not be installed (non-fatal)."
fi
install -m755 "$ROOT/scripts/mrx-media" "$USER_BIN/mrx-media"
install -m755 "$ROOT/scripts/mrx-themes" "$USER_BIN/mrx-themes"
install -m755 "$ROOT/scripts/mrx-defaults" "$USER_BIN/mrx-defaults"
install -m755 "$ROOT/scripts/mrx-extras" "$USER_BIN/mrx-extras"
install -m755 "$ROOT/scripts/mrx-chatgpt" "$USER_BIN/mrx-chatgpt"
THEME_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/mrx/themes"
mkdir -p "$THEME_DIR"
for f in "$ROOT"/config/themes/*; do [[ -f "$f" ]] && install -m644 "$f" "$THEME_DIR/$(basename "$f")"; done
# The MRX logo as an app icon, so notifications from MRX itself carry it.
ICON_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps"
if [[ -f "$ROOT/config/terminal/fastfetch/mrx.png" ]]; then
  mkdir -p "$ICON_DIR"
  python3 - "$ROOT/config/terminal/fastfetch/mrx.png" "$ICON_DIR/mrx.png" <<'PY' 2>/dev/null || install -m644 "$ROOT/config/terminal/fastfetch/mrx.png" "$ICON_DIR/mrx.png"
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGBA")
im.thumbnail((256, 256), Image.LANCZOS)
c = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
c.paste(im, ((256 - im.width) // 2, (256 - im.height) // 2), im)
c.save(sys.argv[2])
PY
  cp -f "$ICON_DIR/mrx.png" "$ICON_DIR/mrx-desktop.png"
  command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q -t -f "${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor" 2>/dev/null || true
fi
# Wallpapers for the Super+/ carousel (the two built-in ones are inside the shell).
WALL_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/mrx/wallpapers"
mkdir -p "$WALL_DIR"
for pic in "$ROOT"/assets/wallpapers/*.{jpg,jpeg,png,webp}; do
  [[ "$(basename "$pic")" == manga-* ]] && continue # built into the shell
  [[ -e "$pic" ]] && install -m644 "$pic" "$WALL_DIR/$(basename "$pic")"
done
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
install -m644 "$ROOT/session/systemd/mrx-update.service" "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/mrx-update.service"
install -m644 "$ROOT/session/systemd/mrx-update.timer" "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/mrx-update.timer"
# Remember which checkout to update from; the timer stays off until `mrx-update auto on`.
if [[ ! -e "$USER_CONFIG/update.conf" ]]; then
  printf 'REPO="%s"\nBRANCH="%s"\nAUTO="off"\n' "$ROOT" \
    "$(git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo claude/ui-foundation)" >"$USER_CONFIG/update.conf"
else
  # The file is written once, so it kept the branch of the first install. Follow the branch this
  # checkout is on now, so the updater checks the same place you installed from.
  current_branch="$(git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  if [[ -n "$current_branch" && "$current_branch" != HEAD ]] && ! grep -qx "BRANCH=\"$current_branch\"" "$USER_CONFIG/update.conf"; then
    sed -i -e "s|^BRANCH=.*|BRANCH=\"$current_branch\"|" -e "s|^REPO=.*|REPO=\"$ROOT\"|" "$USER_CONFIG/update.conf"
    echo "Updater now follows branch $current_branch"
  fi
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

# Windows no longer draw a border (it showed as an extra frame around every app): old files
# that still say 2 are switched to 0 once, with one backup.
if [[ ! -e "$USER_CONFIG/.migrated-border" ]]; then
  if grep -qE '^border_width *= *2' "$USER_CONFIG/settings.toml" 2>/dev/null; then
    cp -p "$USER_CONFIG/settings.toml" "$USER_CONFIG/settings.toml.backup"
    sed -i -E 's/^border_width *= *2/border_width = 0/' "$USER_CONFIG/settings.toml"
  fi
  : > "$USER_CONFIG/.migrated-border"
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

# User-level helpers and the launcher entry that gives the Super+B monitor window its icon.
mkdir -p "$HOME/.local/lib/mrx" "${XDG_DATA_HOME:-$HOME/.local/share}/applications"
install -m644 "$ROOT/scripts/lib/mrx-ui.sh" "$HOME/.local/lib/mrx/mrx-ui.sh"
install -m755 "$ROOT/scripts/mrx-integrations" "$USER_BIN/mrx-integrations"
install -m755 "$ROOT/scripts/mrx-terminal-setup" "$USER_BIN/mrx-terminal-setup" 2>/dev/null || true
install -m644 "$ROOT/config/applications/mrx-btop.desktop" "${XDG_DATA_HOME:-$HOME/.local/share}/applications/mrx-btop.desktop"
# MRX Connect is the one phone app: KDE Connect stays as its engine (daemon and file handlers),
# but its own windows are kept out of the app list.
if command -v mrx-connect >/dev/null 2>&1 || [[ -x "$USER_BIN/mrx-connect" || -x "$HOME/.local/bin/mrx-connect" ]]; then
  apps_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  for entry in org.kde.kdeconnect.app org.kde.kdeconnect.sms org.kde.kdeconnect.nonplasma org.kde.kdeconnect-settings; do
    system="/usr/share/applications/$entry.desktop"
    [[ -f "$system" && ! -e "$apps_dir/$entry.desktop" ]] || continue
    { sed -e '/^NoDisplay=/d' -e '/^\[Desktop Entry\]/a NoDisplay=true\nX-MRX=true' "$system"; } >"$apps_dir/$entry.desktop"
  done
fi
# The file manager's "Send To > MRX Connect" (any paired device, not only phones) and KDE's own handler open MRX Connect's picker.
send_entry() { # destination, name, extra lines
  [[ ! -e "$1" ]] || grep -q '^X-MRX=true' "$1" || return 0 # a user's own file is left alone
  mkdir -p "$(dirname "$1")"
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec="%s/mrx-send" %%F\nIcon=mrx-connect\n%bX-MRX=true\n' "$2" "$USER_BIN" "$3" >"$1"
}
if [[ -x "$ROOT/build/mrx-connect/mrx-connect" || -x "$HOME/.local/bin/mrx-connect" ]] || command -v mrx-connect >/dev/null 2>&1; then
  data="${XDG_DATA_HOME:-$HOME/.local/share}"
  send_entry "$data/Thunar/sendto/kdeconnect-thunar.desktop" "MRX Connect" ""
  send_entry "$data/applications/org.kde.kdeconnect.handler.desktop" "MRX Connect" 'NoDisplay=true\nMimeType=x-scheme-handler/tel;x-scheme-handler/sms;\n'
fi

# btop started from the launcher would open a plain terminal that gets tiled. This override of
# btop's own entry starts it the same way Super+B does; a user's own btop.desktop is left alone.
btop_entry="${XDG_DATA_HOME:-$HOME/.local/share}/applications/btop.desktop"
if [[ ! -e "$btop_entry" ]] || grep -q '^X-MRX=true' "$btop_entry"; then
  printf '[Desktop Entry]\nType=Application\nName=btop\nComment=Resource monitor\nExec=mrx-btop\nIcon=btop\nTerminal=false\nCategories=System;Monitor;\nStartupWMClass=mrx-btop\nX-MRX=true\n' >"$btop_entry"
fi
ui_ok "files installed in $USER_BIN"

# Themes and the terminal look are part of MRX and are re-applied quietly on every run. Existing
# files get ONE backup (*.mrx-backup) that the next run replaces.
ui_step "Themes"
if [[ "${MRX_SKIP_THEMES:-0}" != 1 ]]; then
  MRX_THEME_SRC="$THEME_DIR" "$USER_BIN/mrx-themes" || ui_warn "Some app themes could not be applied (non-fatal)."
  [[ -x "$ROOT/scripts/mrx-terminal-setup" ]] && "$ROOT/scripts/mrx-terminal-setup" --apply || true
else
  ui_info "Skipped (MRX_SKIP_THEMES=1)."
fi

# Optional apps (ChatGPT app, Chromium) are offered ONCE as yes/no questions on the
# first install; the core apps came with the dependencies. Updates never ask.
MARK="$USER_CONFIG/.integrations-offered"
if [[ "${MRX_SKIP_THEMES:-0}" != 1 && "$UPDATE" != 1 ]]; then
  ui_step "Apps"
  if [[ -e "$MARK" ]]; then
    ui_info "Offered before. Run mrx-integrations to change them."
  else
    "$USER_BIN/mrx-integrations" ask || true
    : > "$MARK"
  fi
fi

# The login screen is only ever changed when you say yes here (default no, never with --yes,
# because it needs sudo and edits SDDM's configuration). mrx-login-theme does the work and can undo it.
if [[ "$UPDATE" != 1 && "${MRX_ASSUME_YES:-0}" != 1 && "${MRX_SKIP_THEMES:-0}" != 1 ]] \
   && command -v sddm >/dev/null 2>&1 && [[ -x "$USER_BIN/mrx-login-theme" ]] \
   && ! "$USER_BIN/mrx-login-theme" status 2>/dev/null | grep -q '^  Installed'; then
  ui_info "Optional: a matching MRX login screen (the Orbital clock, finishing on black into the MRX splash)."
  if ui_ask "Install it for SDDM? Needs sudo; undo any time with: mrx-login-theme remove" n; then
    "$USER_BIN/mrx-login-theme" install || ui_warn "The login screen was not changed."
  fi
fi

ui_banner "MRX is installed" "Log out and choose the MRX session to try it"
cat <<MSG
  Ensure $USER_BIN is in PATH.
  Optional apps any time:     mrx-integrations
  Brightness of a desktop monitor (DDC/CI), once:   mrx-display ddc-setup
  Your SDDM theme is changed only if you said yes to the login screen (mrx-login-theme remove undoes it).
  Your existing BSPWM session and lock-screen directory were not edited.
MSG
