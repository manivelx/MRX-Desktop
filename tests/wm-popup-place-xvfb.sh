#!/usr/bin/env bash
# The shell's popup (class mrx-qtquick-probe, transient for the bar) that moves to another place
# and size while open (control centre to notification panel) must land exactly where it asked,
# not be centred over its parent like an ordinary dialog. Xvfb only.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="${MRX_BIN_DIR:-$ROOT/target/debug}"
for c in Xvfb cc; do command -v "$c" >/dev/null || { echo "Missing $c" >&2; exit 2; }; done
T="$(mktemp -d "${TMPDIR:-/tmp}/mrx-place.XXXXXX")"; chmod 700 "$T"
PIDS=()
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; rm -rf "$T"; }
trap cleanup EXIT INT TERM
cc "$ROOT/tests/x11-popup-jump.c" -o "$T/popup" -lX11
Xvfb -displayfd 3 -screen 0 1280x720x24 -nolisten tcp -ac >"$T/xvfb.log" 2>&1 3>"$T/display" & PIDS+=($!)
for _ in $(seq 1 50); do [[ -s "$T/display" ]] && break; sleep 0.1; done
export DISPLAY=":$(cat "$T/display")" XDG_RUNTIME_DIR="$T" HOME="$T" XDG_CONFIG_HOME="$T/cfg"
MRX_COMPOSITOR=off "$BIN/mrx-wm" >"$T/wm.log" 2>&1 & PIDS+=($!)
for _ in $(seq 1 50); do "$BIN/mrxctl" ping >/dev/null 2>&1 && break; sleep 0.1; done
# Control centre (460x580, right of centre) -> notification panel (360x420, top right).
MANAGED=1 "$T/popup" 760 48 460 580 900 48 360 420 800 >"$T/out" 2>/dev/null & PIDS+=($!)
for _ in $(seq 1 60); do grep -q '^final' "$T/out" 2>/dev/null && break; sleep 0.1; done
line="$(grep '^final' "$T/out" || true)"
echo "popup ended at: ${line:-none}"
[[ "$line" == "final 900 48 360 420" ]] || { echo "FAIL: the popup was not left where it asked (expected final 900 48 360 420)"; exit 1; }
echo "PASS: a shell popup keeps the position it moves to"
