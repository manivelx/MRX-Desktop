#!/usr/bin/env bash
# Window manager behaviour test on an isolated X server: tiling, click and
# hover focus, raising, moves between workspaces, window class and key bindings.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WM="$ROOT/target/debug/mrx-wm"
CTL="$ROOT/target/debug/mrxctl"
for c in Xvfb xdotool xprop xwininfo python3 cc; do
  command -v "$c" >/dev/null 2>&1 || { echo "Missing test dependency: $c" >&2; exit 2; }
done
RUNTIME="$(mktemp -d "${TMPDIR:-/tmp}/mrx-input.XXXXXX")"
export XDG_RUNTIME_DIR="$RUNTIME/runtime" MRX_CONFIG_HOME="$RUNTIME/config"
mkdir -p "$XDG_RUNTIME_DIR" "$MRX_CONFIG_HOME"; chmod 700 "$XDG_RUNTIME_DIR"
cc "$ROOT/tests/x11-test-client.c" -o "$RUNTIME/client" -lX11
PIDS=()
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; rm -rf "$RUNTIME"; }
trap cleanup EXIT INT TERM
Xvfb -displayfd 3 -screen 0 1920x1080x24 -nolisten tcp -ac >"$RUNTIME/xvfb.log" 2>&1 3>"$RUNTIME/display" &
PIDS+=($!)
for _ in $(seq 1 50); do [[ -s "$RUNTIME/display" ]] && break; sleep 0.1; done
export DISPLAY=":$(cat "$RUNTIME/display")"
source "$(dirname "${BASH_SOURCE[0]}")/xvfb-randr-fit.sh"
mrx_xvfb_fit_randr_mode
"$WM" >"$RUNTIME/wm.log" 2>&1 &
PIDS+=($!)
for _ in $(seq 1 50); do "$CTL" ping >/dev/null 2>&1 && break; sleep 0.1; done
"$CTL" ping >/dev/null || { cat "$RUNTIME/wm.log" >&2; exit 1; }

snap() { "$CTL" snapshot; }
# field WINDOW_ID KEY -> value from the snapshot
field() { snap | python3 -c 'import json,sys
d=json.load(sys.stdin); d=d.get("snapshot",d)
w=[w for w in d["windows"] if w["id"]==int(sys.argv[1],0)]
print(w[0][sys.argv[2]] if w else "MISSING")' "$1" "$2"; }
active() { xprop -root _NET_ACTIVE_WINDOW | awk '{print $NF}' | python3 -c 'import sys;print(int(sys.stdin.read().strip(),16))'; }
fail() { echo "FAIL: $*" >&2; cat "$RUNTIME/wm.log" >&2; exit 1; }
settle() { sleep 0.4; }

start_client() { # title class -> prints id
  "$RUNTIME/client" "$1" "$2" >"$RUNTIME/$3.id" & PIDS+=($!)
  for _ in $(seq 1 50); do [[ -s "$RUNTIME/$3.id" ]] && break; sleep 0.1; done
  python3 -c 'print(int(open(__import__("sys").argv[1]).read().strip(),16))' "$RUNTIME/$3.id"
}
A="$(start_client "Window A" Alacritty a)"; settle
B="$(start_client "Window B" kitty b)"; settle

# The WM records the application class, which the dock uses to find icons.
[[ "$(field "$A" class)" == "Alacritty" ]] || fail "class of window A is '$(field "$A" class)'"
[[ "$(field "$B" class)" == "kitty" ]] || fail "class of window B is '$(field "$B" class)'"
echo "PASS: window class is recorded from WM_CLASS"

# Two tiled windows must not overlap and must both be on screen.
geom() { xwininfo -id "$1" | python3 -c 'import re,sys
t=sys.stdin.read()
g=lambda k:int(re.search(k+r":\s+(-?\d+)",t).group(1))
print(g("Absolute upper-left X"),g("Absolute upper-left Y"),g("Width"),g("Height"))'; }
read -r ax ay aw ah <<<"$(geom "$A")"; read -r bx by bw bh <<<"$(geom "$B")"
python3 - "$ax" "$ay" "$aw" "$ah" "$bx" "$by" "$bw" "$bh" <<'PY'
import sys
ax,ay,aw,ah,bx,by,bw,bh=map(int,sys.argv[1:])
assert aw>100 and ah>100 and bw>100 and bh>100,(aw,ah,bw,bh)
assert ax+aw<=bx or bx+bw<=ax or ay+ah<=by or by+bh<=ay,"tiled windows overlap"
assert min(ax,bx)>=0 and max(ax+aw,bx+bw)<=1920 and max(ay+ah,by+bh)<=1080
PY
echo "PASS: two tiled windows do not overlap and stay on screen"

# Click to focus: clicking window A makes it active, then B.
click_in() { read -r x y w h <<<"$(geom "$1")"; xdotool mousemove $((x+w/2)) $((y+h/2)) click 1; settle; }
click_in "$A"; [[ "$(active)" == "$A" ]] || fail "click did not focus A (active $(active))"
click_in "$B"; [[ "$(active)" == "$B" ]] || fail "click did not focus B (active $(active))"
echo "PASS: click focuses the clicked window"

# Focus follows the pointer by default.
read -r x y w h <<<"$(geom "$A")"; xdotool mousemove $((x+w/2)) $((y+h/2)); settle
[[ "$(active)" == "$A" ]] || fail "hover did not focus A (active $(active))"
echo "PASS: hovering a window focuses it"

# Keyboard: Super+Tab cycles focus, Super+Shift+2 moves the window, Super+2 follows.
xdotool key super+Tab; settle
[[ "$(active)" == "$B" ]] || fail "Super+Tab did not cycle to B (active $(active))"
echo "PASS: Super+Tab cycles focus"
active_ws() { "$CTL" snapshot | python3 -c 'import json,sys;d=json.load(sys.stdin);d=d.get("snapshot",d);print(d["active_workspace"])'; }
xdotool key super+shift+2; settle
[[ "$(field "$B" workspace)" == "2" ]] || fail "Super+Shift+2 left B on workspace $(field "$B" workspace)"
# The view follows the window, and the window must still be managed there.
[[ "$(active_ws)" == "2" ]] || fail "the view did not follow B to workspace 2 (on $(active_ws))"
read -r bx by bw bh <<<"$(geom "$B")"
python3 - "$bw" "$bh" <<'PY'
import sys
w,h=map(int,sys.argv[1:])
assert w>1500 and h>800,f"B should fill workspace 2, got {w}x{h}"
PY
echo "PASS: a window moves to another workspace, the view follows and it tiles there"
xdotool key super+1; settle
[[ "$(active_ws)" == "1" ]] || fail "Super+1 did not return to workspace 1"
read -r ax ay aw ah <<<"$(geom "$A")"
python3 - "$aw" "$ah" <<'PY'
import sys
w,h=map(int,sys.argv[1:])
assert w>1500 and h>800,f"A should fill workspace 1 after B left, got {w}x{h}"
PY
# B must not show on workspace 1 any more.
[[ "$(xwininfo -id "$B" | awk '/Map State/{print $3}')" == "IsUnMapped" ]] || fail "B is still mapped on workspace 1"
echo "PASS: the moved window stays on its workspace and the rest re-tile"

# Floating toggle raises and centres, then tiles again.
xdotool mousemove $((x+w/2)) $((y+h/2)); settle
FID="$(active)"
xdotool key super+shift+space; settle
[[ "$(field "$FID" floating)" == "True" ]] || fail "Super+Shift+Space did not float the window"
xdotool key super+shift+space; settle
[[ "$(field "$FID" floating)" == "False" ]] || fail "second Super+Shift+Space did not tile the window"
echo "PASS: floating toggles on and off"

# Floating move/resize must update the same geometry cache used by IPC snapshots.
xdotool key super+shift+space; settle
[[ "$(field "$FID" floating)" == "True" ]] || fail "could not float the window for geometry-cache checks"
read -r fx fy fw fh <<<"$(geom "$FID")"
xdotool mousemove $((fx+fw/2)) $((fy+fh/2)); settle
xdotool keydown super mousedown 1 mousemove $((fx+fw/2+90)) $((fy+fh/2+60))
sleep 0.1
xdotool mouseup 1 keyup super; settle
read -r fx2 fy2 fw2 fh2 <<<"$(geom "$FID")"
[[ "$(field "$FID" x)" == "$fx2" && "$(field "$FID" y)" == "$fy2" ]] || fail "floating move left stale IPC coordinates"
xdotool mousemove $((fx2+fw2/2)) $((fy2+fh2/2)); settle
xdotool keydown super mousedown 3 mousemove $((fx2+fw2/2+100)) $((fy2+fh2/2+80))
sleep 0.1
xdotool mouseup 3 keyup super; settle
read -r fx3 fy3 fw3 fh3 <<<"$(geom "$FID")"
[[ "$(field "$FID" width)" == "$fw3" && "$(field "$FID" height)" == "$fh3" ]] || fail "floating resize left stale IPC dimensions"
xdotool key super+shift+space; settle
[[ "$(field "$FID" floating)" == "False" ]] || fail "could not restore the test window to tiling"
echo "PASS: floating move and resize keep IPC geometry synchronized"

# A tap of the Super key asks the shell for the launcher; Super+T does not.
before="$(snap | python3 -c 'import json,sys;d=json.load(sys.stdin);d=d.get("snapshot",d);print((d.get("shell_request") or {}).get("serial",0))')"
xdotool keydown super; sleep 0.1; xdotool keyup super; settle
after="$(snap | python3 -c 'import json,sys;d=json.load(sys.stdin);d=d.get("snapshot",d);r=d.get("shell_request") or {};print(r.get("serial",0),r.get("action",""))')"
[[ "$after" == "$((before+1)) launcher" ]] || fail "Super tap gave '$after' (before $before)"
xdotool keydown super; xdotool key x; xdotool keyup super; settle
[[ "$(snap | python3 -c 'import json,sys;d=json.load(sys.stdin);d=d.get("snapshot",d);print((d.get("shell_request") or {}).get("action",""))')" == "session" ]] || fail "Super+X did not request the session menu"
echo "PASS: Super tap opens the launcher and Super+X does not also trigger it"
# Super + left-drag swaps two tiles; Super + right-drag moves the split.
xdotool key super+2; settle; xdotool key super+shift+1; settle
read -r ax ay aw ah <<<"$(geom "$A")"; read -r bx by bw bh <<<"$(geom "$B")"
(( ax < bx )) || fail "expected A left of B before the drag (A $ax, B $bx)"
xdotool mousemove $((ax+aw/2)) $((ay+ah/2)); settle
xdotool keydown super mousedown 1 mousemove $((ax+aw/2+40)) $((ay+ah/2)) mousemove $((bx+bw/2)) $((by+bh/2)) mouseup 1 keyup super; settle
read -r ax2 ay2 aw2 ah2 <<<"$(geom "$A")"; read -r bx2 by2 bw2 bh2 <<<"$(geom "$B")"
(( ax2 > bx2 )) || fail "Super+drag did not swap the tiles (A $ax2, B $bx2)"
echo "PASS: dragging a tile onto another swaps them"
# Subscribe before the resize drag. Keep the pointer button held during the
# pause and require the subscriber to receive the final geometry before release.
DRAG_EVENTS="$RUNTIME/drag-events.jsonl"
"$CTL" subscribe >"$DRAG_EVENTS" 2>"$RUNTIME/drag-subscribe.log" & PIDS+=($!)
DRAG_INITIAL=0
for _ in $(seq 1 30); do
  [[ -s "$DRAG_EVENTS" ]] && { DRAG_INITIAL=1; break; }
  sleep 0.1
done
[[ "$DRAG_INITIAL" == 1 ]] || fail "drag geometry subscription did not emit its initial snapshot"
xdotool mousemove $((bx2+bw2/2)) $((by2+bh2/2)); settle
xdotool keydown super
xdotool mousedown 3
xdotool mousemove $((bx2+bw2/2+120)) $((by2+bh2/2))
sleep 0.2 # Hold the drag still: no further MotionNotify should be needed.
DRAG_PUBLISHED=0
for _ in $(seq 1 30); do
  read -r bx3 by3 bw3 bh3 <<<"$(geom "$B")"
  if (( bw3 > bw2 + 60 )) && python3 - "$DRAG_EVENTS" "$B" "$bw3" <<'PY'
import json, sys
events = []
for line in open(sys.argv[1], encoding="utf-8"):
    try:
        events.append(json.loads(line))
    except json.JSONDecodeError:
        pass
if not events:
    raise SystemExit(1)
window_id, actual_width = int(sys.argv[2]), int(sys.argv[3])
window = next((w for w in events[-1].get("windows", []) if int(w["id"]) == window_id), None)
raise SystemExit(0 if window and int(window["width"]) == actual_width else 1)
PY
  then DRAG_PUBLISHED=1; break; fi
  sleep 0.1
done
[[ "$DRAG_PUBLISHED" == 1 ]] || fail "subscriber did not receive the resized window's final geometry while the drag was paused"
xdotool mouseup 3
xdotool keyup super
settle
kill "$!" 2>/dev/null || true
echo "PASS: Super+right-drag resizes a tile and publishes final geometry while held"
echo "PASS: WM input and tiling behaviour test complete"
