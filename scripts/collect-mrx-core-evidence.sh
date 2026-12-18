#!/usr/bin/env bash
# Read-only MRX core/compositor performance capture for a live X11 session.
# Writes one evidence directory; does not restart services or change settings.
set -Eeuo pipefail

duration=30
label=idle
while (($#)); do
    case "$1" in
        --duration) duration="${2:?missing seconds}"; shift 2 ;;
        --label) label="${2:?missing label}"; shift 2 ;;
        -h|--help)
            echo "Usage: bash scripts/collect-mrx-core-evidence.sh [--duration SECONDS] [--label idle|active|longrun]"
            exit 0
            ;;
        *) echo "Unknown argument: $1" >&2; exit 2 ;;
    esac
done
[[ "$duration" =~ ^[0-9]+$ ]] && ((duration > 0 && duration <= 3600)) || {
    echo "Duration must be between 1 and 3600 seconds" >&2
    exit 2
}

[[ "$label" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,31}$ ]] || {
    echo "Label must be 1-32 characters: letters, digits, underscore or hyphen" >&2
    exit 2
}

downloads="$(xdg-user-dir DOWNLOAD 2>/dev/null || true)"
[[ -n "$downloads" && "$downloads" != "$HOME" ]] || downloads="$HOME/Downloads"
final_out="$downloads/mrx-core-evidence-$label-$(date +%Y%m%d-%H%M%S)"
runtime_base="${XDG_RUNTIME_DIR:-/tmp}"
[[ -d "$runtime_base" && -w "$runtime_base" ]] || runtime_base=/tmp
umask 077
out="$(mktemp -d "$runtime_base/mrx-core-evidence-$label.XXXXXX")"
cleanup() { rm -rf "$out"; }
trap cleanup EXIT

repo_root="$(git rev-parse --show-toplevel 2>/dev/null || true)"

system_report="$out/system-report.txt"
process_csv="$out/process-performance.csv"
gpu_csv="$out/gpu-performance.csv"

{
    echo "MRX core performance evidence"
    echo "Date: $(date --iso-8601=seconds)"
    echo "Label: $label"
    echo "Duration: $duration seconds"
    echo "Kernel: $(uname -srmo)"
    [[ -r /etc/os-release ]] && . /etc/os-release && echo "OS: ${PRETTY_NAME:-unknown}"
    echo "User: $(id -un)"
    echo "XDG_SESSION_TYPE=${XDG_SESSION_TYPE:-unset}"
    echo "XDG_CURRENT_DESKTOP=${XDG_CURRENT_DESKTOP:-unset}"
    echo "DISPLAY=${DISPLAY:-unset}"
    echo
    echo "=== Source and binary identity ==="
    if [[ -n "$repo_root" ]]; then
        echo "Source repository: $repo_root"
        echo "Source commit: $(git -C "$repo_root" rev-parse HEAD 2>/dev/null || echo unknown)"
        echo "Source branch: $(git -C "$repo_root" branch --show-current 2>/dev/null || echo unknown)"
        if [[ -z "$(git -C "$repo_root" status --porcelain 2>/dev/null)" ]]; then
            echo "Source worktree: clean"
        else
            echo "Source worktree: dirty"
        fi
    else
        echo "Source repository: not detected (run from the MRX checkout to record its commit)"
    fi
    for tool in mrx-wm mrxctl mrx-shell qs; do
        tool_path="$(command -v "$tool" 2>/dev/null || true)"
        if [[ -n "$tool_path" ]]; then
            echo "$tool executable: $tool_path"
            sha256sum "$tool_path" 2>/dev/null || true
        fi
    done
    for pid in $(pgrep -u "$(id -u)" -x mrx-wm 2>/dev/null || true); do
        exe="$(readlink -f "/proc/$pid/exe" 2>/dev/null || true)"
        echo "Running mrx-wm PID $pid executable: ${exe:-unavailable}"
        [[ -n "$exe" && -f "$exe" ]] && sha256sum "$exe" 2>/dev/null || true
    done
    echo
    echo "=== CPU / memory ==="
    lscpu 2>&1 | grep -E '^(Architecture|CPU\(s\)|Model name|Thread|Core|Socket|CPU max MHz|CPU min MHz):' || true
    free -h 2>&1 || true
    echo
    echo "=== GPU and kernel driver ==="
    lspci -nnk 2>&1 | grep -A4 -Ei 'VGA|3D|Display' || true
    cat /proc/driver/nvidia/version 2>/dev/null || true
    nvidia-smi 2>&1 || true
    echo
    echo "=== OpenGL / GLX renderer ==="
    glxinfo -B 2>&1 || true
    echo
    echo "=== X11 outputs and compositor ownership ==="
    xrandr --listmonitors 2>&1 || true
    xprop -root _NET_SUPPORTING_WM_CHECK 2>&1 || true
    mrxctl compositor-owner 2>&1 || true
    echo
    echo "=== MRX IPC health ==="
    mrxctl health 2>&1 || true
    echo
    echo "=== MRX snapshot summary ==="
    if command -v jq >/dev/null 2>&1; then
        mrxctl snapshot 2>/dev/null | jq '{protocol_version,active_workspace,monitor_count:(.monitors|length),window_count:(.windows|length),notification_count:(.notifications|length)}' 2>&1 || true
    else
        mrxctl snapshot 2>&1 || true
    fi
    echo
    echo "=== Relevant processes at capture start ==="
    ps -u "$(id -un)" -o pid,comm,pcpu,pmem,rss,etime --sort=-pcpu 2>/dev/null |
        grep -E '(^ *PID|mrx-wm|mrx-shell|mrx-qtquick|(^|/)qs$|mrx-compositor)' || true
    echo
    echo "=== Existing compositor statistics ==="
    stats_file="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/mrx-compositor-stats.log"
    if [[ -r "$stats_file" ]]; then tail -100 "$stats_file"; else echo "No compositor stats file. Enable MRX_COMPOSITOR_STATS=1 before starting the WM to collect frame metrics."; fi
    echo
    echo "=== Recent WM log ==="
    tail -100 "${XDG_CACHE_HOME:-$HOME/.cache}/mrx/wm.log" 2>/dev/null || true
    echo
    echo "=== Recent shell performance log ==="
    grep -E 'MRX-PERF|MRX-GL|MRX-RENDERER|WARNING|CRITICAL' "${XDG_CACHE_HOME:-$HOME/.cache}/mrx/shell.log" 2>/dev/null | tail -100 || true
} >"$system_report" 2>&1

hz="$(getconf CLK_TCK)"
page_size="$(getconf PAGESIZE)"
echo "epoch,pid,comm,cpu_percent,rss_kb,pss_kb,private_dirty_kb" >"$process_csv"
echo "epoch,gpu_util_percent,gpu_memory_used_mb,power_watts" >"$gpu_csv"

mapfile -t pids < <(
    {
        pgrep -u "$(id -u)" -x mrx-wm 2>/dev/null || true
        pgrep -u "$(id -u)" -x mrx-wm-supervisor 2>/dev/null || true
        pgrep -u "$(id -u)" -x mrx-shell 2>/dev/null || true
        pgrep -u "$(id -u)" -x qs 2>/dev/null || true
        pgrep -u "$(id -u)" -f '[m]rx-qtquick-probe' 2>/dev/null || true
        pgrep -u "$(id -u)" -f '[m]rx-compositor' 2>/dev/null || true
    } | sort -nu
)

declare -A previous_ticks previous_time
echo "Sampling ${#pids[@]} MRX process(es) for $duration seconds ($label)..."
for ((second=0; second<duration; second++)); do
    now_ns="$(date +%s%N)"
    for pid in "${pids[@]}"; do
        [[ -r "/proc/$pid/stat" ]] || continue
        read -r user_ticks system_ticks rss_pages < <(
            awk '{ sub(/^.*\) /, ""); print $12, $13, $22 }' "/proc/$pid/stat" 2>/dev/null || echo "0 0 0"
        )
        ticks=$((user_ticks + system_ticks))
        rss_kb=$((rss_pages * page_size / 1024))
        pss_kb=0
        private_dirty_kb=0
        if [[ -r "/proc/$pid/smaps_rollup" ]]; then
            read -r pss_kb private_dirty_kb < <(
                awk '/^Pss:/ { pss=$2 } /^Private_Dirty:/ { dirty=$2 } END { print pss+0, dirty+0 }' "/proc/$pid/smaps_rollup"
            )
        fi
        cpu_percent=0
        if [[ -n "${previous_ticks[$pid]:-}" ]]; then
            delta_ticks=$((ticks - previous_ticks[$pid]))
            delta_ns=$((now_ns - previous_time[$pid]))
            if ((delta_ns > 0 && delta_ticks >= 0)); then
                cpu_percent="$(awk -v ticks="$delta_ticks" -v hz="$hz" -v ns="$delta_ns" 'BEGIN { printf "%.2f", (ticks / hz) / (ns / 1000000000) * 100 }')"
            fi
        fi
        comm="$(cat "/proc/$pid/comm" 2>/dev/null || echo unknown)"
        printf '%s,%s,%s,%s,%s,%s,%s\n' "$(date +%s)" "$pid" "$comm" "$cpu_percent" "$rss_kb" "$pss_kb" "$private_dirty_kb" >>"$process_csv"
        previous_ticks[$pid]="$ticks"
        previous_time[$pid]="$now_ns"
    done
    if ((second % 5 == 0)) && command -v nvidia-smi >/dev/null 2>&1; then
        gpu="$(nvidia-smi --query-gpu=utilization.gpu,memory.used --format=csv,noheader,nounits 2>/dev/null | head -n1 | tr -d ' ' || true)"
        power="$(nvidia-smi --query-gpu=power.draw --format=csv,noheader,nounits 2>/dev/null | head -n1 | tr -d ' ' || true)"
        [[ -n "$gpu" ]] || gpu="NA,NA"
        [[ -n "$power" ]] || power="NA"
        printf '%s,%s,%s\n' "$(date +%s)" "$gpu" "$power" >>"$gpu_csv"
    fi
    sleep 1
done

cat >"$out/README.txt" <<EOF
MRX core evidence capture
Label: $label
Duration: $duration seconds

Files:
- system-report.txt: kernel, GPU/driver, GLX renderer, monitors, IPC health and logs
- process-performance.csv: per-process CPU delta, RSS, PSS and private dirty memory
- gpu-performance.csv: NVIDIA utilization, memory and power samples (when nvidia-smi is available)

Capture modes:
- idle: leave the desktop untouched during the sample
- active: perform a repeatable workload (workspace changes, window moves, panel opens)
- longrun: leave the desktop running normally for an extended sample

This capture is read-only. Review and redact private information before sharing.
EOF

# All high-frequency samples were written to the runtime tmpfs. Copy the completed
# evidence bundle to persistent storage exactly once, after sampling has finished.
mkdir -p "$final_out"
cp -a "$out/." "$final_out/"
echo "Evidence saved to: $final_out"
echo "Run separate --label idle and --label active captures for comparison."
