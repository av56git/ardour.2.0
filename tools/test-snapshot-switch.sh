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

# Block replacement of the backup even when running as root.
cp "$session/Original.ardour" "$session/Blocked.ardour"
cp "$session/Blocked.ardour" "$work/before"
mkdir "$session/Blocked.ardour.bak"
touch "$session/Blocked.ardour.bak/keep"
gtk2_ardour/arlua - "$session" <<'LUA'
local s = assert (load_session (arg[1], "Original"))
assert (s:save_state ("Blocked", false, true, false, false, false) ~= 0)
assert (s:snap_name () == "Original")
assert (s:save_state ("", false, false, false, false, false) == 0)
close_session ()
LUA
cmp "$session/Blocked.ardour" "$work/before"
cmp "$session/Original.ardour.bak" "$work/before"
test -f "$session/Blocked.ardour.bak/keep"
printf 'unrelated' > "$session/Alternate.tmp"
grep -q 'LastUsedSnapshot name="Original"' "$session/instant.xml"

gtk2_ardour/arlua - "$session" <<'LUA'
local s = assert (load_session (arg[1], "Original"))
assert (s:save_state ("Alternate", false, true, false, false, false) == 0)
assert (s:snap_name () == "Alternate")
close_session ()
LUA
test -s "$session/Alternate.ardour"
test "$(cat "$session/Alternate.tmp")" = unrelated
test -z "$(find "$session" -name '.ardour-save-*' -print)"
grep -q 'LastUsedSnapshot name="Alternate"' "$session/instant.xml"
