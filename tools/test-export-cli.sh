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

# Normalization finishes on a separate processing pass. The final file must
# be closed and visible at its default path before success is reported.
# Verify that a session script runs during rendering in the restricted
# real-time environment. Work only on this test's private session file.
python3 - "$session/Original.ardour" <<'PY'
import base64
import pathlib
import sys
import xml.etree.ElementTree as ET

path = pathlib.Path(sys.argv[1])
tree = ET.parse(path)
script = tree.find(".//Script[@lua]")
assert script is not None
probe = b"""scripts = { probe = { f = [[
local sent = false
return function (n)
    if not sent and Session:engine():freewheeling() then
        assert (os == nil and io == nil and PBD.remove_directory == nil)
        print ("restricted-export-callback")
        sent = true
    end
end
]] } }"""
script.text = base64.b64encode(probe).decode("ascii")
tree.write(path, encoding="utf-8", xml_declaration=True)
PY
"$exporter" -n -B "$session" Original 2>&1 | tee "$work/normalize.log"
grep -Fq 'restricted-export-callback' "$work/normalize.log"
cp "$session/Original.ardour" "$work/before-safe-export"
"$exporter" --disable-lua-scripts -o "$work/safe.wav" "$session" Original > "$work/safe.log" 2>&1
test -s "$work/safe.wav"
if grep -Fq 'restricted-export-callback' "$work/safe.log"; then
    echo "Disabled script ran during export" >&2
    exit 1
fi
cmp "$work/before-safe-export" "$session/Original.ardour"
python3 - "$session/export/session.wav" <<'PY'
import pathlib
import sys
import wave
path = pathlib.Path(sys.argv[1])
assert b'bext' in path.read_bytes()
with wave.open(str(path)) as wav:
    assert wav.getnframes() == 48000
    assert wav.getsampwidth() == 2
PY
test -z "$(find "$work" -name '.ardour-export-*' -print -quit)"

# Fail only the final rename after normalization. A post-processing failure
# must return a normal error rather than aborting the audio thread.
cat > "$work/rename.c" <<'C'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
int rename (const char* from, const char* to)
{
    const char* blocked = getenv ("TEST_BLOCK_RENAME");
    if (blocked && strcmp (blocked, to) == 0) {
        errno = ENOSPC;
        return -1;
    }
    int (*real_rename) (const char*, const char*) = dlsym (RTLD_NEXT, "rename");
    return real_rename (from, to);
}
C
cc -shared -fPIC "$work/rename.c" -ldl -o "$work/rename.so"
cp "$work/previous" "$work/blocked.wav"
(
    export TEST_BLOCK_RENAME="$work/blocked.wav"
    export LD_PRELOAD="$work/rename.so${LD_PRELOAD:+:$LD_PRELOAD}"
    expect_failure -n -o "$work/blocked.wav"
)
cmp "$work/previous" "$work/blocked.wav"
test -z "$(find "$work" -name '.ardour-export-*' -print -quit)"
