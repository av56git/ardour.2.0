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

# A short write must leave the previous mix intact, including its mode.
printf 'previous mix' > "$work/previous"
cp "$work/previous" "$work/out.wav"
chmod 640 "$work/out.wav"
(
    trap '' XFSZ
    ulimit -f 64
    expect_failure -o "$work/out.wav"
)
cmp "$work/previous" "$work/out.wav"
test -z "$(find "$work" -name '.ardour-export-*' -print -quit)"

ln -s out.wav "$work/link.wav"
expect_failure -o "$work/link.wav"
test -L "$work/link.wav"
cmp "$work/previous" "$work/out.wav"

"$exporter" -b 24 --samplerate 48000 -o "$work/out.wav" "$session" Original
test "$(stat -c %a "$work/out.wav")" = 640
test -z "$(find "$work" -name '.ardour-export-*' -print -quit)"
python3 - "$work/out.wav" <<'PY'
import sys
import wave
with wave.open(sys.argv[1]) as wav:
    assert wav.getnchannels() == 2
    assert wav.getframerate() == 48000
    assert wav.getsampwidth() == 3
    assert wav.getnframes() == 48000
PY

# Refer to an imported file through an alternate path to the same directory.
audio="$session/interchange/Original/audiofiles"
cp "$work/out.wav" "$audio/input.wav"
sed -i 's|<Sources/>|<Sources><Source name="input.wav" type="audio" channel="0" flags="CanRename" id="9001"/></Sources>|' "$session/Original.ardour"
ln -s "$audio" "$work/audio"
expect_failure -o "$work/audio/input.wav"
grep -Fq 'Cannot overwrite a session source' "$work/log"
cmp "$work/out.wav" "$audio/input.wav"
