#!/bin/sh
# A script error must be reported without aborting Ardour or hiding its status.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"

check_error () {
    status=0
    gtk2_ardour/arlua "$1" < "$work/input.lua" > "$work/log" 2>&1 || status=$?
    if test "$status" -ne 1 || ! grep -Fq "$2" "$work/log"; then
        cat "$work/log"
        echo "Unexpected error output or status ($status)" >&2
        exit 1
    fi
}

echo 'error (setmetatable ({}, {__tostring = function () error ("nested") end}))' > "$work/input.lua"
check_error "$work/input.lua" 'Error: table'
check_error - 'Error: table'
echo 'error (nil)' > "$work/input.lua"
check_error "$work/input.lua" 'Error: nil'
echo 'error ("diagnostic")' > "$work/input.lua"
check_error - 'stdin:1: diagnostic'
echo 'print ("completed")' | gtk2_ardour/arlua - > "$work/log" 2>&1
grep -q '^completed$' "$work/log"

# The standalone interpreter has no UI to approve external commands.
echo 'assert (os.execute == nil and os.forkexec == nil)' | gtk2_ardour/arlua -
