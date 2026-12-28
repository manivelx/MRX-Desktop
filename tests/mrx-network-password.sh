#!/usr/bin/env bash
# A Wi-Fi password must reach nmcli on standard input, never on a command line (every local
# process can read command lines). Uses a fake nmcli.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cat >"$T/nmcli" <<'FAKE'
#!/usr/bin/env bash
echo "ARGS: $*" >>"$LOG"
if [[ "$*" == *"--ask"* ]]; then read -r pw; echo "STDIN: $pw" >>"$LOG"; fi
[[ "$1" == connection ]] && exit 1
echo ok
FAKE
chmod +x "$T/nmcli"
export LOG="$T/log" XDG_RUNTIME_DIR="$T"
echo 'hunter2 pass' | PATH="$T:$PATH" bash "$ROOT/scripts/mrx-network" connect "Cafe" - >/dev/null
grep -q '^STDIN: hunter2 pass$' "$LOG" || { echo "FAIL: the password did not arrive on stdin"; cat "$LOG"; exit 1; }
if grep '^ARGS:' "$LOG" | grep -q hunter2; then echo "FAIL: the password appeared in a command line"; exit 1; fi
echo "PASS: the Wi-Fi password travels on stdin only"
