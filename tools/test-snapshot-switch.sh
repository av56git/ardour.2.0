#!/bin/sh
# Run from a built source tree. Only touch a temporary session.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"
session="$work/Original"
gtk2_ardour/arlua - "$session" <<'LUA'
assert (create_session (arg[1], "Original", 48000))
close_session ()
LUA

# A nonempty directory blocks the temporary file even when running as root.
mkdir "$session/Blocked.tmp"
touch "$session/Blocked.tmp/keep"
gtk2_ardour/arlua - "$session" <<'LUA'
local s = assert (load_session (arg[1], "Original"))
assert (s:save_state ("Blocked", false, true, false, false, false) ~= 0)
assert (s:snap_name () == "Original")
assert (s:save_state ("", false, false, false, false, false) == 0)
close_session ()
LUA
test ! -e "$session/Blocked.ardour"
grep -q 'LastUsedSnapshot name="Original"' "$session/instant.xml"

gtk2_ardour/arlua - "$session" <<'LUA'
local s = assert (load_session (arg[1], "Original"))
assert (s:save_state ("Alternate", false, true, false, false, false) == 0)
assert (s:snap_name () == "Alternate")
close_session ()
LUA
test -s "$session/Alternate.ardour"
grep -q 'LastUsedSnapshot name="Alternate"' "$session/instant.xml"
