#!/usr/bin/env bash
set -Eeuo pipefail

if [[ -n "${SUDO_USER:-}" ]]; then
    target_user="$SUDO_USER"
    target_home="$(getent passwd "$target_user" | cut -d: -f6)"
else
    target_user="$(id -un)"
    target_home="$HOME"
fi
[[ -n "$target_home" && -d "$target_home" ]] || { echo "Cannot determine target user's home" >&2; exit 1; }

out="$target_home/Downloads/mrx-qtquick-evidence-$(date +%Y%m%d-%H%M%S)"
install -d -m 0755 "$out"
if [[ "$(id -u)" -eq 0 ]]; then chown "$target_user":"$(id -gn "$target_user")" "$out"; fi

capture() {
    local name="$1"; shift
    {
        printf '$'; printf ' %q' "$@"; printf '\n'
        "$@" 2>&1 || true
    } > "$out/$name.txt"
}

{
    echo "MRX Qt Quick hardware evidence"
    echo "Date: $(date --iso-8601=seconds)"
    echo "User: $target_user"
    echo "Output: $out"
    echo
    echo "=== Kernel / OS ==="
    uname -a
    cat /etc/os-release 2>/dev/null || true
    echo
    echo "=== Session ==="
    printf 'XDG_SESSION_TYPE=%s\n' "${XDG_SESSION_TYPE:-unset}"
    printf 'XDG_CURRENT_DESKTOP=%s\n' "${XDG_CURRENT_DESKTOP:-unset}"
    printf 'DISPLAY=%s\n' "${DISPLAY:-unset}"
    printf 'WAYLAND_DISPLAY=%s\n' "${WAYLAND_DISPLAY:-unset}"
    echo
    echo "=== GPU / driver ==="
    lspci -nnk 2>/dev/null | grep -A4 -Ei 'VGA|3D|Display' || true
    cat /proc/driver/nvidia/version 2>/dev/null || true
    nvidia-smi 2>&1 || true
    echo
    echo "=== OpenGL / GLX ==="
    glxinfo -B 2>&1 || true
    echo
    echo "=== Qt packages ==="
    pacman -Q 2>/dev/null | grep -E '^(qt6-|qt[0-9]|xcb-util|libxcb)' || true
    echo
    echo "=== Qt tools ==="
    command -v qmake6 || true
    qmake6 --version 2>&1 || true
    command -v qml6 || true
    command -v qmllint6 || true
    echo
    echo "=== Relevant processes ==="
    pgrep -af 'mrx-qtquick-probe|Xorg|Xephyr|picom|mrx-compositor' || true
} > "$out/system-report.txt" 2>&1

for pid in $(pgrep -x mrx-qtquick-probe 2>/dev/null || true); do
    [[ -r "/proc/$pid/smaps_rollup" ]] && cp "/proc/$pid/smaps_rollup" "$out/probe-$pid-smaps_rollup.txt"
    [[ -r "/proc/$pid/status" ]] && cp "/proc/$pid/status" "$out/probe-$pid-status.txt"
    [[ -r "/proc/$pid/stat" ]] && cp "/proc/$pid/stat" "$out/probe-$pid-stat.txt"
    if command -v ps >/dev/null; then ps -p "$pid" -o pid,ppid,stat,%cpu,%mem,rss,vsz,etime,cmd > "$out/probe-$pid-ps.txt"; fi
done

capture qt-version bash -lc 'qmake6 --version 2>/dev/null || qtpaths6 --qt-version 2>/dev/null || true'
capture glxinfo glxinfo -B
capture nvidia-smi nvidia-smi

echo "Evidence saved to: $out"
echo "Review and redact any private information before sharing."
