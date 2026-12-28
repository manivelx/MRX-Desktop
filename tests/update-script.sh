#!/usr/bin/env bash
# mrx-update check/status against a throwaway local remote; no network, no build.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config" XDG_STATE_HOME="$TMP/home/.state" XDG_DATA_HOME="$TMP/home/.data"
mkdir -p "$HOME" "$XDG_CONFIG_HOME/mrx"
git init -q --bare "$TMP/remote.git"
git clone -q "$TMP/remote.git" "$TMP/work" 2>/dev/null
cd "$TMP/work"; git checkout -q -b main
git -c user.email=t@t -c user.name=t commit -q --allow-empty -m one; git push -q origin main
printf 'REPO="%s"\nBRANCH="main"\nAUTO="off"\n' "$TMP/work" >"$XDG_CONFIG_HOME/mrx/update.conf"
U="$ROOT/scripts/mrx-update"
[[ "$("$U" check)" == *"up to date"* ]]
grep -q '"state":"current"' "$XDG_STATE_HOME/mrx/update.json"
git clone -q -b main "$TMP/remote.git" "$TMP/other" 2>/dev/null
git -C "$TMP/other" -c user.email=t@t -c user.name=t commit -q --allow-empty -m two
git -C "$TMP/other" push -q origin HEAD:main
[[ "$("$U" check)" == *"1 new commit"* ]]
grep -q '"state":"available","behind":1' "$XDG_STATE_HOME/mrx/update.json"
[[ "$("$U" status)" == *"auto     : off"* ]]
STATE="$XDG_STATE_HOME/mrx"
# Pulled by hand but never installed: still an update.
git rev-parse HEAD >"$STATE/installed"
git pull -q origin main
[[ "$("$U" check)" == *"1 new commit"* ]]
# Installed and current: apply must not build or install anything.
git rev-parse HEAD >"$STATE/installed"
[[ "$("$U" apply)" == *"already up to date"* ]]
grep -q '"state":"current"' "$STATE/update.json"
# The branch follows the checkout, not the saved BRANCH="main".
git checkout -q -b other; git push -q origin other
[[ "$("$U" check)" == *"up to date (other @"* ]]
git checkout -q -b local-only
"$U" check 2>/dev/null
grep -q '"state":"error".*"message":"This branch is not on GitHub"' "$STATE/update.json"
echo "PASS: mrx-update check, apply and status"
