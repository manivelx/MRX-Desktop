#!/usr/bin/env bash
# The file manager must pick up files that appear after the folder was first listed once Reload runs
# (a folder on the phone changes without any notification reaching the PC). Usage: tests/test_fm_reload.sh [binary]
BIN="${1:-$(dirname "$0")/../build/mrx-connect}"
export HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME   # a CI runner sets these; tests must not share settings
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software
P="$(mktemp -d)"; mkdir -p "$P/sdcard"; touch "$P/sdcard/one.txt"
( sleep 4; touch "$P/sdcard/two.txt" "$P/sdcard/three.txt" ) &
OUT="$(MRX_DEMO_MOUNTED=1 MRX_DEMO_MOUNT="$P" MRX_TEST_FM_RELOAD=3500 "$BIN" --demo --page files --snapshot /tmp/fm-reload.png --snapshot-delay 9500 2>&1 | grep "FM count")"; wait
a=$(echo "$OUT" | grep initial | awk '{print $NF}'); b=$(echo "$OUT" | grep after | awk '{print $NF}')
if [ "$a" = "1" ] && [ "$b" = "3" ]; then echo "PASS  Reload shows files added later (1 -> 3 entries)"; exit 0; fi
echo "FAIL  Reload did not show new files (initial=$a after=$b)"; exit 1
