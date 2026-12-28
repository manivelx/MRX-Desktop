#!/usr/bin/env bash
# While the compositor only waits for a client to repaint after a resize, it must sleep.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
start_wm
grep -q "compositor ready" "$T/wm.log" || fail "compositor did not start"
client a "never repaints" --popup --no-background --at 100 100 600 400; settle
# user + system CPU ticks of the compositor thread
ticks() { local t; for t in /proc/"$WM_PID"/task/*; do
  [[ "$(cat "$t/comm")" == mrx-compositor ]] && { sed 's/.*) //' "$t/stat" | awk '{print $12 + $13}'; return; }
done; fail "no compositor thread"; }
before="$(ticks)"
for i in $(seq 1 30); do tell a size $((600 + i % 2 * 100)) 400; sleep 0.3; done
used_ms=$(( ($(ticks) - before) * 1000 / $(getconf CLK_TCK) ))
echo "compositor thread CPU for 30 unpainted resizes: ${used_ms} ms"
(( used_ms < 900 )) || fail "the compositor spins while waiting for a repaint"
echo "PASS: no busy loop while waiting for a client"
