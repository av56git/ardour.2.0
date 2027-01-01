#!/usr/bin/env bash
# Run in a Linux build configured with --test and the dummy backend.
set -eo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"

# Some core tests rewrite the session template.
cp -a libs/ardour/test/data "$work/data"
(
    TOP=$PWD
    . build/gtk2_ardour/ardev_common_waf.sh
    export ARDOUR_TEST_PATH="$work/data"
    cd libs/ardour
    "$TOP/build/libs/ardour/run-tests"
)
(
    TOP=$PWD
    . build/gtk2_ardour/ardev_common_waf.sh
    export EVORAL_TEST_PATH="$TOP/libs/evoral/test/testdata"
    cd build/libs/evoral
    ./run-tests
)
bash libs/pbd/run-tests.sh
for test in auditioner-routing export-cli lua-errors lv2-worker-shutdown \
            midi-save-failure missing-plugin midnam-shutdown port-connection-failure \
            session-event-shutdown session-recovery snapshot-switch; do
    echo "Running $test"
    timeout 300 "tools/test-$test.sh"
done
