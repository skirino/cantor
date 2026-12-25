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
