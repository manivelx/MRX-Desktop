#!/usr/bin/env bash
# 18 windows with 4000-character titles must still give a snapshot the clients accept (64 KiB).
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/wm-test-lib.sh"
start_wm
long="$(printf 'A%.0s' $(seq 1 4000))"
for i in $(seq 1 18); do client "w$i" "$long" --fixed; done
sleep 1
"$CTL" snapshot >"$T/snapshot" 2>&1 || fail "snapshot rejected: $(head -c 200 "$T/snapshot")"
python3 - "$T/snapshot" <<'PY' || fail "unexpected snapshot contents"
import json, sys
d = json.load(open(sys.argv[1])); d = d.get("snapshot", d)
size = len(json.dumps(d, separators=(",", ":")).encode())
titles = [len(w["title"]) for w in d["windows"]]
print(f"{len(titles)} windows, longest title {max(titles)}, snapshot {size} bytes")
sys.exit(0 if len(titles) == 18 and max(titles) <= 256 and size < 65536 else 1)
PY
echo "PASS: long titles keep the snapshot under the IPC limit"
