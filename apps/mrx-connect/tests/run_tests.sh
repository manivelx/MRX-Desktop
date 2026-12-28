#!/usr/bin/env bash
# Integration test: runs MRX Connect against tests/mock_kdeconnect.py on a private session bus.
# Usage: tests/run_tests.sh [path-to-mrx-connect]   (needs python3-dbus, python3-gi)
set -u
BIN="${1:-$(dirname "$0")/../build/mrx-connect}"
HERE="$(cd "$(dirname "$0")" && pwd)"
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software
export PATH="$HERE/fakebin:$PATH" FAKE_LOG="$(mktemp)"
export HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME   # a CI runner sets these; tests must not share settings
# A stand-in for the v4l2loopback device the camera page looks for.
export MRX_V4L2_SYSFS="$HOME/sysv4l" MRX_V4L2_DEVDIR="$HOME/devv4l"
mkdir -p "$MRX_V4L2_SYSFS/video10" "$MRX_V4L2_DEVDIR"; echo "MRX Phone Camera" > "$MRX_V4L2_SYSFS/video10/name"; : > "$MRX_V4L2_DEVDIR/video10"
LOG="$(mktemp)"; SHOTS="${SHOTS_DIR:-$(mktemp -d)}"
exec dbus-run-session -- bash -c '
python3 "'"$HERE"'/mock_kdeconnect.py" "'"$LOG"'" & MOCK=$!
for i in $(seq 1 50); do grep -q ready "'"$LOG"'" && break; sleep 0.2; done
"'"$BIN"'" --selftest >"'"$LOG"'".out 2>/tmp/selftest.err
kill $MOCK 2>/dev/null
fail=0
check() { if grep -qF -- "$1" "'"$LOG"'"; then echo "PASS  $1"; else echo "FAIL  $1"; fail=1; fi; }
check "devices"
check "GetAll /modules/kdeconnect/devices/mockphone_1 org.kde.kdeconnect.device"
check "GetAll /modules/kdeconnect/devices/mockphone_1/battery"
check "GetAll /modules/kdeconnect/devices/mockphone_1/notifications/n1"
check "GetAll /modules/kdeconnect/devices/mockphone_1/remotecommands"
check "GetAll /modules/kdeconnect/devices/mockphone_1/mprisremote"
check "ping.sendPing"
check "findmyphone.ring"
check "clipboard.sendClipboard"
check "share.shareText hello"
check "share.shareUrl https://example.org"
check "share.shareUrl file:///tmp/x.txt"
check "notification.dismiss /modules/kdeconnect/devices/mockphone_1/notifications/n1"
check "notifications.sendReply r1 ok"
check "mprisremote.sendAction PlayPause"
check "Set /modules/kdeconnect/devices/mockphone_1/mprisremote org.kde.kdeconnect.device.mprisremote volume"
check "remotecommands.triggerCommand c1"
check "sftp.mountAndWait"
check "remotecontrol.sendCommand"
if grep -qE "sms.sendSms.*911234567890.*hi" "'"$LOG"'"; then echo "PASS  sms.sendSms with address struct"; else echo "FAIL  sms.sendSms with address struct"; fail=1; fi
if grep -q "^ART=file:///tmp/mockart.png" "'"$LOG"'".out; then echo "PASS  album art read from the MPRIS player"; else echo "FAIL  album art read from the MPRIS player ($(grep ART= "'"$LOG"'".out))"; fail=1; fi
check "GetAll /org/mpris/MediaPlayer2 org.mpris.MediaPlayer2.Player"
if grep -q "^SIMS=2 TYPES=5G · LTE" "'"$LOG"'".out; then echo "PASS  both SIMs listed, 5G first (single-value property said LTE)"; else echo "FAIL  both SIMs listed ($(grep SIMS= "'"$LOG"'".out))"; fail=1; fi
if grep -q "^NETWATCH live=1 gen=5G detail=5G non-standalone" "'"$LOG"'".out; then echo "PASS  NetWatch reads real 5G from the phone over adb (KDE Connect alone says LTE)"; else echo "FAIL  NetWatch ($(grep NETWATCH "'"$LOG"'".out))"; fail=1; fi
check "setAnnouncedName MRX-Test"
check "sftp.getDirectories"
fcheck() { if grep -qF -- "$1" "$FAKE_LOG"; then echo "PASS  $1"; else echo "FAIL  $1"; fail=1; fi; }
fcheck "adb devices -l"
fcheck "scrcpy -s FAKE123 --list-cameras"
fcheck "scrcpy -s FAKE123 --video-source=camera --camera-facing=front --camera-size=1280x720 --camera-fps=30 --video-bit-rate=8M --no-audio --v4l2-sink=$MRX_V4L2_DEVDIR/video10 --window-title MRX Camera - Moto g34 5G --window-width 320 --window-height 180 --window-x"
fcheck "scrcpy -s FAKE123 --video-source=camera --camera-facing=front --camera-size=1920x1080 --camera-fps=30 --video-bit-rate=8M --no-audio --v4l2-sink=$MRX_V4L2_DEVDIR/video10 --window-title MRX Camera - Moto g34 5G --window-width 320 --window-height 180 --window-x"
fcheck "scrcpy -s FAKE123 --video-source=camera --camera-facing=front --camera-size=1920x1080 --camera-fps=30 --video-bit-rate=8M --no-audio --v4l2-sink=$MRX_V4L2_DEVDIR/video10 --no-playback"
fcheck "scrcpy-env SDL_VIDEO_X11_WMCLASS=mrx-camera"
if grep -q "^CAMERAS=3 SINK=1 VERSION=3.1" "'"$LOG"'".out; then echo "PASS  camera list read (3 cameras), virtual webcam found, scrcpy 3.1"; else echo "FAIL  camera list ($(grep CAMERAS= "'"$LOG"'".out))"; fail=1; fi
fcheck "scrcpy -s FAKE123 --window-title MRX Mirror - Moto g34 5G --window-width"
fcheck "adb -s FAKE123 shell wm size"
fcheck "scrcpy-env SDL_VIDEO_X11_WMCLASS=mrx-mirror"
fcheck "adb -s FAKE123 shell ls -1Ap"
fcheck "adb -s FAKE123 push /tmp/x.txt /sdcard/Download/"
fcheck "adb -s FAKE123 pull /sdcard/Download/x.txt /tmp/pulled"
fcheck "stdin: input text '"'"'hi%sthere'"'"'"
fcheck "adb -s FAKE123 shell input keyevent 66"
fcheck "-d '"'"'https://example.org/a?b=1&c=2#password=x'"'"'"
if awk "/emit reachableChanged/{f=1;next} f&&/^GetAll .*mockphone_1 org.kde.kdeconnect.device\$/{ok=1} END{exit !ok}" "'"$LOG"'"; then echo "PASS  live update after reachableChanged"; else echo "FAIL  live update after reachableChanged"; fail=1; fi
# A signal from the daemon must make the app re-read the device list without a manual rescan.
if awk "/emit deviceListChanged/{f=1;next} f&&/^devices/{ok=1} END{exit !ok}" "'"$LOG"'"; then echo "PASS  live update after deviceListChanged"; else echo "FAIL  live update after deviceListChanged"; fail=1; fi
cat /tmp/selftest.err | grep -iE "error|warn" | head -5
exit $fail
'
