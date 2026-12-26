#!/usr/bin/env bash
# File manager back end: mkdir, upload, name clash kept, rename, download, delete, and the guard that refuses to change
# anything outside the mounted phone folder. Usage: tests/test_fileops.sh [path-to-mrx-connect]
BIN="${1:-$(dirname "$0")/../build/mrx-connect}"
export HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME   # a CI runner sets these; tests must not share settings
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software
D="$(mktemp -d)"; mkdir -p "$D/phone/sdcard" "$D/src/folder" "$D/pc"
head -c 300000 /dev/urandom > "$D/src/a.bin"; echo hello > "$D/src/folder/b.txt"; echo keep > "$D/src/keepme.txt"
SUM_A=$(md5sum < "$D/src/a.bin")
OUT="$("$BIN" --demo --fileops-test "$D" 2>/dev/null)"
fail=0
chk() { if eval "$2"; then echo "PASS  $1"; else echo "FAIL  $1"; fail=1; fi; }
res() { echo "$OUT" | grep -A1 "step=$1\$" | grep -q "result=$2"; }
chk "folder created on the phone"                    'res mkdir ok'
chk "upload copies a file and a folder"              'res upload ok'
chk "uploading a name that exists keeps both"        'echo "$OUT" | grep -q "entries=.*a (1).bin" && echo "$OUT" | grep -q "entries=.*a.bin"'
chk "rename works inside the phone folder"           'res rename ok'
chk "download copies to the PC folder"               'res download ok && [ -f "$D/pc/renamed.bin" ] && [ -f "$D/pc/folder/b.txt" ]'
chk "downloaded file is byte-identical"              '[ "$(md5sum < "$D/pc/renamed.bin")" = "$SUM_A" ]'
chk "delete outside the phone folder refused"        'res refuse-delete-outside refused && [ -f "$D/pc/renamed.bin" ]'
chk "delete through .. refused"                      'res refuse-delete-dotdot refused && [ -f "$D/src/keepme.txt" ]'
chk "deleting the mount root refused"                'res refuse-delete-root refused && [ -d "$D/phone/sdcard" ]'
chk "rename outside the phone folder refused"        'res refuse-rename-outside refused && [ -f "$D/pc/renamed.bin" ]'
chk "delete removes the folder from the phone"       'res delete ok && [ ! -e "$D/phone/sdcard/Holiday" ]'
chk "the source files were never touched"            '[ -f "$D/src/a.bin" ] && [ -f "$D/src/folder/b.txt" ]'
exit $fail
