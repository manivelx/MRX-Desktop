#!/usr/bin/env bash
# Remote desktop test on a virtual X display with a real x11vnc. Needs xvfb, x11vnc, openssl, python3-cryptography-free pycryptodome.
# Usage: tests/test_remote.sh [path-to-mrx-connect]
BIN="${1:-$(dirname "$0")/../build/mrx-connect}"; HERE="$(cd "$(dirname "$0")" && pwd)"
export HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME   # a CI runner sets these; tests must not share settings
export QT_QUICK_BACKEND=software
OUT="$(mktemp)"
xvfb-run -a -s "-screen 0 1280x800x24" bash -c '
  "'"$BIN"'" --demo --share-screen > "'"$OUT"'" 2>"'"$OUT"'.err" & APP=$!
  for i in $(seq 1 60); do grep -q SHARE_URL "'"$OUT"'" && break; sleep 0.3; done
  URL=$(grep SHARE_URL "'"$OUT"'" | cut -d= -f2-); PW=$(grep SHARE_PASSWORD "'"$OUT"'" | cut -d= -f2-)
  if [ -z "$URL" ]; then echo "FAIL  remote desktop did not start: $(cat "'"$OUT"'.err" | head -3)"; kill $APP; exit 1; fi
  python3 "'"$HERE"'/rfb_client.py" "$URL" "$PW"; RC=$?
  # the VNC server must be gone after the app exits
  kill $APP; sleep 1.5
  if pgrep -x x11vnc >/dev/null; then echo "FAIL  x11vnc left running after exit"; RC=1; else echo "PASS  x11vnc stopped with the app"; fi
  exit $RC'
