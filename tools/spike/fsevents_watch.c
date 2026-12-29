// Spike (cantor-ig6e): the smallest FSEvents helper, driven over stdin/stdout by watch_events_macos.py.
//   fsevents_watch <root> [callback-delay-ms]
// stdout: "ready", then "E <flags-hex> <path>" per event, and "flushed" after each "flush" line on stdin.
// The callback delay makes a slow consumer, to force the system to drop events.
#include <CoreServices/CoreServices.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static int delay_ms = 0;

static void callback(ConstFSEventStreamRef stream, void *info, size_t count, void *paths,
                     const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
    char **names = paths;
    for (size_t i = 0; i < count; i++)
        printf("E %x %s\n", (unsigned)flags[i], names[i]);
    fflush(stdout);
    if (delay_ms) usleep(delay_ms * 1000);
}

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    if (argc > 2) delay_ms = atoi(argv[2]);
    CFStringRef root = CFStringCreateWithCString(NULL, argv[1], kCFStringEncodingUTF8);
    CFArrayRef roots = CFArrayCreate(NULL, (const void **)&root, 1, &kCFTypeArrayCallBacks);
    FSEventStreamRef stream = FSEventStreamCreate(
        NULL, callback, NULL, roots, kFSEventStreamEventIdSinceNow, 0.0,
        kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot);
    dispatch_queue_t queue = dispatch_queue_create("watch", DISPATCH_QUEUE_SERIAL);
    FSEventStreamSetDispatchQueue(stream, queue);
    if (!FSEventStreamStart(stream)) return 1;
    puts("ready");
    fflush(stdout);
    char line[64];
    while (fgets(line, sizeof line, stdin)) {
        if (strncmp(line, "flush", 5) == 0) {
            FSEventStreamFlushSync(stream);
            dispatch_sync(queue, ^{ puts("flushed"); fflush(stdout); });
        }
    }
    return 0;
}
