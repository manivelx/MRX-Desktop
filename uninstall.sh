#!/usr/bin/env bash
set -euo pipefail
USER_BIN="${HOME}/.local/bin"
USER_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/mrx"
QS_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/mrx"
SESSION_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/xsessions"
restore_latest_backup() {
  local destination="$1"
  local backups=()
  shopt -s nullglob
  # The single current backup, or the newest of older timestamped ones.
  for candidate in "${destination}.backup" "${destination}.backup."*; do
    if [[ -e "$candidate" ]]; then backups+=( "$candidate" ); fi
  done
  shopt -u nullglob
  if (("${#backups[@]}" == 0)); then
    return 0
  fi
  # Backup names use sortable YYYYMMDD-HHMMSS suffixes.
  local latest="${backups[-1]}"
  mkdir -p "$(dirname -- "$destination")"
  cp -a "$latest" "$destination"
  echo "Restored pre-existing file: $destination"
}

rm -f "$USER_BIN/mrx-wm" "$USER_BIN/mrxctl" "$USER_BIN/mrx-compositor" "$USER_BIN/mrx-session" "$USER_BIN/mrx-wm-supervisor" "$USER_BIN/mrx-diagnose" "$USER_BIN/mrx-shell" "$USER_BIN/mrx-lock" "$USER_BIN/mrx-update" "$USER_BIN/mrx-brightness" "$USER_BIN/mrx-display" "$USER_BIN/mrx-media" "$USER_BIN/mrx-themes" "$USER_BIN/mrx-defaults" "$USER_BIN/mrx-extras" "$USER_BIN/mrx-chatgpt" "$USER_BIN/mrx-connect-setup" "$SESSION_DIR/mrx.desktop"
restore_latest_backup "$USER_BIN/mrx-shell"
rm -f "$USER_BIN/mrx-connect" "$HOME/.local/share/applications/mrx-connect.desktop"
rm -rf "$HOME/.local/share/licenses/mrx-connect"
find "$HOME/.local/share/icons/hicolor" -name 'mrx-connect*' -delete 2>/dev/null || true
restore_latest_backup "$USER_BIN/mrx-wm"
restore_latest_backup "$USER_BIN/mrxctl"
restore_latest_backup "$USER_BIN/mrx-compositor"
restore_latest_backup "$USER_BIN/mrx-session"
restore_latest_backup "$USER_BIN/mrx-wm-supervisor"
rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/mrx/themes" "${XDG_DATA_HOME:-$HOME/.local/share}/mrx/wallpapers"
systemctl --user disable --now mrx-update.timer >/dev/null 2>&1 || true
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/mrx-update.service" "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/mrx-update.timer"
restore_latest_backup "$USER_BIN/mrx-diagnose"
restore_latest_backup "$SESSION_DIR/mrx.desktop"

# Only touch a Quickshell tree that install.sh itself put there.
if [[ -f "$QS_CONFIG/.mrx-installed" ]]; then
  mv "$QS_CONFIG" "${QS_CONFIG}.removed.$(date +%Y%m%d-%H%M%S)"
  restore_latest_backup "$QS_CONFIG"
fi

# The installer never overwrites settings.toml. Keep this
# user-editable configuration directory in place on uninstall.
if [[ -d "$USER_CONFIG" ]]; then
  echo "Preserved user configuration: $USER_CONFIG"
fi

echo "If you manually registered MRX system-wide, remove /usr/share/xsessions/mrx.desktop yourself with sudo."
echo "MRX files removed; pre-existing files restored where backups exist. System-wide sessions and other desktops were not changed."
