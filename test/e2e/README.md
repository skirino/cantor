# e2e: tests that actually run builds

The real executables (`cantor`, `cantor-worker`) are run against a tree of files placed as ordinary files, and the results are checked. Run with `tools/test/e2e.sh`.

```text
tools/test/e2e.sh              run all cases
tools/test/e2e.sh hello-basic  run only the specified case
E2E_JOBS=N tools/test/e2e.sh   run N cases at the same time (default 4; 1 = one after the other, in order)
UPDATE=1 tools/test/e2e.sh     rewrite expect.out with the actual output (always review the diff)
```

## Layout

```text
test/e2e/<case>/                      one case. An empty work directory (and, unless `env` sets it, its own store) is created for each run, so cases can run in parallel
  env                            optional. Environment variables set in all steps of the case (`NAME=VALUE`, one per line. `$HOME` and `$RUN_ID` are expanded). When `CANTOR_STORE` is set, that location is deleted after the case
  isolate-codebase               optional. Give every step a private snapshot of the frontend codebase; use this for a case that installs libraries so they cannot affect other cases
  requires                       optional. What is required (one per line). If not satisfied, the case is skipped. A command name, `env:NAME` (the environment variable is set), `url:URL` (reachable)
  libs                           optional. Packages under `packages/` (one per line) copied to `rules/<name>` in the work directory, for a case whose `cantor.toml` lists them as libraries
  <NN-step>/                     a step. Run in name order. The same work directory continues to be used
    remove                       optional. Paths to delete from the work directory before the step (one per line, relative paths). Done before copying `tree/`
    tree/...                     files copied over the work directory before the step (additions and overwrites)
    command                      the arguments passed to `cantor` (one line)
    cwd                          optional. The directory to run in (relative to the work directory; default `.`)
    delay                        optional. Seconds to wait before the step, when it depends on the age of files (compared in whole seconds)
    expect.out                   the expected stdout (exact match)
    expect.err                   optional. Lines that must be contained in stderr (partial match)
    expect.err-not               optional. Lines that must not be contained in stderr (partial match)
    expect.absent                optional. Paths that must not exist in the work directory (one per line)
    expect.exit                  optional. The expected exit status (default 0)
    expect.files/...             optional. Files that must exist in the work directory at the same path with the same content
```

- `$WORK` in `expect.out` stands for the work directory (to fix a value that changes with each run).
- In a step, files placed in `tree/` overwrite files from the previous step. This expresses "edit an input and build again". To delete a file, write it in `remove`.
- Git does not track empty directories. If an empty file is needed, make it a file with content.

## Adding a case

1. Create `test/e2e/<new case>/01-<name>/` and place `tree/` and `command` in it.
2. Create `expect.out` with `UPDATE=1 tools/test/e2e.sh <new case>`.
3. Check by eye that the created `expect.out` is the intended result, then commit.

## List of cases

| case | Content |
| --- | --- |
| `hello-basic` | The first build (compile `BUILD.u` with UCM), cache hit (including the bundle cache), re-run on an input edit, no re-run on an edit of an unrelated source, an undefined target |
| `hello-edit-build` | Editing `BUILD.u`: changing the definition of an unrelated target does not re-run other targets. Changing a target's definition re-runs only that target |
| `hello-cross-package` | Dependencies across packages (`BUILD.u`). The depended-on package is also loaded, and a source edit re-runs both |
| `hello-trees` | Directory outputs (tree), a tree and a source directory as inputs, editing a file in a directory |
| `hello-packages` | Nested packages, the root package (`//:name`), relative labels from a nested package, invalid labels |
| `hello-patterns` | `//...`, `//pkg/...`, `:all`. A test runs only targets that have tests. It is an error if no target matches |
| `hello-symlinks` | Relative symlinks inside a tree are kept. A symlink leading outside the tree, and a symlink as an output, are errors |
| `hello-subpaths` | Part of a tree (a file) as an input. A change to an unrelated part of the tree leaves the consumer cached. A missing subpath is an error |
| `hello-snapshot` | A symlink inside the repository is followed. A symlink pointing outside the repository is an error |
| `libs-local` | `[libs]` entries `path:<dir>`: rule libraries of directories of the repository, with a dependency between them; an edit rebuilds; a dependency that is not listed, a path outside the repository and a library that does not compile are errors |
| `libs-pin` | `[libs]` in `cantor.toml` (a Share release and the namespace hash). A hash mismatch, an abbreviated hash, and a specification that is not a release are errors before compile. Its additional JSON release is installed only in a case-private codebase (needs network access to Share) |
| `hello-linux` | With `--platform linux-arm64`, a container worker on macOS runs it; the Action works in the fixed directory `/sandbox`. The OS is read-only, the worker's own files are not visible, the network is loopback only (needs `CANTOR_E2E_LINUX` and the image built by `tools/linux-worker/build.sh`) |
| `hello-providers` | rule = ordinary function that returns `Target P`; a rule reads the typed information of another at plan time (into its command); an input that is an output of another target gives the dependency; a wrong type is a compile error |
| `hello-discovery` | BUILD.u reads a directory with `cantor.Build` and generates targets. Adding, editing, and deleting (`remove`) an input invalidates instantiation |
| `hello-expansion` | An expansion point adds targets from the content of a generated file. A request for an undefined label is decided after expansion. An expansion reads sources chosen by that content, and an edit of one re-runs what depends on it |
| `hello-modes` | Executable bits (the executable bit of a source, an executable created by a tool, a mode change alters the key) |
| `rust-hello` | (Slow. Needs `CANTOR_E2E_SLOW=1` and network access) Fetches the Rust toolchain, builds hello world, and runs it |
| `rust-workspace` | (Slow, like `rust-hello`) A Cargo workspace (proc-macro, build script, libraries, binary) built as one Action per rustc invocation by a discovery process; editing one crate reruns only its dependents ([spike](../../docs/development/spikes/rust-per-invocation-actions.md)) |
| `hello-fetch` | The built-in fetch Action: a file pinned by URL and SHA-256 is downloaded and used, cached, and a wrong checksum fails the fetch (needs network access) |
| `hello-toolchain` | jq pinned by `mise.lock` (read with `cantor.Build`), fetched as an executable, used by an Action; a wrong checksum in the lockfile fails (needs network access) |
| `python-uv-env` | (Slow. Needs `CANTOR_E2E_SLOW=1` and network access) A uv archive pinned by `mise.lock` is extracted; `uv sync --locked` installs a package into a managed CPython ArtifactTree, which imports it after relocation in a non-network Action |
| `python-native` | (Slow, like `python-uv-env`) With the zig toolchain of `cantor-cc-rules`, `uv sync` builds a source distribution and installs a native wheel, and a C extension of the repository is compiled; one Action imports the three, and an edit of the C file leaves the environment cached |
| `python-native-linux` | (Slow) The same on a Linux container worker (needs `CANTOR_E2E_LINUX`) |
| `sandbox-required` | On a machine without a sandbox (simulated) a build fails; with `sandbox = "optional"` in `cantor.user.toml` it runs, and that result is not reused without it |
| `sandbox-required-discovery` | The same for an external discovery |
| `host-dependencies` | `query host` lists the targets and tests that declare the host's shell or commands or the network; `forbid` in `cantor.toml` fails `query validate`, builds and tests of them, cached ones included |
| `discovery-host-commands` | An external discovery cannot run a program of the host; one run by its `#!/bin/sh` line is listed by `query host` as `host-shell` and refused by `forbid` |
| `hello-paths` | Names in NFC, NFD (é, ï, が) and an emoji survive a tree output and an input tree byte for byte; paths that differ only in case or in normalisation form are errors (inputs, outputs) |
| `hello-external-provider` | An externally discovered target declares a Provider; a BUILD.u of another package reads it typed (`cantor.provider.require`); a changed value re-runs only what depends on it; another type or version, a value that does not decode and a missing declaration are errors |
| `hello-sub-actions` | A command Action asks for sub-Actions while it runs, with one job slot: inputs that are declared, generated and temporary, a failing one returned to the requester, a request from a subdirectory; an early output is in place while its sub-Action still runs; after an edit that they do not read, they are cached |
| `hello-sub-actions-linux` | The same on a Linux container worker, where the sandbox paths are fixed (needs `CANTOR_E2E_LINUX`) |
| `bound-inputs-linux` | A Linux container worker mounts tree inputs and large files read-only from its store, and sub-Actions see them (needs `CANTOR_E2E_LINUX`) |
| `cc-make` | make compiles C and C++ with the zig toolchain of `cantor-cc-rules` and the make of the shell tool bundle, one sub-Action per compilation; after an edit of one included file the others are cached; a call that is not such a compilation runs as it is; the last step uses the host compilers (`hostSh`) |
| `cc-make-linux` | The first two steps of `cc-make` on a Linux container worker (needs `CANTOR_E2E_LINUX`; run by `tools/test/linux_ci.sh`) |
| `rust-cargo` | (Slow) cargo builds a workspace (proc macro that reads an untracked file, build script, `include_str!`, a vendored crate, a unit test) with one sub-Action per compilation of a crate; after an edit of one crate those that do not depend on it are cached |
| `rust-cargo-linux` | (Slow) The same on a Linux container worker (needs `CANTOR_E2E_LINUX`; run by `tools/test/linux_ci.sh`) |
| `rust-cargo-crates` | (Slow) Crates of crates.io, one with a build script and a proc macro, are fetched as `Cargo.lock` pins them; after an edit only the crate of the workspace is compiled again |
| `rust-cargo-crates-linux` | (Slow) The same on a Linux container worker (as `rust-cargo-linux`) |
| `hello-build-errors` | No `BUILD.u`, a type error in `BUILD.u` (a UCM error), defining a target of another package, an undefined target |
