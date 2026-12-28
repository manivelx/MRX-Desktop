#!/usr/bin/env bash
# A shell window that is already open when the compositor starts keeps its own look: no
# rounded corners or shadow.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
cc "$ROOT/tests/x11-root-pixel-check.c" -o "$T/pixel" -lXcomposite -lX11
printf '[appearance]\nborder_width = 0\n\n[compositor]\ncorner_radius = 24\n' >"$MRX_CONFIG_HOME/settings.toml"
client shell "MRX test surface" --fixed --at 300 300 400 300; s=$ID
client app "Ordinary window" --fixed --at 900 300 400 300; a=$ID
settle
start_wm
grep -q "compositor ready" "$T/wm.log" || fail "compositor did not start"
sleep 1
corner() { "$T/pixel" $(($(info "$1" 'Absolute upper-left X') + 1)) $(($(info "$1" 'Absolute upper-left Y') + 1)) 255 255 255 3 >/dev/null 2>&1; }
corner "$a" && fail "setup: an ordinary window should have a rounded corner"
corner "$s" || fail "the already open shell window was given rounded corners"
echo "PASS: shell windows open at startup are recognised"
