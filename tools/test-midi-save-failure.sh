#!/bin/sh
# Run from a built source tree. No MIDI device or privilege changes required.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"
session="$work/Base"
gtk2_ardour/arlua - "$session" <<'LUA'
assert (create_session (arg[1], "Base", 48000))
close_session ()
LUA

# A format-0 source with one quarter note at 480 ticks per beat.
midi="$session/interchange/Base/midifiles/source.mid"
printf 'MThd\000\000\000\006\000\000\000\001\001\340MTrk\000\000\000\015\000\220\074\100\203\140\200\074\000\000\377\057\000' > "$midi"
sed 's|<Sources/>|<Sources><Source name="source.mid" type="midi" flags="Writable,CanRename" id="9001"/></Sources>|' \
    "$session/Base.ardour" > "$work/fixture.ardour"
mv "$work/fixture.ardour" "$session/Base.ardour"
mkdir "$work/blocked"

cat > "$work/check.lua" <<'LUA'
local session, path, blocked = arg[1], arg[2], arg[3]
local function model (s)
    local src = s:source_by_id (PBD.ID ("9001"))
    assert (not src:isnil () and src:to_filesource ():path () == path)
    return src:to_midisource ():model ()
end
local function check_notes (mm, expected)
    local notes = {}
    for note in ARDOUR.LuaAPI.note_list (mm):iter () do
        table.insert (notes, note:note ())
    end
    assert (table.concat (notes, ",") == expected, "unexpected MIDI contents")
end

local s = assert (load_session (session, "Base"))
local mm = model (s)
check_notes (mm, "60")
local cmd = mm:new_note_diff_command ("Edit before failed save")
local beat = Temporal.Beats.from_double (0.25)
cmd:add (ARDOUR.LuaAPI.new_noteptr (0, beat, beat, 64, 100))
mm:apply_command (s, cmd)
check_notes (mm, "60,64")

-- Blocking only the source leaves both snapshot and session XML writable.
assert (os.rename (path, path .. ".original"))
assert (os.rename (blocked, path))
local result = s:save_state ("Alternate", false, true, false, false, false)
assert (os.rename (path, blocked))
assert (os.rename (path .. ".original", path))
assert (result ~= 0, "MIDI write failure reported as a successful save")
assert (s:snap_name () == "Base")
check_notes (model (s), "60,64")
assert (s:save_state ("", false, false, false, false, false) == 0)
mm, cmd = nil, nil
collectgarbage ()
close_session ()

s = assert (load_session (session, "Base"))
check_notes (model (s), "60,64")
collectgarbage ()
close_session ()
LUA
gtk2_ardour/arlua "$work/check.lua" "$session" "$midi" "$work/blocked"
test ! -e "$session/Alternate.ardour"
grep -q 'LastUsedSnapshot name="Base"' "$session/instant.xml"
