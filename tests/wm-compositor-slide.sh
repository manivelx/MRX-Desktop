#!/usr/bin/env bash
# Built-in compositor (MRX_COMPOSITOR=mrx) on an isolated Xvfb: windows show, the workspace
# slide is visible mid-way and ends on the right content, and no other compositor is involved.
# Xvfb/software only: says nothing about NVIDIA 470, vsync or tearing.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="${MRX_BIN_DIR:-$ROOT/target/debug}"
for c in Xvfb xdpyinfo cc; do command -v "$c" >/dev/null || { echo "Missing $c" >&2; exit 2; }; done
T="$(mktemp -d "${TMPDIR:-/tmp}/mrx-slide.XXXXXX")"; chmod 700 "$T"
PIDS=()
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; rm -rf "$T"; }
trap cleanup EXIT INT TERM
cc "$ROOT/tests/x11-test-client.c" -o "$T/client" -lX11
cc "$ROOT/tests/x11-root-pixel-check.c" -o "$T/pixel" -lXcomposite -lX11
Xvfb -displayfd 3 -screen 0 1280x720x24 -nolisten tcp -ac >"$T/xvfb.log" 2>&1 3>"$T/display" & PIDS+=($!)
for _ in $(seq 1 50); do [[ -s "$T/display" ]] && break; sleep 0.1; done
export DISPLAY=":$(cat "$T/display")" XDG_RUNTIME_DIR="$T" HOME="$T" XDG_CONFIG_HOME="$T/cfg"
source "$(dirname "${BASH_SOURCE[0]}")/xvfb-randr-fit.sh"
mrx_xvfb_fit_randr_mode
for _ in $(seq 1 50); do xdpyinfo >/dev/null 2>&1 && break; sleep 0.1; done
mkdir -p "$T/cfg/mrx"
printf '[animation]\nworkspace_duration_ms = 1000\n' >"$T/cfg/mrx/settings.toml"
MRX_COMPOSITOR=mrx "$BIN/mrx-wm" >"$T/wm.log" 2>&1 & PIDS+=($!)
for _ in $(seq 1 50); do "$BIN/mrxctl" ping >/dev/null 2>&1 && break; sleep 0.1; done
grep -q "compositor ready" "$T/wm.log" || { cat "$T/wm.log" >&2; echo "FAIL: built-in compositor did not start"; exit 1; }
if [[ -n "${MRX_COMPOSITOR_NO_PRESENT:-}" ]]; then
  grep -Eq "present.*false" "$T/wm.log" || {
    cat "$T/wm.log" >&2
    echo "FAIL: forced timer-fallback test still selected Present" >&2
    exit 1
  }
fi
[[ -e "$T/mrx-compositor.active" ]] || { echo "FAIL: active marker missing"; exit 1; }
"$T/client" slide-test >"$T/id" 2>/dev/null & PIDS+=($!)
sleep 1.5
white() { "$T/pixel" "$1" 360 255 255 255 4 >/dev/null 2>&1; }
dark() { "$T/pixel" "$1" 360 11 11 11 4 >/dev/null 2>&1; }
white 640 || { echo "FAIL: window not composited"; exit 1; }
echo "PASS: window is composited"
"$BIN/mrxctl" workspace 2 >/dev/null
sleep 0.25
white 100 && ! white 1180 || { echo "FAIL: no mid-slide frame (window not partly moved)"; exit 1; }
echo "PASS: window is partly moved during the slide"
sleep 1.3
dark 640 && dark 100 || { echo "FAIL: workspace 2 should be empty after the slide"; exit 1; }
echo "PASS: slide ends on the empty workspace"
"$BIN/mrxctl" workspace 1 >/dev/null
sleep 1.5
white 640 || { echo "FAIL: window did not come back"; exit 1; }
echo "PASS: window returns on workspace 1"
echo "LIMIT: Xvfb only; GLX/NVIDIA 470, vsync, tearing and frame times unvalidated"
