# Shared setup for the WM/compositor regression scripts: one isolated Xvfb and one mrx-wm.
# Source it, optionally write settings or start clients, then call start_wm.
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="${MRX_BIN_DIR:-$ROOT/target/debug}"
CTL="$BIN/mrxctl"
for c in Xvfb cc python3 xdotool xwininfo xprop xrandr; do
  command -v "$c" >/dev/null 2>&1 || { echo "Missing test dependency: $c" >&2; exit 2; }
done
T="$(mktemp -d "${TMPDIR:-/tmp}/mrx-test.XXXXXX")"; chmod 700 "$T"
export XDG_RUNTIME_DIR="$T" HOME="$T" XDG_CONFIG_HOME="$T/cfg" MRX_CONFIG_HOME="$T/cfg/mrx"
mkdir -p "$MRX_CONFIG_HOME"
cc "$ROOT/tests/x11-wm-client.c" -o "$T/client" -lX11
cleanup() { local p; for p in $(cat "$T/pids" 2>/dev/null); do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; rm -rf "$T"; }
trap cleanup EXIT INT TERM
# -noreset: the server must not reset when a short-lived helper is its last client.
Xvfb -displayfd 3 -screen 0 1920x1080x24 -noreset -nolisten tcp -ac >"$T/xvfb.log" 2>&1 3>"$T/display" &
echo $! >>"$T/pids"
for _ in $(seq 1 50); do [[ -s "$T/display" ]] && break; sleep 0.1; done
export DISPLAY=":$(cat "$T/display")"
fail() { echo "FAIL: $*" >&2; cat "$T/wm.log" >&2 2>/dev/null || true; exit 1; }
settle() { sleep 0.5; }
start_wm() {
  "$BIN/mrx-wm" >"$T/wm.log" 2>&1 & WM_PID=$!; echo "$WM_PID" >>"$T/pids"
  for _ in $(seq 1 50); do "$CTL" ping >/dev/null 2>&1 && break; sleep 0.1; done
  "$CTL" ping >/dev/null || fail "mrx-wm did not start"
  sleep 0.4
}
# client NAME ARGS... : starts a window; its id is left in $ID and its command pipe in $T/NAME.in
client() {
  local name="$1"; shift
  mkfifo "$T/$name.in"
  "$T/client" "$@" <>"$T/$name.in" >"$T/$name.id" & echo $! >>"$T/pids"; eval "PID_$name=$!"
  for _ in $(seq 1 50); do [[ -s "$T/$name.id" ]] && break; sleep 0.1; done
  ID="$(cat "$T/$name.id")"
}
tell() { echo "${@:2}" >"$T/$1.in"; }
# field WINDOW_ID KEY: the value in the WM's snapshot
field() { "$CTL" snapshot | python3 -c 'import json,sys
d=json.load(sys.stdin); d=d.get("snapshot",d)
w=[w for w in d["windows"] if w["id"]==int(sys.argv[1])]
print(w[0][sys.argv[2]] if w else "MISSING")' "$1" "$2"; }
active() { local v; v="$(xprop -root _NET_ACTIVE_WINDOW | awk '{print $NF}')"; printf '%d\n' "$v" 2>/dev/null || echo 0; }
# info WINDOW_ID LABEL: one value from xwininfo ("Width", "Border width", "Map State"...)
info() { xwininfo -id "$1" | sed -n "s/^ *$2: *//p"; }
hover() { local x y w h; x="$(info "$1" 'Absolute upper-left X')"; y="$(info "$1" 'Absolute upper-left Y')"
  w="$(info "$1" Width)"; h="$(info "$1" Height)"; xdotool mousemove $((x + w / 2)) $((y + h / 2)); }
