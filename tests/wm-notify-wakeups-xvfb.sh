#!/usr/bin/env bash
# The notification thread must sleep while idle, and still expire what it is given.
set -euo pipefail
command -v gdbus >/dev/null && command -v dbus-run-session >/dev/null || { echo "SKIP: needs gdbus and dbus-run-session"; exit 0; }
[[ -n "${MRX_NOTIFY_BUS:-}" ]] || exec env MRX_NOTIFY_BUS=1 dbus-run-session -- bash "$0"
BUS="$DBUS_SESSION_BUS_ADDRESS"
source "$(dirname "$0")/wm-test-lib.sh"
export DBUS_SESSION_BUS_ADDRESS="$BUS"

start_wm
sleep 1
switches() { for t in /proc/$WM_PID/task/*; do echo "${t##*/} $(awk '/^voluntary_ctxt/{print $2}' "$t/status")"; done; }
switches | sort >"$T/before"
sleep 5
switches | sort >"$T/after"
worst=$(join "$T/before" "$T/after" | awk '{d=$3-$2; if (d>m) m=d} END {print m+0}')
(( worst < 25 )) || { echo "FAIL: a thread woke $worst times in 5 idle seconds"; exit 1; }
dbus-monitor "type='signal',member='NotificationClosed'" >"$T/signals" & MON=$!
sleep 0.5
gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
    --method org.freedesktop.Notifications.Notify app 0 "" title body "[]" "{}" 500 >/dev/null
sleep 2
kill "$MON"
grep -q NotificationClosed "$T/signals" || { echo "FAIL: the notification did not expire"; exit 1; }
echo "PASS: notification thread sleeps until there is work"
