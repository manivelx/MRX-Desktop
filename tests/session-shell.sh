#!/usr/bin/env bash
# The session launcher prefers MRX's own shell. Everything it starts is mocked.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home/.local/bin"
mock() {
  printf '#!/bin/sh\n%s\n' "$2" >"$TMP/home/.local/bin/$1"
  chmod +x "$TMP/home/.local/bin/$1"
}
for name in mrx-wm mrxctl picom xss-lock notify-send pgrep; do mock "$name" 'exit 0'; done
mock mrx-wm-supervisor 'exec sleep 5'
mock mrx-shell "echo mrx >>'$TMP/started'"
mock qs "echo quickshell >>'$TMP/started'"
run() {
  : >"$TMP/started"
  HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config" XDG_CACHE_HOME="$TMP/cache" \
    timeout 20 bash "$ROOT/session/mrx-session"
}
run
[[ "$(cat "$TMP/started")" == mrx ]]
MRX_SHELL=quickshell run
[[ "$(cat "$TMP/started")" == quickshell ]]
mock mrx-shell "echo mrx >>'$TMP/started'; exit 1"
if run 2>/dev/null; then echo "FAIL: a failing shell was reported as success" >&2; exit 1; fi
[[ "$(wc -l <"$TMP/started")" -eq 4 ]]
echo "PASS: session starts the MRX shell, honours the Quickshell choice and bounds restarts"
