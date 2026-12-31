#!/usr/bin/env bash
# Run from a Linux build with the session utilities enabled.
set -eo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"
TOP=$PWD
. build/gtk2_ardour/ardev_common_waf.sh
set -u
exporters=(build/session_utils/ardour*-export)
test "${#exporters[@]}" -eq 1
exporter=${exporters[0]}
test -x "$exporter"
session="$work/Original"
build/luasession/luasession - "$session" <<'LUA'
local s = assert (create_session (arg[1], "Original", 48000))
s:set_session_extents (Temporal.timepos_t (0), Temporal.timepos_t (48000))
assert (s:save_state ("", false, false, false, false, false) == 0)
close_session ()
LUA

expect_failure () {
    local result=0
    "$exporter" "$@" "$session" Original > "$work/log" 2>&1 || result=$?
    if [[ $result != 1 ]] || grep -Fq '* Done.' "$work/log" || ! test -s "$work/log"; then
        cat "$work/log"
        echo "Unexpected export status or message ($result)" >&2
        exit 1
    fi
}

touch "$work/blocked"
expect_failure -o "$work/blocked/out.wav"
expect_failure -b 24bit -o "$work/invalid.wav"
expect_failure --samplerate 48000junk -o "$work/invalid.wav"
test ! -e "$work/invalid.wav"

"$exporter" -b 24 --samplerate 48000 -o "$work/out.wav" "$session" Original
python3 - "$work/out.wav" <<'PY'
import sys
import wave
with wave.open(sys.argv[1]) as wav:
    assert wav.getnchannels() == 2
    assert wav.getframerate() == 48000
    assert wav.getsampwidth() == 3
    assert wav.getnframes() == 48000
PY
