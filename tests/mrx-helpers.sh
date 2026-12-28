#!/usr/bin/env bash
# mrx-spotify, mrx-send and mrx-chromium-theme against fake programs in a private HOME.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" XDG_DATA_HOME="$T/home/.local/share" LOG="$T/log"
mkdir -p "$T/bin" "$HOME"; fail=0
for tool in bash cat grep awk tac cp rm jq install dirname readlink basename mkdir find du cut df mktemp touch bsdtar; do
  ln -sf "$(command -v $tool)" "$T/bin/$tool"
done
fake() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$T/bin/$1"; chmod +x "$T/bin/$1"; }
for p in firefox chromium mrxctl mrx-connect kdeconnect-handler xdg-open notify-send; do
  fake "$p" "echo \"$p \$*\" >>\"\$LOG\""
done
fake pgrep 'exit "${PGREP:-1}"'
fake sudo '"$@"'
fake xprop '
if [[ "$1" == -root ]]; then echo "_NET_CLIENT_LIST_STACKING(WINDOW): window id # $STACK"; exit; fi
case "$2 $3" in
  "0x10 WM_CLASS") echo "WM_CLASS(STRING) = \"Navigator\", \"firefox\"" ;;
  "0x20 WM_CLASS") echo "WM_CLASS(STRING) = \"chromium\", \"Chromium\"" ;;
  "0x30 WM_CLASS") echo "WM_CLASS(STRING) = \"kitty\", \"kitty\"" ;;
  "0x10 _NET_WM_DESKTOP") echo "_NET_WM_DESKTOP(CARDINAL) = 2" ;;
  "0x20 _NET_WM_DESKTOP") echo "_NET_WM_DESKTOP(CARDINAL) = 4" ;;
  *_NET_WM_NAME) [[ "$2" == 0x20 && -n "${TITLE:-}" ]] && echo "_NET_WM_NAME = \"$TITLE\"" ;;
esac'
run() { : >"$LOG"; PATH="$T/bin" "$@" >"$T/out" 2>&1; }
expect() { # label, expected log
  local got; got="$(cat "$LOG")"
  if [[ "$got" == "$2" ]]; then echo "PASS  $1"; else echo "FAIL  $1"; echo "  wanted: $2"; echo "  got:    $got"; fail=1; fi
}
spotify="$ROOT/scripts/mrx-spotify"
STACK="0x10, 0x30" run "$spotify"
expect "tab opens in the running browser, on its workspace" $'mrxctl workspace 3\nmrxctl focus 16\nfirefox --new-tab https://open.spotify.com'
STACK="" run "$spotify"
expect "Firefox starts when no browser is open" "firefox --new-tab https://open.spotify.com"
STACK="0x10, 0x20" MRX_WIDEVINE_DIR="$T" run "$spotify"
expect "the topmost browser wins" $'mrxctl workspace 5\nmrxctl focus 32\nchromium https://open.spotify.com'
STACK="0x10, 0x20" MRX_WIDEVINE_DIR="$T/none" run "$spotify"
expect "Chromium without Widevine is passed over" $'mrxctl workspace 3\nmrxctl focus 16\nfirefox --new-tab https://open.spotify.com'
STACK="0x20, 0x10" MRX_WIDEVINE_DIR="$T" TITLE="Spotify - Web Player" run "$spotify"
expect "an open Spotify window is only focused" $'mrxctl workspace 5\nmrxctl focus 32'

: >"$T/a b.png"
run "$ROOT/scripts/mrx-send" "$T/a b.png"
expect "files go to MRX Connect" "mrx-connect --send $T/a b.png"
mkdir -p "$T/My Shots" "$T/run"; : >"$T/My Shots/one.png"
export XDG_RUNTIME_DIR="$T/run"
for form in "$T/My Shots" "file://$T/My%20Shots"; do
  run "$ROOT/scripts/mrx-send" "$form"
  zip="$(echo "$T"/run/mrx-send/*/"My Shots.zip")"
  if grep -qxF "mrx-connect --send $zip" "$LOG" && bsdtar -tf "$zip" | grep -q "My Shots/one.png"; then
    echo "PASS  a folder is sent as a zip held in RAM"
  else echo "FAIL  folder send"; cat "$LOG" "$T/out"; fail=1; fi
  rm -rf "$T/run/mrx-send"
done
run "$ROOT/scripts/mrx-send" "tel:123"
grep -qx "kdeconnect-handler tel:123" "$LOG" && echo "PASS  links stay with KDE Connect" || { echo "FAIL  link"; cat "$LOG"; fail=1; }
fake mrx-connect 'exit 3'
run "$ROOT/scripts/mrx-send" "$T/a b.png"
expect "an old running copy falls back to KDE Connect" "kdeconnect-handler $T/a b.png"

prefs="$XDG_CONFIG_HOME/chromium/Default/Preferences"
mkdir -p "$(dirname "$prefs")"
echo '{"profile":{"name":"Work"},"extensions":{"theme":{"id":""}}}' >"$prefs"
export MRX_POLICY_ROOT="$T/root"
run "$ROOT/scripts/mrx-chromium-theme"
got="$(jq -r '[.profile.name, .extensions.theme.system_theme] | join(" ")' "$prefs")"
[[ "$got" == "Work 1" && -f "$T/root/etc/chromium/policies/managed/mrx.json" && -f "$prefs.mrx-backup" ]] \
  && echo "PASS  Chromium switches to the GTK theme and keeps its settings" || { echo "FAIL  chromium theme: $got"; cat "$T/out"; fail=1; }
echo '{}' >"$prefs"
PGREP=0 run "$ROOT/scripts/mrx-chromium-theme"
[[ "$(cat "$prefs")" == '{}' ]] && echo "PASS  a running browser is left alone" || { echo "FAIL  edited a running browser"; fail=1; }
gtk="$XDG_CONFIG_HOME/gtk-3.0/gtk.css"
mkdir -p "$(dirname "$gtk")"
printf '@import url("gtk-black.css");\nwindow { margin: 0; }\n' >"$gtk"
for tool in mv mkdir sed head tr sort cat find; do ln -sf "$(command -v $tool)" "$T/bin/$tool"; done
run "$ROOT/scripts/mrx-themes"; run "$ROOT/scripts/mrx-themes"
if grep -qxF '/* @import url("gtk-black.css"); */' "$gtk" && grep -qF 'window { margin: 0; }' "$gtk" && grep -qF '#d71921' "$gtk"; then
  echo "PASS  MRX red is not overridden by a gtk-black.css import"
else echo "FAIL  gtk.css"; grep -n "import\|margin" "$gtk"; cat "$T/out"; fail=1; fi
exit "$fail"
