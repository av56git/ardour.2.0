#!/bin/sh
# A missing external plugin must remain visible in the session diagnostics.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"
session="$work/Missing"
gtk2_ardour/arlua - "$session" <<'LUA'
local s = assert (create_session (arg[1], "Missing", 48000))
close_session ()
LUA
sed -i '0,/<Processor /s|<Processor |<Processor name="Missing LV2" id="9001" type="lv2" unique-id="urn:ardour:test:missing" active="1"/>\n      <Processor |' "$session/Missing.ardour"
gtk2_ardour/arlua - "$session" <<'LUA'
local s = assert (load_session (arg[1], "Missing"))
local missing = {}
for name in s:unknown_processors ():iter () do
    table.insert (missing, name)
end
assert (#missing == 1 and missing[1]:find ("Missing LV2", 1, true), table.concat (missing, ", "))
close_session ()
LUA
