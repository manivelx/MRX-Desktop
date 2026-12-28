#!/usr/bin/env bash
# The camera preview window must carry the title "MRX Camera - <phone>": real scrcpy ignores the window class,
# and mrx-wm floats the window by that title prefix (see tests/wm-camera-xvfb.sh for the WM side).
# Runs on a virtual X display with openbox and xeyes standing in for scrcpy.
# Needs: xvfb, openbox, x11-apps, xdotool, x11-utils.  Usage: tests/test_camera_float.sh [path-to-mrx-connect]
BIN="${1:-$(dirname "$0")/../build/mrx-connect}"; HERE="$(cd "$(dirname "$0")" && pwd)"
export HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME   # a CI runner sets these; tests must not share settings
export QT_QUICK_BACKEND=software PATH="$HERE/fakebin-cam:$HERE/fakebin-x:$PATH" FAKE_LOG="$(mktemp)"
export MRX_V4L2_SYSFS="$HOME/sysv4l" MRX_V4L2_DEVDIR="$HOME/devv4l"
mkdir -p "$MRX_V4L2_SYSFS/video10" "$MRX_V4L2_DEVDIR"; echo "MRX Phone Camera" > "$MRX_V4L2_SYSFS/video10/name"; : > "$MRX_V4L2_DEVDIR/video10"
RES="$(xvfb-run -a -s "-screen 0 1280x800x24" bash -c '
  openbox >/dev/null 2>&1 &
  sleep 1
  "'"$BIN"'" --demo --background --webcam start >"$HOME/app.log" 2>&1 & APP=$!
  for i in $(seq 1 60); do W=$(xdotool search --name "^MRX Camera - " 2>/dev/null | head -1); [ -n "$W" ] && break; sleep 0.3; done
  echo "found=$W"
  [ -n "$W" ] && xdotool getwindowname "$W" | sed "s/^/title=/"
  kill $APP' 2>/dev/null)"
DIAG() { echo "--- app log"; tail -20 "$HOME/app.log" 2>/dev/null; echo "--- fake log"; tail -10 "$FAKE_LOG" 2>/dev/null; echo "--- RES"; echo "$RES"; }
fail=0
chk() { if eval "$2"; then echo "PASS  $1"; else echo "FAIL  $1"; fail=1; fi; }
chk "the camera window opens by default"                         'echo "$RES" | grep -q "^found=[0-9]"'
chk "its title starts with \"MRX Camera - \" (what mrx-wm floats by)" 'echo "$RES" | grep -q "^title=MRX Camera - "'
chk "scrcpy was started with --window-title \"MRX Camera - \""   'grep -q -- "--window-title MRX Camera - " "$FAKE_LOG"'
[ $fail -eq 0 ] || DIAG
exit $fail
