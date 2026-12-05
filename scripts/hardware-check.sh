#!/usr/bin/env bash
# Run from a terminal inside the MRX session. Read-only: it writes one report to
# Downloads and changes no setting, service or system file.
set -u

downloads="$(xdg-user-dir DOWNLOAD 2>/dev/null || true)"
[[ -n "$downloads" && "$downloads" != "$HOME" ]] || downloads="$HOME/Downloads"
mkdir -p "$downloads"
report="$downloads/mrx-hardware-check-$(date +%Y%m%d-%H%M%S).txt"
logs="${XDG_CACHE_HOME:-$HOME/.cache}/mrx"
pass=0 fail=0
summary=()

check() { # name, command...
    local name="$1"; shift
    if "$@" >/dev/null 2>&1; then pass=$((pass+1)); summary+=("PASS  $name")
    else fail=$((fail+1)); summary+=("FAIL  $name"); fi
}
section() { printf '\n== %s ==\n' "$1"; }

check "running inside an MRX session" test "${XDG_CURRENT_DESKTOP:-}" = MRX
check "window manager running" pgrep -u "$(id -u)" -x mrx-wm
check "MRX shell running" pgrep -u "$(id -u)" -x mrx-shell
check "window manager answers" mrxctl ping
check "shell renders with the NVIDIA GPU" grep -Eiq 'MRX-GL.*(nvidia|geforce)' "$logs/shell.log"
for tool in wpctl brightnessctl nmcli bluetoothctl playerctl maim xclip picom; do
    check "$tool installed" command -v "$tool"
done
check "lock script present" test -x "$HOME/.scripts/lock-orbital"

{
    echo "MRX hardware check, $(date -Is)"
    printf '%s\n' "${summary[@]}"
    section "system";   uname -r; grep PRETTY_NAME /etc/os-release
    section "graphics"; lspci -nnk 2>/dev/null | grep -A3 -Ei 'vga|3d'
    glxinfo -B 2>/dev/null; xrandr --current 2>/dev/null
    section "processes (CPU %, memory KiB)"
    ps -o comm=,pcpu=,rss= -C mrx-wm,mrx-shell,picom
    section "health";   mrxctl health 2>&1
    section "settings"; cat "${MRX_CONFIG_HOME:-$HOME/.config/mrx}/settings.toml" 2>/dev/null
    section "shell warnings"; grep -E 'WARNING|CRITICAL|MRX-GL|MRX-RENDERER' "$logs/shell.log" 2>/dev/null | tail -60
    section "window manager log"; tail -60 "$logs/wm.log" 2>/dev/null
    section "check by eye and note here"
    printf '[ ] %s\n' "startup animation played" "no square or black backgrounds behind panels" \
        "Super+Space, D, I, V open their panels" "Super+Return opens a terminal" \
        "Print and Super+Shift+S save screenshots" "volume and brightness change" \
        "Super+L locks and unlocks" "suspend and resume work" "log out returns to SDDM" \
        "restart and shut down work" "your other sessions are unchanged"
} >"$report" 2>&1

printf '%s\n' "${summary[@]}"
printf '\n%d passed, %d failed. Report: %s\n' "$pass" "$fail" "$report"
