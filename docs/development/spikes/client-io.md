# Client-side I/O against a remote store (cantor-4kz)

Question: where does the build tool wait for the remote object store one request at a time, and what does bounded concurrency gain? Measured with `scripts/bench_remote_io.sh <latency ms>`: a test S3 server that delays every request, one target whose output is a tree of 200 files and 40 independent small targets; a first build (runs everything, uploads), a second build with an empty local store (everything comes from the bucket), a third build (the local store has everything: the fixed cost of the tool). macOS arm64, one machine.

## Where the requests were serial

1. The files of a tree: digesting and storing each file of a directory output (`cantor.tree.put`), writing the files of a tree (`cantor.tree.get`), the digests of the declared outputs of an Action (worker) and writing the inputs of an Action (`materialize`): one request per file, one after the other.
2. Fetching the outputs of the built targets into `cantor-out/` (`cantor.engine.materialize`, once per target, in a loop).
3. The check of an Action Cache hit: every blob of the entry must exist (`cantor.cas.hasAll`, a `HEAD` per blob, 200 for the tree): the largest part of a build that is all cache hits.

Everything else already ran at the same time: Action Cache lookups and Action runs of different targets are tasks of the engine.

## What was done

`cantor.par.map` / `foreach` (`src/43_par.u`): at most `CANTOR_IO_JOBS` threads (default 8, 1 = serial), results in the order of the items, a failure raised after the started items finished, applied to the places above. `cantor.fs.mkdirp` tolerates another thread creating the directory.

## Measurements (seconds)

| latency | build | before | after |
| --- | --- | --- | --- |
| 30 ms | first (`-j 1`) | 29.9 | 14.8 |
| 30 ms | second (from the bucket) | 20.0 | 11.9 (then `hasAll` was still serial, see below) |
| 60 ms | second (from the bucket) | 18.7 (hasAll serial) | **6.6** |
| 60 ms | first, `-j 8` | – | 8.4 |
| any | third (fixed cost) | 1.0 | 1.0 |

The slope of the second build over the latency was about 260 serial requests before the `hasAll` change and is now ~ 50. `CANTOR_IO_JOBS=32` changed little (13.7 / 11.1 at 30 ms against 14.8 / 11.9): 8 is enough. The first build with `-j 1` is bound by running the Actions one at a time (`-j` is the limit of the build's own workers).

## Not done

- **Loading packages** one after another (BUILD.u compile is already parallel: cantor-9ts; the instantiation and discovery of cached packages take about 1 s for the 41 targets here) and **digesting sources** (they are local reads, concurrent between targets already): no remote request is involved, and no measurement showed them as the bottleneck. Revisit with a repository of many packages.
- Batching small files into one request: cantor-xfw.
- Retrying and limiting the requests per second of a real R2: cantor-inp.

## Many small files (cantor-xfw)

Cost per small file against a remote store (one object each; the tree of 200 files and the 40 small targets of the benchmark):

| | requests per file | note |
| --- | --- | --- |
| upload, before | 2 | `HEAD` (does it exist?) and `PUT` (already create-only: an existing object answers 412) |
| upload, now | 1 | objects up to 256 KB (`cantor.cas.smallObject`) skip the `HEAD`; a larger one is still looked for first so that its bytes are not sent for nothing |
| download | 2 | the check of an Action Cache hit (`HEAD` of every blob, `hasAll`) and the `GET` that restores the file |

The whole benchmark build (a 200-file tree and 40 targets, 60 ms of latency, `-j 8`, 8 requests at a time): 740 -> 488 requests; the wall time is 8.1 s instead of 8.4 s because the requests overlap, so the saving is in the number of requests (what a rate limit and a bill count), not in this wall time. With concurrency 8 a tree of N files costs about N x latency / 8 each way: 1000 files at 60 ms are 7.5 s up and 7.5 s down. The currently pinned Rust toolchain is the large-binary counterpart measured below (108 file/symlink entries, about 429 MiB), while the synthetic benchmark supplies the many-small-files case.

**The archive (pack) path is cantor-cuc2.** For a tree of at least 32 files, upload one pack object next to the manifest and fetch that object instead of every file. The important constraints found before implementation were:

- the per-file objects are what `cantor.cas.get`/`has`, the Action Cache hit check, partial-path inputs (`OutputRef l "out/sub"`: a new manifest for a part of a tree) and remote workers use; a pack that *replaces* them breaks those paths unless each of them learns to obtain the content through the tree, and a sub-tree manifest has no pack of its own;
- a pack that is only *added* keeps everything working but saves no uploads (the per-file objects are still sent), only downloads;
- a pack of a tree that changes in one file is a new object of the full size (no sharing): a trade against the per-file dedup.

The decision is replacement for large remote trees, with legacy per-file read fallback, pack-aware Action Cache checks, promotion of a selected file to a standalone CAS object, and an independent pack for a selected directory. This keeps manifests and Action keys unchanged. The format, rollout and memory trade-offs are recorded in `docs/design/storage/cloudflare.md`.

### 2000-file measurement (cantor-cuc2)

One run of each mode on macOS arm64 against the local signature-verifying S3 server, with 60 ms artificial delay per request (the current client opens one connection per request): 2000 small text files, no other targets, one build job and eight I/O jobs. BUILD compilation is outside the timed phases. Request counts include the manifest, Action Cache and stdout/stderr fixed costs, not only the tree's files.

| `CANTOR_TREE_PACKS` | First build: runs and uploads | Empty local store: cache check and restoration | Warm local store |
| --- | --- | --- | --- |
| 0 | 24.1 s, 2007 requests | 38.2 s, 4005 requests | 2.2 s, 0 requests |
| 1 | 6.9 s, 8 requests | 5.0 s, 7 requests | 2.4 s, 0 requests |

The restoration phase combines the Action Cache completeness `HEAD`s and the download `GET`s; it is not only the file transfer stream. The warm phase confirms that a completely local tree does not keep fetching its pack. These are single-run local-latency measurements (command below), not an R2 throughput or variance claim.

```sh
BENCH_TREE_FILES=2000 BENCH_MANY_TARGETS=0 BENCH_JOBS=1 CANTOR_IO_JOBS=8 \
  CANTOR_TREE_PACKS=0 caffeinate -i scripts/bench_remote_io.sh 60
# Repeat with CANTOR_TREE_PACKS=1.
```

### Pinned Rust toolchain measurement (cantor-cuc2)

The `//rust:toolchain` target from `e2e/rust-hello` was also built against the same delayed S3 setup, once per pack mode with fresh stores. Its installed tree has 108 file/symlink entries and 429,452 KiB of disk usage (about 429 MiB); the earlier expectation of thousands of files does not describe the currently pinned toolchain. One build job and eight I/O jobs were used.

| `CANTOR_TREE_PACKS` | Build archives + install/upload | Empty local store: cache check and restoration |
| --- | --- | --- |
| 0 | 21.3 s, 169 requests | 5.7 s, 224 requests |
| 1 | 21.8 s, 25 requests | 5.2 s, 16 requests |

The first phase includes downloading two upstream Rust archives and extracting/installing them, so its wall time is not a controlled store-only comparison. `/usr/bin/time -l` reported maximum RSS for the build invocation of 1.61 GB versus 1.94 GB in that phase (packs off/on), and 1.49 GB versus 1.03 GB for empty-local restoration. This RSS is a coarse invocation-level figure, not an isolated per-worker measurement. Both warm-local builds made two requests, unrelated to pack materialization. The real gain here is the large reduction in billable/rate-limited object operations; it does not justify a throughput claim from the one-run wall times.

Whole trees, large/small directory subpaths, file promotion, old-format fallback and workers with empty independent local stores are checked by `scripts/remote_tree_pack_test.sh`. The v1 whole-pack representation still holds a pack and decoded members in memory and rewrites the full pack after a change; streaming or bounded chunks are follow-up cantor-qbpj.
