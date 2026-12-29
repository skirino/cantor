# Spike: non-authoritative filesystem watching for retained plan state (cantor-n63k)

Question: can watching provide baseline-ordered invalidation or preparation without gaps, and what would it save over direct validation ([resident engine](../../design/planning/resident-engine.md#watching-is-not-in-the-initial-slice)).

Reproduce with `tools/spike/watch_coverage.py`. macOS 26 (Darwin 25.5), arm64, APFS, `kqueue` vnode filters; load average about 30, so the times are upper values.

## Coverage

| Change | Watched | Event |
|---|---|---|
| write into an existing file | its directory | **none** |
| write into an existing file | the file | reported |
| replace a file by rename | its directory | reported |
| an absent path is created | its directory | reported |
| a file two levels down is created | the root | **none** |
| the root is renamed and another takes its path | root, directory, file | reported |
| a directory above the root is renamed | root, directory, file | **none** |
| write after the file was replaced by another | the file, watched before | **none** |

So a `kqueue` watcher needs a descriptor for every file and every directory that was read, the parent of every absent path, and every ancestor of the root; a replaced file has to be watched again, and a change between the replacement and that is not reported.

## Cost of direct validation

| Files of 4 KiB | stat all | read and hash all |
|---|---|---|
| 1000 | 2 ms | 132 ms |
| 10000 | 324 ms | 1.3 s |

A watcher must not justify reuse by the absence of events, so admission still reads every entry of the read set and the end check still runs. What watching could save is only the delay before invalidation is noticed, not this cost.

## Conclusion

Keep validation only. Ordering against a baseline and complete loss reporting cannot be established with `kqueue` (the rows above), and the benefit is preparation ahead of a request, not cheaper admission.

## Not examined

- FSEvents (needs native code): coalescing, its must-scan flag on overflow, history from an event id.
- Linux inotify: queue overflow, watch limits.
- Disconnection (network and removable volumes) and unreadable paths.

## FSEvents, inotify and Watchman as a substitute for rereading (cantor-ig6e, 2026-12-29)

Question: may an engine take the silence of a watcher as "unchanged" and skip rereading and rehashing
sources? The [spec](../../spec/planning/resident-engine.md#snapshot-validation-and-filesystem-watching)
forbids it today. The kqueue results above do not cover FSEvents or inotify.

macOS 26.5.1, arm64, APFS, Watchman 2026.12.14.00 (Homebrew). Linux 6.8 aarch64 in a colima VM.
Reproduce with `tools/spike/watch_events_macos.py` (and `fsevents_watch.c`),
`tools/spike/watch_events_watchman.py` and `tools/spike/watch_events_linux.py`.

**The Mac was busy throughout** with other work (load average 15 to 30, `fseventsd` at 160 to 200 % CPU
for more than an hour). The delays below are those of a busy developer machine. An idle one was not
measured.

### Coverage

Each change was made after a cookie file had been reported, and before another one.

| Change | FSEvents (file events, watch root) | Watchman `since` | inotify, one watch per directory |
|---|---|---|---|
| overwrite, truncate, delete, create, replace by rename | reported | reported (truncate and replace not run) | reported |
| **written, descriptor still open** (30 s for FSEvents) | **nothing** (reported after close) | **nothing** | reported |
| **written through mmap, still mapped** | **nothing** | **nothing** | **nothing** |
| mmap, unmapped and closed | reported | reported | reported |
| new directories and a file below them | reported | reported | only the first directory, until the client adds watches and lists what is there |
| write through a hard link outside the root | **nothing** (one of two runs reported it) | reported (one run) | **nothing** |
| root renamed | `RootChanged` | the query fails | `MOVE_SELF` |
| directory above the root renamed | `RootChanged` | the query fails | **nothing** |
| volume mounted inside, written | reported | reported | **nothing** (tmpfs over a watched directory) |
| write from a colima VM through a shared mount | reported | not run | not run |

A silent case means a changed file that a build trusting the watcher would take as unchanged.
Rereading sees all of them.

### Loss

No unsignalled loss was seen.

- FSEvents, with a slow or stopped consumer and 100,000 creations: most events were dropped, with
  `MustScanSubDirs+UserDropped`; every file was reported or lay under such an event. The cookie's event
  was dropped too, so a client waiting for a cookie must also accept a rescan event as the answer.
- Watchman, stopped during 100,000 creations: it recrawled, the answer lacked no file, and it said so in
  `warning` (`is_fresh_instance` was false).
- inotify: the queue (16,384) overflowed and `IN_Q_OVERFLOW` was delivered.

### Delay and ordering

- inotify: in 5,000 trials the event was queued when `close` had returned. 10,101 directories took
  87 ms to watch.
- FSEvents: `FSEventStreamFlushSync` returned at once without the event in 500 of 500 trials. It is no
  barrier.
- Cookie file: in a first run, which did not wait for the stream to start, the cookie was reported before
  an earlier write at least once (1 of 500, waits below 40 s). In the run that did wait, it never was (375
  single writes, 20 with the files kept open, 40 bursts of 2,000 files by another process). There is no
  guarantee: [Watchman's documentation](https://meta.github.io/watchman/docs/cookies) reports events
  arriving after the cookie on loaded hosts and calls FSEvents unsupported for this synchronisation.
- Waiting was slow on the busy host:

| awaited | median | maximum |
|---|---|---|
| cookie after one write | 0.3 s | 15 s |
| cookie after creating one file, files kept open (20 trials) | 8.7 s | 32 s |
| cookie after 2,000 writes | 15 s | 20 s |
| Watchman `since` after 2,000 writes | 16 s | 20 s |
| cookie with no other write by the spike (30 trials, taken later) | 0.1 s | 3.7 s |

### What rereading costs

A cached `build` of one action whose input is a directory of files of 8 KiB (dev build of 90277d8):

| files | run 1 | run 2 |
|---|---|---|
| 1 | 0.44 s | 1.11 s |
| 1,000 | 0.65 s | - |
| 10,000 | 5.27 s | 2.50 s |

Medians of five, load 16 to 28; the runs differ too much for more than an order of magnitude: 1 to 5 s
for 10,000 files. Python reads and hashes the same files in 0.54 s, so how cantor does it may be worth
more than not doing it (not profiled).

### How a watcher would run

Unison has no binding for either API.

- A helper of our own: the FSEvents one of this spike is about 50 lines of C. inotify needs more, to
  follow new directories.
- Watchman: no code to build, the same interface on both systems, cookie synchronisation and recrawl
  built in, usable through `watchman -j`. It is a further dependency with its own server, and behaves as
  the API below it in the cases above. Its documentation advises against the Ubuntu and Fedora packages.
  Buck2 can use it (`buck2.file_watcher = watchman`) and, in its watchman backend, does not ask for
  content hashes; a fresh instance invalidates what it derived.

The end-of-build check can use the same mechanism, at the price of a second synchronisation.

### Recommendation

**Keep the spec rule.**

- On macOS an existing file that is still open for writing or mapped changes without any event, and
  ordering has no guarantee. On the busy host, waiting for the watcher cost as much as rereading or more.
- Linux is better (delivery is immediate, loss is signalled), but still silent for mmap, hard links,
  ancestor renames and mounts, and `tmpfs` was the only mount tried.
- If large source trees make rereading the complaint, first make rereading cheaper. An opt-in that trusts
  the watcher, as Bazel's `--watchfs` does, would need a spec change; Linux is the easier place for it.

Watching remains fine where a missed event costs only time, such as compiling ahead
(cantor-9yq1); for the few `BUILD.u` files concerned, polling their status may already do.

### Not examined

An idle Mac; network and removable volumes; unreadable paths; symlinks that are retargeted; inotify on
filesystems other than the VM's; host edits seen from inside a VM; Watchman on Linux; the saving on Linux.
