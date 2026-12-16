#!/usr/bin/env bash
set -Eeuo pipefail

duration=60
label=sample
while (($#)); do
    case "$1" in
        --duration) duration="${2:?missing seconds}"; shift 2 ;;
        --label) label="${2:?missing label}"; shift 2 ;;
        -h|--help)
            echo "Usage: $0 [--duration SECONDS] [--label idle|active|longrun]"
            exit 0
            ;;
        *) echo "Unknown argument: $1" >&2; exit 2 ;;
    esac
done
[[ "$duration" =~ ^[0-9]+$ ]] && ((duration > 0)) || { echo "Duration must be a positive integer" >&2; exit 2; }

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
    echo "=== X11 topology / compositor ==="
    xrandr --verbose 2>&1 || true
    xprop -root _NET_SUPPORTING_WM_CHECK _NET_WM_CM_S0 2>&1 || true
    pgrep -af 'picom|compton|mrx-compositor|kwin_x11|xfwm4' # another compositor here would be a conflict || true
    echo
    echo "=== Qt packages ==="
    pacman -Q 2>/dev/null | grep -E '^(qt6-|libxcb|xcb-util)' || true
    echo
    echo "=== Qt tools ==="
    command -v qmake6 || true
    qmake6 --version 2>&1 || true
    command -v qml6 || true
    command -v qmllint6 || true
} > "$out/system-report.txt" 2>&1

mapfile -t pids < <(pgrep -f '[m]rx-qtquick-probe' 2>/dev/null || true)
(("${#pids[@]}" > 0)) || { echo "mrx-qtquick-probe is not running; start it first." >&2; exit 1; }

csv="$out/performance-$label.csv"
echo "epoch,pid,pss_kb,private_dirty_kb,rss_kb,cpu_percent,gpu_util_percent,gpu_memory_used_mb" > "$csv"
echo "Sampling ${#pids[@]} probe process(es) for $duration seconds ($label)..."
for ((second=0; second<duration; second++)); do
    for pid in "${pids[@]}"; do
        [[ -r "/proc/$pid/smaps_rollup" ]] || continue
        pss="$(awk '/^Pss:/ {print $2}' "/proc/$pid/smaps_rollup" 2>/dev/null || echo 0)"
        dirty="$(awk '/^Private_Dirty:/ {print $2}' "/proc/$pid/smaps_rollup" 2>/dev/null || echo 0)"
        read -r rss cpu < <(ps -p "$pid" -o rss=,%cpu= 2>/dev/null || echo "0 0")
        gpu="$(nvidia-smi --query-gpu=utilization.gpu,memory.used --format=csv,noheader,nounits 2>/dev/null | head -n1 | tr -d ' ' || echo "NA,NA")"
        printf '%s,%s,%s,%s,%s,%s,%s\n' "$(date +%s)" "$pid" "${pss:-0}" "${dirty:-0}" "${rss:-0}" "${cpu:-0}" "$gpu" >> "$csv"
    done
    sleep 1
done

if [[ "$(id -u)" -eq 0 ]]; then chown -R "$target_user":"$(id -gn "$target_user")" "$out"; fi
echo "Evidence saved to: $out"
echo "Run again with --label idle or --label active to capture separate states."
echo "Review and redact private information before sharing."
