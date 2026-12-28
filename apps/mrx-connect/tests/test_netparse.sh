#!/bin/sh
# The 5G/4G reading and the hotspot address pick, checked against saved phone output (tests/samples).
# Usage: tests/test_netparse.sh [path-to-mrx-connect]
BIN="${1:-$(dirname "$0")/../build/mrx-connect}"; S="$(cd "$(dirname "$0")" && pwd)/samples"
export QT_QPA_PLATFORM=offscreen HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME   # a CI runner sets these; tests must not share settings
fail=0
chk() { if echo "$2" | grep -qF -- "$3"; then echo "PASS  $1"; else echo "FAIL  $1   (got: $2)"; fail=1; fi; }
chk "plain 4G reads as 4G"                       "$("$BIN" --netparse "$S/telephony-4g.txt" 2>/dev/null)"               "CHOSEN=4G"
chk "5G in non-standalone mode (KDE says LTE) reads as 5G" "$("$BIN" --netparse "$S/telephony-5g-nsa-dualsim.txt" 2>/dev/null)" "CHOSEN=5G"
chk "dual SIM: the SIM carrying data is chosen, not the best-signal one" "$("$BIN" --netparse "$S/telephony-5g-nsa-dualsim.txt" 2>/dev/null)" "OP=Jio True5G VIA=display info (overrideNetwork=NR_NSA) DATA=1"
chk "second SIM still listed as 4G"              "$("$BIN" --netparse "$S/telephony-5g-nsa-dualsim.txt" 2>/dev/null)"   "SLOT=1 GEN=4G"
chk "standalone 5G reads as 5G"                  "$("$BIN" --netparse "$S/telephony-5g-sa.txt" 2>/dev/null)"            "5G standalone (NR)"
chk "Go wireless picks the hotspot address, not mobile data or loopback" "$("$BIN" --ipparse "$S/ip-addr-hotspot.txt" 2>/dev/null)" "ADDRESS=192.168.43.1"
exit $fail
