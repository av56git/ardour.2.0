#!/bin/sh
# A refused backend connection must not be reported or saved as successful.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"

gtk2_ardour/arlua - "$work/Ports" <<'LUA' >"$work/log" 2>&1 || { cat "$work/log"; exit 1; }
local s = assert (create_session (arg[1], "Ports", 48000))
local out = s:engine ():get_port_by_name ("auditioner/audio_out 1")
local midi = s:engine ():get_port_by_name ("MMC in")
assert (not midi:isnil ())
assert (out:connect (midi:name ()) ~= 0)
assert (not out:connected_to (midi:name ()))
assert (out:connected_to ("system:playback_1"))
assert (s:save_state ("", false, false, false, false, false) == 0)
close_session ()
print ("Rejected incompatible connection")
LUA
cat "$work/log"
grep -q 'Rejected incompatible connection' "$work/log"
set -- "$work/config/"*/session_port.rc
test -s "$1"
if grep -q 'other="MMC in"' "$1"; then
    exit 1
fi
