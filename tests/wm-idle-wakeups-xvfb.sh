#!/usr/bin/env bash
# An idle window manager must sleep: no polling loop faster than a few wakeups a second.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
start_wm
sleep 3
pid="$(pgrep -n -f "mrx-wm" | head -1)"
switches() { awk '/ctxt_switches/ {s += $2} END {print s}' /proc/"$pid"/status; }
a="$(switches)"; sleep 10; b="$(switches)"
rate=$(( (b - a) / 10 ))
echo "idle wakeups: $rate/s"
(( rate <= 8 )) || fail "the idle window manager woke $rate times a second (limit 8)"
echo "PASS: the idle window manager sleeps ($rate wakeups/s)"
