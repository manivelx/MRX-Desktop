#!/usr/bin/env bash
# The phone-camera self-view (scrcpy, titled "MRX Camera - ...") must float as a mini window,
# using the real mrx-wm on an isolated X server. A scrcpy window with another title, and a
# normal window, must still tile. Uses only Xvfb, python3, cc and the WM's own IPC.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WM="$ROOT/target/debug/mrx-wm"
CTL="$ROOT/target/debug/mrxctl"
for c in Xvfb python3 cc; do
  command -v "$c" >/dev/null 2>&1 || { echo "Missing test dependency: $c" >&2; exit 2; }
done
[[ -x "$WM" && -x "$CTL" ]] || { echo "Missing $WM or $CTL; run cargo build --workspace first." >&2; exit 2; }
RUNTIME="$(mktemp -d "${TMPDIR:-/tmp}/mrx-camera.XXXXXX")"
export XDG_RUNTIME_DIR="$RUNTIME/runtime" MRX_CONFIG_HOME="$RUNTIME/config"
mkdir -p "$XDG_RUNTIME_DIR" "$MRX_CONFIG_HOME"; chmod 700 "$XDG_RUNTIME_DIR"
cc "$ROOT/tests/x11-scrcpy-like-client.c" -o "$RUNTIME/scrcpy-like" -lX11
cc "$ROOT/tests/x11-test-client.c" -o "$RUNTIME/client" -lX11
PIDS=()
cleanup() {
  for p in "${PIDS[@]}" $(cat "$RUNTIME/pids" 2>/dev/null); do kill "$p" 2>/dev/null || true; done
  rm -rf "$RUNTIME"
}
trap cleanup EXIT INT TERM
Xvfb -displayfd 3 -screen 0 1920x1080x24 -nolisten tcp -ac >"$RUNTIME/xvfb.log" 2>&1 3>"$RUNTIME/display" &
PIDS+=($!)
for _ in $(seq 1 50); do [[ -s "$RUNTIME/display" ]] && break; sleep 0.1; done
export DISPLAY=":$(cat "$RUNTIME/display")"
if command -v xdpyinfo >/dev/null 2>&1 && command -v xrandr >/dev/null 2>&1; then
  source "$(dirname "${BASH_SOURCE[0]}")/xvfb-randr-fit.sh"; mrx_xvfb_fit_randr_mode
fi
"$WM" >"$RUNTIME/wm.log" 2>&1 &
PIDS+=($!)
for _ in $(seq 1 50); do "$CTL" ping >/dev/null 2>&1 && break; sleep 0.1; done
"$CTL" ping >/dev/null || { cat "$RUNTIME/wm.log" >&2; exit 1; }
fail() { echo "FAIL: $*" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
field() { "$CTL" snapshot | python3 -c 'import json,sys
d=json.load(sys.stdin); d=d.get("snapshot",d)
w=[w for w in d["windows"] if w["id"]==int(sys.argv[1],0)]
print(w[0][sys.argv[2]] if w else "MISSING")' "$1" "$2"; }
start() { # name cmd... -> id
  local n="$1"; shift
  "$@" >"$RUNTIME/$n.id" 2>"$RUNTIME/$n.err" &
  echo $! >>"$RUNTIME/pids"   # not PIDS+=: this runs in a command substitution subshell
  for _ in $(seq 1 50); do [[ -s "$RUNTIME/$n.id" ]] && break; sleep 0.1; done
  python3 -c 'print(int(open(__import__("sys").argv[1]).read().strip(),16))' "$RUNTIME/$n.id"
}
TILE="$(start tile "$RUNTIME/client" "Normal window" kitty)"; sleep 0.4
OTHER="$(start other "$RUNTIME/scrcpy-like" "scrcpy phone" 1000 400 480 270)"; sleep 0.4
CAM="$(start cam "$RUNTIME/scrcpy-like" "MRX Camera - Fake Phone" 1415 785 480 270)"; sleep 0.6

[[ "$(field "$CAM" floating)" == "True" ]] || fail "camera self-view is tiled (floating=$(field "$CAM" floating))"
[[ "$(field "$TILE" floating)" == "False" ]] || fail "a normal window must still tile"
[[ "$(field "$OTHER" floating)" == "False" ]] || fail "a scrcpy window with another title must still tile"
echo "PASS: camera self-view floats; normal and other scrcpy windows tile"

read -r x y w h <<<"$(field "$CAM" x) $(field "$CAM" y) $(field "$CAM" width) $(field "$CAM" height)"
python3 - "$x" "$y" "$w" "$h" <<'PY'
import sys
x,y,w,h=map(int,sys.argv[1:])
assert w<=768 and h<=432, f"camera window is not mini: {w}x{h}"
assert abs(w*9-h*16)<=16, f"camera window lost its 16:9 shape: {w}x{h}"
assert x>=0 and y>=0 and x+w<=1920 and y+h<=1080, f"camera window off screen: {x},{y} {w}x{h}"
PY
echo "PASS: camera self-view is a mini 16:9 window on screen ($w x $h at $x,$y)"
