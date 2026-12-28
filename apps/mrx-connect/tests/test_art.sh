#!/usr/bin/env bash
# Regression test for "cover art only appears after restarting the app": the cover file does not exist when its URL
# first shows up and appears 2.5 s later. The art square must fill in by itself.
# Needs python3-pil.  Usage: tests/test_art.sh [path-to-mrx-connect]
BIN="${1:-$(dirname "$0")/../build/mrx-connect}"; HERE="$(cd "$(dirname "$0")" && pwd)"
export HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME   # a CI runner sets these; tests must not share settings
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software
ART="$(mktemp -u).png"; export MRX_DEMO_ART="file://$ART"
count() { python3 - "$1" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
n = 0
for y in range(176, 330, 2):
    for x in range(330, 484, 2):
        r, g, b = im.getpixel((x, y))
        if r > 150 and g < 70 and b < 70: n += 1
print(n)
PY
}
# negative control: the file never appears
"$BIN" --demo --page media --snapshot /tmp/art-none.png --snapshot-delay 4500 >/dev/null 2>&1
none=$(count /tmp/art-none.png)
# the real case: the file appears later
( sleep 2.5; cp "$HERE/../assets/demo-art.png" "$ART" ) &
"$BIN" --demo --page media --snapshot /tmp/art-late.png --snapshot-delay 6500 >/dev/null 2>&1
late=$(count /tmp/art-late.png); wait
echo "red pixels in the art square: without file=$none, file appearing later=$late"
if [ "$none" -lt 20 ] && [ "$late" -gt 400 ]; then echo "PASS  cover art appears by itself when its file shows up late"; exit 0; fi
echo "FAIL  cover art did not appear after the file was created"; exit 1
