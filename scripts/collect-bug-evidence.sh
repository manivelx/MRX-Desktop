#!/usr/bin/env bash
# Read-only: gathers what is needed to look into the mrx-connect crash and the right-edge close blink.
# Writes ONE text file to your Downloads folder. Changes nothing. Run it right after the problem happened.
set -u
dl="$(xdg-user-dir DOWNLOAD 2>/dev/null || true)"
[[ -n "$dl" && "$dl" != "$HOME" ]] || dl="$HOME/Downloads"
mkdir -p "$dl"
out="$dl/mrx-bug-evidence-$(date +%Y%m%d-%H%M%S).txt"
rt="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
section() { printf '\n===== %s =====\n' "$1"; }
{
  echo "MRX bug evidence, $(date)"
  section "version"
  git -C "$(dirname "$(readlink -f "$0")")/.." log --oneline -3 2>/dev/null
  section "stats switch (file exists = compositor stats on at next login)"
  [[ -e "${XDG_CONFIG_HOME:-$HOME/.config}/mrx/compositor-stats" ]] && echo "ON" || echo "OFF"
  section "compositor stats log (RAM, last 120 lines)"
  tail -n 120 "$rt/mrx-compositor-stats.log" 2>/dev/null || echo "none"
  section "window events with times (resizes, held pictures let go; last 150)"
  grep "^EVENT" "$rt/mrx-compositor-stats.log" 2>/dev/null | tail -n 150 || echo "none"
  section "mrx-connect crashes (coredumpctl)"
  coredumpctl list mrx-connect --no-pager 2>/dev/null | tail -5
  coredumpctl info mrx-connect --no-pager 2>/dev/null | grep -E "Timestamp|Signal|Command Line|Stack trace|#[0-9]+ " | head -40
  section "mrx-wm / mrx-shell / mrx-connect running"
  ps -C mrx-wm,mrx-shell,mrx-connect -o pid,etimes,rss,pcpu,args 2>/dev/null
  section "recent mrx log lines (journal, this boot)"
  journalctl --user -b --no-pager 2>/dev/null | grep -iE "mrx|MRX-" | tail -80
  section "mrx logs in cache"
  for f in "$HOME"/.cache/mrx/*.log; do [[ -f "$f" ]] && { echo "--- $f"; tail -n 40 "$f"; }; done 2>/dev/null
  section "renderer lines"
  journalctl --user -b --no-pager 2>/dev/null | grep -iE "renderer|software|MRX-EDGE|EdgeHost" | tail -20
} > "$out" 2>&1
echo "Saved: $out"
echo "Attach that file to the chat."
