#!/bin/sh
# Run in a built Linux tree with LV2 development headers and a C compiler.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"
export LV2_PATH="$work/plugins"
bundle="$LV2_PATH/worker.lv2"
mkdir -p "$bundle"
cat > "$bundle/manifest.ttl" <<'TTL'
@prefix lv2: <http://lv2plug.in/ns/lv2core#> .
@prefix work: <http://lv2plug.in/ns/ext/worker#> .
@prefix doap: <http://usefulinc.com/ns/doap#> .
<urn:ardour:test:worker> a lv2:Plugin ;
    doap:name "Worker shutdown test" ;
    lv2:binary <worker.so> ;
    lv2:requiredFeature work:schedule ;
    lv2:extensionData work:interface ;
    lv2:port [ a lv2:InputPort, lv2:AudioPort ; lv2:index 0 ; lv2:symbol "in" ; lv2:name "Input" ],
             [ a lv2:OutputPort, lv2:AudioPort ; lv2:index 1 ; lv2:symbol "out" ; lv2:name "Output" ] .
TTL
cat > "$work/worker.c" <<'C'
#include <lv2/core/lv2.h>
#include <lv2/worker/worker.h>
#include <stdio.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static atomic_int deactivated;

typedef struct {
    LV2_Worker_Schedule* schedule;
    float* output;
    int cycles;
    int replied;
    pthread_t caller;
} Test;

static LV2_Handle create (const LV2_Descriptor* d, double rate, const char* dir, const LV2_Feature* const* features)
{
    for (; *features; ++features) {
        if (!strcmp ((*features)->URI, LV2_WORKER__schedule)) {
            Test* t = calloc (1, sizeof (Test));
            t->schedule = (*features)->data;
            return t;
        }
    }
    return NULL;
}
static void connect_port (LV2_Handle h, uint32_t port, void* data)
{
    if (port == 1) ((Test*) h)->output = data;
}
static void run (LV2_Handle h, uint32_t n)
{
    Test* t = h;
    memset (t->output, 0, n * sizeof (float));
    if (++t->cycles == 5) {
        t->caller = pthread_self ();
        t->schedule->schedule_work (t->schedule->handle, 0, NULL);
    } else if (t->replied == 1) {
        t->replied = 2;
        t->schedule->schedule_work (t->schedule->handle, 1, "x");
    }
}
static LV2_Worker_Status work (LV2_Handle h, LV2_Worker_Respond_Function reply, LV2_Worker_Respond_Handle ctx, uint32_t size, const void* data)
{
    if (pthread_equal (((Test*) h)->caller, pthread_self ())) abort ();
    if (!size) {
        if (data) abort ();
        return reply (ctx, 0, NULL);
    }
    if (size != 1 || !data || *(const char*) data != 'x') abort ();
    atomic_store (&deactivated, 0);
    fprintf (stderr, "worker-start %p\n", h);
    FILE* marker = fopen (getenv ("WORKER_MARKER"), "w");
    if (!marker) abort ();
    fclose (marker);
    /* Keep work in flight until removal actually begins, even on a busy
       builder. Bound the wait so a failure cannot hang the test. */
    for (int i = 0; i < 5000 && !atomic_load (&deactivated); ++i) usleep (1000);
    usleep (50000);
    fprintf (stderr, "worker-end %p\n", h);
    return LV2_WORKER_SUCCESS;
}
static LV2_Worker_Status response (LV2_Handle h, uint32_t size, const void* data)
{
    if (size || data) abort ();
    ((Test*) h)->replied = 1;
    return LV2_WORKER_SUCCESS;
}
static void deactivate (LV2_Handle h)
{
    fprintf (stderr, "worker-deactivate %p\n", h);
    atomic_store (&deactivated, 1);
}
static void cleanup (LV2_Handle h)
{
    fprintf (stderr, "worker-cleanup %p\n", h);
    free (h);
}
static const void* extension (const char* uri)
{
    static const LV2_Worker_Interface iface = {work, response, NULL};
    return strcmp (uri, LV2_WORKER__interface) ? NULL : &iface;
}
LV2_SYMBOL_EXPORT const LV2_Descriptor* lv2_descriptor (uint32_t index)
{
    static const LV2_Descriptor d = {"urn:ardour:test:worker", create, connect_port, NULL, run, deactivate, cleanup, extension};
    return index ? NULL : &d;
}
C
${CC:-cc} -fPIC -shared -pthread $(pkg-config --cflags lv2) "$work/worker.c" -o "$bundle/worker.so"
export WORKER_MARKER="$work/started"
gtk2_ardour/arlua - "$work/Session" "$WORKER_MARKER" <<'LUA' >"$work/log" 2>&1 || { cat "$work/log"; exit 1; }
local s = assert (create_session (arg[1], "Session", 48000))
local routes = s:new_audio_track (1, 1, ARDOUR.RouteGroup (), 1, "Audio", ARDOUR.PresentationInfo.max_order, ARDOUR.TrackMode.Normal, true)
for r in s:get_tracks ():iter () do
    local proc = ARDOUR.LuaAPI.new_plugin (s, "urn:ardour:test:worker", ARDOUR.PluginType.LV2, "")
    assert (not proc:isnil ())
    r:add_processor_by_index (proc, 0, nil, true)
    for i = 1, 200 do
        local marker = io.open (arg[2], "r")
        if marker then marker:close () break end
        ARDOUR.LuaAPI.usleep (10000)
    end
    r:remove_processor (proc, nil, true)
end
routes = nil
collectgarbage ()
close_session ()
print ("Session closed")
LUA
cat "$work/log"
grep -q 'Session closed' "$work/log"
awk '
/^worker-start / { active[$2] = 1; starts++ }
/^worker-deactivate / { if (active[$2]) overlap = 1 }
/^worker-end / { active[$2] = 0; ends++ }
/^worker-cleanup / { if (active[$2]) failed = 1; if ($2 in active) cleaned++ }
END { exit (failed || !overlap || !starts || starts != ends || starts != cleaned) }
' "$work/log"
