# Implementation of the source snapshot: design

Corresponding spec: [source artifact](../../spec/artifacts/source-artifacts.md#source-snapshot)

Requirements satisfied: the content of sources / config observed by one build is consistent. A scan or copy of the whole repository is not required.

## Implementation (`src/80_engine.u`, `src/85_frontend.u`, `src/99_cli.u`)

- **Source inputs**: when the engine resolves the inputs of an Action (`resolveRecording`), it records the digest it obtained as (canonical repository path, digest) for each `SourceRef`. A `SourceRef` is never paired with a second sandbox destination. At the end of the build, it recomputes the digest of the content of each recorded path, and if any differs (or is gone), the build fails with `source changed during the build: <path> (build again)`. The CLI shares one record among the builds of a command (the anchors of a dynamic expansion, the main build, the test runs), so an edit between two of them fails too.
- **Output declarations**: the package-local path index asks this snapshot only about candidate output roots, their parents, and nested-package prefixes. It therefore detects an existing real file/directory even when that path is undeclared as an input, using `lstat`-style inspection so dangling symlinks are not mistaken for missing paths, without evaluating unrelated targets or copying the repository into a worker. Existing entries, missing roots, ancestor listings, and package markers used by these checks enter the source snapshot/read-set accounting so later changes invalidate them. Source paths also supply the static form of source-directory inputs and the exact path spellings used by sparse realization. See [package-local validation](../artifacts/canonical-paths.md#package-local-validation-without-eager-whole-graph-evaluation).
- **Plan construction**: every read of the source tree is recorded with what it returned, at the time it was made: the settings files (also an absent `cantor.user.toml`), the `BUILD.u` and `EXPORTS.u` files that are compiled (also those that are not there), the reads of `BUILD.u` through the `Build` ability, and the files, directories and missing paths of an external discovery. A reused cache entry contributes the reads that were checked to reuse it. For a label pattern, the packages it matched are recorded. At the end all of them must still hold; otherwise the CLI prints `error: <path> changed during the build (build again)` and sets the exit status to failure.
- **Symlinks pointing outside the repository**: `cantor.internal.repo.requireInside` obtains the real path with `readlink -f` and checks whether it is under the repository root. This is done for `SourceRef` inputs, `readFile`, and `listDir`.
- **Listing**: names starting with `.` and `cantor-out` are excluded, and the entries are sorted in byte order (`cantor.internal.build.listing`). `.gitignore` is not interpreted.

## Limitations

- Detection happens at the end of the build. The result of an Action built from content after an edit may enter the cache (the cache remains correct because the input digest represents the content at that time). A re-run after a failed build uses the cache.
- The read set of an external discovery is reported by the process after it has run, and the content of a file it read is digested then: an edit between the read and the end of the process is not detected. The same holds for a path reported as missing: it is digested then too, so only a creation after the process ends is detected.
- The reads of the output-root validation above are not part of the end-of-build check.

## Resident session boundary (not implemented)

The [resident engine design](../planning/resident-engine.md#one-observation-journal-per-session) replaces
these separate checks with one per-session observation journal for direct reads and every retained-cache
admission. It includes graph/path and discovery dependencies and repeats all used observations during
finalization. The initial resident path performs direct validation on every reuse and does not use a
watcher as evidence that an observation is unchanged. The independent optional `cantor-n63k` watch
experiment neither blocks that implementation nor relaxes its direct admission and final checks.
