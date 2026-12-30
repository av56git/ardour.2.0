#!/bin/sh
# Exercise real backend connections with arlua's dummy audio device.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"

for mode in DirectOut Monitor; do
	if test "$mode" = Monitor; then
		# Use the versioned directory created by the first session.
		set -- "$work/config/"*/session_port.rc
		test -f "$1"
		echo '<Ardour><Config><Option name="use-monitor-bus" value="1"/></Config></Ardour>' > "$(dirname "$1")/config"
	fi
	gtk2_ardour/arlua - "$work/$mode" "$mode" <<'LUA' >"$work/log" 2>&1 || { cat "$work/log"; exit 1; }
local path = arg[1]
local s = assert (create_session (path, "Routing", 48000))
local monitor = arg[2] == "Monitor"
assert (s:monitor_out ():isnil () ~= monitor)
local function destination (i)
    if monitor then
        return s:monitor_out ():input ():audio (i - 1):name ()
    end
    return "system:playback_" .. i
end
local function port (i)
    return s:engine ():get_port_by_name ("auditioner/audio_out " .. i)
end
local function check (i, j)
    assert (port (i):connected_to (destination (j)), "missing output " .. j)
    assert (not port (i):connected_to (destination (3 - j)), "unexpected extra output")
end
check (1, 1)
check (2, 2)
for i = 1, 2 do
    port (i):disconnect_all ()
    port (i):connect (destination (3 - i))
end
ARDOUR.LuaAPI.usleep (200000)
check (1, 2)
check (2, 1)
assert (s:save_state ("", false, false, false, false, false) == 0)
close_session ()
s = assert (load_session (path, "Routing"))
check (1, 2)
check (2, 1)
close_session ()
print ("Auditioner routing restored", arg[2])
LUA
	cat "$work/log"
	grep -q 'Auditioner routing restored' "$work/log"
done

# Simulate a device whose previously saved outputs are no longer available.
config=$(dirname "$1")
sed '/<DirectOut>/,/<\/DirectOut>/s/system:playback_[12]/system:playback_missing/g' "$1" > "$work/unavailable"
grep -q 'system:playback_missing' "$work/unavailable"
mv "$work/unavailable" "$1"
echo '<Ardour><Config><Option name="use-monitor-bus" value="0"/></Config></Ardour>' > "$config/config"
gtk2_ardour/arlua - "$work/DirectOut" <<'LUA' >"$work/log" 2>&1 || { cat "$work/log"; exit 1; }
local s = assert (load_session (arg[1], "Routing"))
for i = 1, 2 do
    local p = s:engine ():get_port_by_name ("auditioner/audio_out " .. i)
    assert (p:connected_to ("system:playback_" .. i))
end
close_session ()
print ("Default outputs restored")
LUA
cat "$work/log"
grep -q 'Default outputs restored' "$work/log"
