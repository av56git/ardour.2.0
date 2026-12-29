#!/bin/sh
# Run from a built source tree. Each invocation must reach ARDOUR::cleanup().
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"

# Exercise teardown without a loader, then at different stages of loading.
ARDOUR_NO_PATCHFILES=1 gtk2_ardour/arlua - </dev/null
unset ARDOUR_NO_PATCHFILES
for delay in 0 10000 50000 100000 250000; do
	gtk2_ardour/arlua - "$delay" <<'LUA'
ARDOUR.LuaAPI.usleep (tonumber (arg[1]))
LUA
done

# Reproduce the original create/reopen/save/exit sequence.
gtk2_ardour/arlua - "$work/Shutdown" <<'LUA'
local session = assert (create_session (arg[1], "Shutdown", 48000))
assert (session:nominal_sample_rate () == 48000)
close_session ()
session = assert (load_session (arg[1], "Shutdown"))
assert (session:save_state ("", false, false, false, false, false) == 0)
close_session ()
LUA
