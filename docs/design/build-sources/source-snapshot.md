# Implementation of the source snapshot: design

Corresponding spec: [source artifact](../../spec/artifacts/source-artifacts.md#source-snapshot)

Requirements satisfied: the content of sources / config observed by one build is consistent. A scan or copy of the whole repository is not required.

## Implementation (`packages/cantor-internal/80_engine.u`, `packages/cantor-internal/85_frontend.u`, `packages/cantor-internal/99_cli.u`)

- **Source inputs**: when the engine resolves Action inputs (`resolveRecording`), it records (canonical path, digest) for each `SourceRef`. At the end of a build, and again after the CLI has written the outputs, it recomputes them, and if any differs or is gone, the build fails with `source changed during the build: <path> (build again)`. All builds of one command (expansion anchors, main build, tests) share the record.
- **Output declarations**: the package-local path index asks only about candidate output roots, their parents, and nested-package prefixes.
  - It thus finds an existing file or directory even if undeclared as an input (`lstat`-style, so dangling symlinks count), without evaluating unrelated targets or copying the repository.
  - What these checks observe is part of the snapshot: they are run again at the end of the build, and a problem that has appeared since fails it. A change that leaves their answer the same (another file beside an output root) does not.
  - Source paths also give the form of source-directory inputs and the exact spellings used by sparse realization. See [package-local validation](../artifacts/canonical-paths.md#package-local-validation-without-eager-whole-graph-evaluation).
- **Plan construction**: every read of the source tree is recorded with its result when it happens:
  - settings files (also an absent `cantor.user.toml`);
  - compiled `BUILD.u` and `EXPORTS.u` files (also missing ones);
  - reads of `BUILD.u` through the `Build` ability;
  - files, directories, and missing paths of an external discovery;
  - reads checked to reuse a cache entry, and the packages matched by a label pattern.

  All must still hold at the end; otherwise the CLI prints `error: <path> changed during the build (build again)` and fails. A query checks its plan reads in the same way after printing.
- **Symlinks pointing outside the repository**: `cantor.internal.repo.requireInside` obtains the real path with `readlink -f` and checks whether it is under the repository root. This is done for `SourceRef` inputs, `readFile`, and `listDir`.
- **Listing**: names starting with `.` and `cantor-out` are excluded, and the entries are sorted in byte order (`cantor.internal.build.listing`). `.gitignore` is not interpreted.

## Limitations

- Detection happens at the end of the build. The result of an Action built from content after an edit may enter the cache (the cache remains correct because the input digest represents the content at that time). A re-run after a failed build uses the cache.
- The read set of an external discovery is reported by the process after it has run, and the content of a file it read is digested then: an edit between the read and the end of the process is not detected. The same holds for a path reported as missing: it is digested then too, so only a creation after the process ends is detected.

## Resident session boundary (not implemented)

The [resident engine design](../planning/resident-engine.md#one-observation-journal-per-session) replaces
these separate checks with one per-session observation journal for direct reads and every retained-cache
admission. It includes graph/path and discovery dependencies and repeats all used observations during
finalization. The initial resident path performs direct validation on every reuse and does not use a
watcher as evidence that an observation is unchanged. The independent optional `cantor-n63k` watch
experiment neither blocks that implementation nor relaxes its direct admission and final checks.
