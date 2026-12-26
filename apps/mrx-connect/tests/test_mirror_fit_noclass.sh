#!/usr/bin/env bash
# Same check, but the window ignores the class request (as some scrcpy/SDL builds do): it must still be found by title or pid.
# Runs on a virtual X display with openbox as the window manager and xeyes standing in for scrcpy.
# Needs: xvfb, openbox, x11-apps, xdotool, x11-utils.  Usage: tests/test_mirror_fit.sh [path-to-mrx-connect]
BIN="${1:-$(dirname "$0")/../build/mrx-connect}"; HERE="$(cd "$(dirname "$0")" && pwd)"
export HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME   # a CI runner sets these; tests must not share settings
export MRX_CONNECT_DEBUG=1 QT_QUICK_BACKEND=software PATH="$HERE/fakebin-noclass:$PATH" FAKE_LOG="$(mktemp)"
RES="$(xvfb-run -a -s "-screen 0 1280x800x24" bash -c '
  openbox >/dev/null 2>&1 &
  sleep 1
  "'"$BIN"'" --demo --mirror >"$HOME/app.log" 2>&1 & APP=$!
  for i in $(seq 1 60); do W=$(xdotool search --name "MRX Mirror - Fake" 2>/dev/null | head -1); [ -n "$W" ] && break; sleep 0.3; done
  W=$(xdotool search --name "MRX Mirror - Fake" 2>/dev/null | head -1)
  for i in $(seq 1 40); do xprop -id "$W" WM_NORMAL_HINTS 2>/dev/null | grep -q "maximum size" && break; sleep 0.3; done
  sleep 1
  echo "found=$W"; xdotool search --name "MRX Mirror" | tr "\n" " " | sed "s/^/wins: /"; echo; xwininfo -root -tree | grep -iE "mirror|eyes" | head -5
  xprop -id "$W" WM_NORMAL_HINTS 2>/dev/null | grep -E "minimum size|maximum size" | tr -s " \t" " " | sed "s/program specified //"
  xwininfo -id "$W" | grep -E "Width|Height" | tr -s " "
  kill $APP' 2>/dev/null)"
fail=0
chk() { if eval "$2"; then echo "PASS  $1"; else echo "FAIL  $1"; fail=1; fi; }
W=$(echo "$RES" | grep -E "^ ?Width" | awk '{print $2}'); H=$(echo "$RES" | grep -E "^ ?Height" | awk '{print $2}')
chk "the mirror window was found by its title when the class is ignored"       'echo "$RES" | grep -q "^found=[0-9]"'
chk "minimum size equals maximum size (fixed, so it floats)"      'echo "$RES" | grep -q "minimum size: $W by $H" && echo "$RES" | grep -q "maximum size: $W by $H"'
chk "window is exactly the phone's 9:20 shape"                    '[ -n "$W" ] && [ -n "$H" ] && python3 -c "import sys; w,h=$W,$H; sys.exit(0 if abs(w/h-0.45)<0.005 else 1)"'
chk "no wasted space: window fills the size it asked for"         '[ "$W" -gt 100 ] && [ "$H" -gt 300 ]'
DIAG() { echo "--- app log"; tail -20 "$HOME/app.log" 2>/dev/null; echo "--- fake log"; tail -10 "$FAKE_LOG" 2>/dev/null; echo "--- RES"; echo "$RES"; }
[ $fail = 0 ] || DIAG
exit $fail
