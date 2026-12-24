# Implementation of the source snapshot: design

Corresponding spec: [source artifact](../../spec/artifacts/source-artifacts.md#source-snapshot)

Requirements satisfied: the content of sources / config observed by one build is consistent. A scan or copy of the whole repository is not required.

## Implementation (`src/80_engine.u`, `src/99_cli.u`)

- **Source inputs**: when the engine resolves the inputs of an Action (`resolveRecording`), it records the digest it obtained as (canonical repository path, digest) for each `SourceRef`. A `SourceRef` is never paired with a second sandbox destination. At the end of the build, it recomputes the digest of the content of each recorded path, and if any differs (or is gone), the build fails with `source changed during the build: <path> (build again)`.
- **Output declarations**: the package-local path index asks this snapshot only about candidate output roots, their parents, and nested-package prefixes. It therefore detects an existing real file/directory even when that path is undeclared as an input, using `lstat`-style inspection so dangling symlinks are not mistaken for missing paths, without evaluating unrelated targets or copying the repository into a worker. Existing entries, missing roots, ancestor listings, and package markers used by these checks enter the source snapshot/read-set accounting so later changes invalidate them. Source paths also supply the static form of source-directory inputs and the exact path spellings used by sparse realization. See [package-local validation](../artifacts/canonical-paths.md#package-local-validation-without-eager-whole-graph-evaluation).
- **Build definitions and settings**: the CLI records the digests of the `BUILD.u` and `cantor.toml` that the build loaded immediately after loading, and recomputes them at the end. If they differ, it prints `error: <path> changed during the build (build again)` and sets the exit status to failure.
- **Reading `BUILD.u`** (`Build` ability): recorded in the read set and used to decide reuse of the instantiation cache ([R11](../../development/status.md)). An edit in the middle of a build is detected in the next build.
- **Symlinks pointing outside the repository**: `cantor.internal.repo.requireInside` obtains the real path with `readlink -f` and checks whether it is under the repository root. This is done for `SourceRef` inputs, `readFile`, and `listDir`.
- **Listing**: names starting with `.` and `cantor-out` are excluded, and the entries are sorted in byte order (`cantor.internal.build.listing`). `.gitignore` is not interpreted.

## Limitations

- Detection happens at the end of the build. The result of an Action built from content after an edit may enter the cache (the cache remains correct because the input digest represents the content at that time). A re-run after a failed build uses the cache.
- Detecting an edit during the build of content that `BUILD.u` read with `readFile` is only a check of the content of `BUILD.u`, not a check of the read set.

## Resident session boundary (not implemented)

The [resident engine design](../planning/resident-engine.md#one-observation-journal-per-session) replaces
these separate checks with one per-session observation journal for direct reads and every retained-cache
admission. It includes graph/path and discovery dependencies and repeats all used observations during
finalization. The initial resident path performs direct validation on every reuse and does not use a
watcher as evidence that an observation is unchanged. The independent optional `cantor-n63k` watch
experiment neither blocks that implementation nor relaxes its direct admission and final checks.
