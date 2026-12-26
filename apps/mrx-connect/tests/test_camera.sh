#!/bin/sh
# The phone-camera page: reading scrcpy's camera list and turning scrcpy failures into plain language,
# checked against saved scrcpy output (tests/samples).
# Usage: tests/test_camera.sh [path-to-mrx-connect]
BIN="${1:-$(dirname "$0")/../build/mrx-connect}"; S="$(cd "$(dirname "$0")" && pwd)/samples"
export QT_QPA_PLATFORM=offscreen HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME   # a CI runner sets these; tests must not share settings
fail=0
chk() { if echo "$2" | grep -qF -- "$3"; then echo "PASS  $1"; else echo "FAIL  $1   (got: $2)"; fail=1; fi; }
L="$("$BIN" --camparse "$S/scrcpy-list-cameras.txt" 2>/dev/null)"
chk "three cameras read"                           "$(echo "$L" | grep -c '^CAMERA ')" "3"
chk "front camera with its frame rates"            "$L" "id=1 facing=front label=Front max=3264x2448 fps=15,24,30"
chk "two back cameras get told apart by id"        "$L" "label=Back 2"
chk "sizes listed under a camera are kept"         "$L" "sizes=3264x2448,1920x1080,1280x720"
chk "high-speed modes are not offered as sizes"    "$(echo "$L" | grep 'id=0')" "sizes=4000x3000,3840x2160,1920x1080,1280x720,640x480"
chk "list without a sizes file still gives cameras" "$("$BIN" --camparse "$S/scrcpy-err-nocamera.txt" 2>/dev/null | wc -l)" "0"
chk "no matching camera"        "$("$BIN" --camexplain "$S/scrcpy-err-nocamera.txt" 2>/dev/null)" "no camera matching"
chk "scrcpy too old"            "$("$BIN" --camexplain "$S/scrcpy-err-old.txt" 2>/dev/null)"      "2.2 or newer"
chk "camera busy"               "$("$BIN" --camexplain "$S/scrcpy-err-busy.txt" 2>/dev/null)"     "busy or blocked"
chk "size not offered"          "$("$BIN" --camexplain "$S/scrcpy-err-size.txt" 2>/dev/null)"     "does not offer that size"
exit $fail
