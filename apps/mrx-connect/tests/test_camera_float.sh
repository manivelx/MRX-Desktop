#!/usr/bin/env bash
# The camera preview window must come up floating: a small window of the camera's own shape with a fixed size
# (min = max), so a tiling window manager floats it instead of tiling it into the layout.
# Runs on a virtual X display with openbox and xeyes standing in for scrcpy.
# Needs: xvfb, openbox, x11-apps, xdotool, x11-utils.  Usage: tests/test_camera_float.sh [path-to-mrx-connect]
BIN="${1:-$(dirname "$0")/../build/mrx-connect}"; HERE="$(cd "$(dirname "$0")" && pwd)"
export HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
export QT_QUICK_BACKEND=software PATH="$HERE/fakebin-cam:$HERE/fakebin-x:$PATH" FAKE_LOG="$(mktemp)"
export MRX_V4L2_SYSFS="$HOME/sysv4l" MRX_V4L2_DEVDIR="$HOME/devv4l"
mkdir -p "$MRX_V4L2_SYSFS/video10" "$MRX_V4L2_DEVDIR"; echo "MRX Phone Camera" > "$MRX_V4L2_SYSFS/video10/name"; : > "$MRX_V4L2_DEVDIR/video10"
RES="$(xvfb-run -a -s "-screen 0 1280x800x24" bash -c '
  openbox >/dev/null 2>&1 &
  sleep 1
  "'"$BIN"'" --demo --background --webcam start >/dev/null 2>&1 & APP=$!
  for i in $(seq 1 60); do W=$(xdotool search --classname mrx-camera 2>/dev/null | head -1); [ -n "$W" ] && break; sleep 0.3; done
  sleep 2
  W=$(xdotool search --classname mrx-camera 2>/dev/null | head -1)
  echo "found=$W"
  xprop -id "$W" WM_NORMAL_HINTS 2>/dev/null | grep -E "minimum size|maximum size" | tr -s " \t" " " | sed "s/program specified //"
  xwininfo -id "$W" | grep -E "Width|Height" | tr -s " "
  kill $APP' 2>/dev/null)"
fail=0
chk() { if eval "$2"; then echo "PASS  $1"; else echo "FAIL  $1"; fail=1; fi; }
W=$(echo "$RES" | grep -E "^ ?Width" | awk '{print $2}'); H=$(echo "$RES" | grep -E "^ ?Height" | awk '{print $2}')
chk "the camera window opens by default (class mrx-camera)"        'echo "$RES" | grep -q "^found=[0-9]"'
chk "minimum size equals maximum size (fixed, so it floats)"       'echo "$RES" | grep -q "minimum size: $W by $H" && echo "$RES" | grep -q "maximum size: $W by $H"'
chk "window has the camera's 16:9 shape"                           '[ -n "$W" ] && [ -n "$H" ] && python3 -c "import sys; w,h=$W,$H; sys.exit(0 if abs(w/h-16/9)<0.02 else 1)"'
chk "small self-view, not a full-size window"                      '[ -n "$W" ] && [ "$W" -le 640 ] && [ "$W" -ge 200 ]'
exit $fail
