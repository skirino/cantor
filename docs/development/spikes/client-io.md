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
