#!/bin/sh
# Exercise crash recovery without killing a process or touching a real session.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"
session="$work/Recovery"
state="$session/Recovery.ardour"
pending="$session/Recovery.pending"

# Preserve an actual autosave before normal shutdown removes it.
gtk2_ardour/arlua - "$session" "$pending" "$work/autosave" <<'LUA'
local s = assert (create_session (arg[1], "Recovery", 48000))
local function save (frames, pending)
    s:set_session_extents (Temporal.timepos_t (0), Temporal.timepos_t (frames))
    assert (s:current_end_sample () == frames)
    assert (s:save_state ("", pending, false, false, false, false) == 0)
end
save (48000, false)
save (96000, true)
local src = assert (io.open (arg[2], "rb"))
local dst = assert (io.open (arg[3], "wb"))
assert (dst:write (src:read ("*a")))
assert (dst:close ())
src:close ()
close_session ()
LUA
test ! -e "$pending"
cp "$state" "$work/original"
cp "$work/autosave" "$pending"

# Recreate the state left by an interrupted session. Block the first backup
# even as root, then verify both versions survive and retry in the same process.
mv "$state.bak" "$work/previous"
mkdir "$state.bak"
gtk2_ardour/arlua - "$session" "$state.bak" "$work/blocked" "$pending" "$work/autosave" "$state" "$work/original" <<'LUA'
local function contents (path)
    local f = assert (io.open (path, "rb"))
    local data = assert (f:read ("*a"))
    f:close ()
    return data
end
local s = assert (load_session (arg[1], "Recovery"))
assert (s:current_end_sample () == 96000)
assert (s:save_state ("", false, false, false, false, false) ~= 0)
assert (contents (arg[4]) == contents (arg[5]))
assert (contents (arg[6]) == contents (arg[7]))
assert (os.rename (arg[2], arg[3]))
assert (s:save_state ("", false, false, false, false, false) == 0)
assert (not io.open (arg[4], "rb"))
close_session ()
s = assert (load_session (arg[1], "Recovery"))
assert (s:current_end_sample () == 96000)
close_session ()
LUA
cmp "$work/original" "$state.bak"
test ! -e "$pending"
test -z "$(find "$session" -name '.ardour-save-*' -print -quit)"
