#!/bin/sh
# Close while a locate is in flight, then reuse the same engine and process.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"

status=0
gtk2_ardour/arlua - "$work/Tracks" >"$work/log" 2>&1 <<'LUA' || status=$?
local path = arg[1]
local s = assert (create_session (path, "Tracks", 48000))
local source = ARDOUR.TransportRequestSource.TRS_UI
local locate = ARDOUR.LocateTransportDisposition
local pause = ARDOUR.LuaAPI.usleep
s:new_audio_track (1, 2, ARDOUR.RouteGroup (), 8, "Audio",
                   ARDOUR.PresentationInfo.max_order, ARDOUR.TrackMode.Normal, true)
local function arm (value)
    for track in s:get_tracks ():iter () do
        track:rec_enable_control ():set_value (value, PBD.GroupControlDisposition.UseGroup)
    end
    pause (200000)
end
arm (1)
s:maybe_enable_record ()
s:request_roll (source)
pause (1200000)
s:request_stop (false, false, source)
pause (500000)
arm (0)
s:goto_start ()
pause (200000)
assert (s:save_state ("", false, false, false, false, false) == 0)
close_session ()

for i = 1, 5 do
    s = assert (load_session (path, "Tracks"))
    local count = 0
    for track in s:get_tracks ():iter () do
        assert (not track:to_track ():playlist ():empty ())
        count = count + 1
    end
    assert (count == 8)
    s:request_locate (0, false, locate.MustStop, source)
    pause (200000)
    s:request_roll (source)
    for j = 1, 200 do
        if s:transport_rolling () then break end
        pause (5000)
    end
    assert (s:transport_rolling ())
    s:request_locate (12000, false, locate.MustRoll, source)
    pause (1000 * i)
    close_session ()
end
print ("Finished all session cycles")
LUA
cat "$work/log"
test "$status" -eq 0
grep -q 'Finished all session cycles' "$work/log"
if grep -q 'Pool AudioEngine .* has no trash collector' "$work/log"; then
    exit 1
fi
