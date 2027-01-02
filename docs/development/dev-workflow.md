# Development workflow

The procedure for developing cantor-build's own Unison code. A non-normative document.

## Layout

- `packages/<name>/*.u`: Unison sources of the product, one directory per package ([layout](../design/distribution/public-api-compatibility.md#source-layout)). These files are the **authoritative source**. Packages are loaded in the order of their dependencies (`package.toml`) and files within a package in name order, so a definition must come before its uses.
- `test/unit/*.u`: the Unison unit tests and their helpers (`cantor.tests.*`, `cantor.test.*`, fixtures). They are loaded after all packages, and nothing in the packages refers to them. The names only matter where one test file uses a helper of another (`test/unit/00_smoke_tests.u` has `cantor.test.check`, `test/unit/50_store_tests.u` has `withStore`). The packaged codebase is built from the packages alone.
- `tools/macos/proc_manage/*.c`: trusted macOS launchd supervisor and coalition containment helpers. `test/native/*.c` contains the detachment and TERM-resistance fixtures. On macOS, `tools/dev.sh build` compiles the helpers into `.cantor-dev/bin/` and the ordinary fixture into `.cantor-dev/test-bin/`; the Function-only fixture is development infrastructure and is not packaged.
- `.cantor-dev/` (not tracked by git): the development codebase (a UCM project) and generated artifacts. It can be recreated from `packages/*/*.u` and `test/unit/*.u` at any time.
- `tools/dev.sh`: the development script.

## Commands

| Command | Content |
| --- | --- |
| `tools/dev.sh setup` | Creates the development codebase (installs the pinned `@unison/base`, as `lib.base`, and `@unison/json`: `BASE_RELEASE` and `JSON_RELEASE` in `tools/dev.sh`). |
| `tools/dev.sh sync` | Loads the packages, then `test/unit/*.u`, into the codebase (`CANTOR_NO_TESTS=1`: packages only). |
| `tools/dev.sh check-packages` | Compiles each package with only its dependencies ([dependency check](../design/distribution/public-api-compatibility.md#dependency-check)). |
| `tools/dev.sh test` | After `sync`, runs all tests in `cantor.tests.*` in `CANTOR_TEST_JOBS` (default 4) parallel UCM processes, each on its own copy of the codebase. If any fail, the exit status is 1. When a job fails or times out, the suite it was in is printed (`test job N stopped in …`). |
| `tools/dev.sh build` | After `sync`, builds the executables (`.cantor-dev/bin/cantor`, the worker) with `ucm bundle`. Unchanged sources are not rebuilt ([caching](#build-caching)). |
| `tools/dev.sh reset` | Deletes and recreates the codebase. It copies a template containing `@unison/base` (`~/.cache/cantor-build/template-<UCM version>-base<release>-json<release>`, shared between worktrees), so it finishes in under 1 second (only the first creation of the template needs the network and takes about 30 seconds). Changing a pinned release makes a new template (and the names `lib.unison_json_<version>` in `packages/` change with it). |
| `tools/ci.sh --fast` | For commits on a topic branch ([what it does](#ci)). |
| `tools/ci.sh` | The full CI, **run on what is about to reach `main`** ([merge queue](#merge-queue)). |
| `tools/test/launcher_test.sh` | Checks the mapping of the launcher's exit status with a fake binary. |
| `python3 tools/test/containment_death_test.py "$PWD"` | On macOS, kills a real worker, per-Action supervisor, and persistent recovery service in separate external scenarios and requires independent empty coalition censuses. The coordinator is deliberately not a `cantor.tests.*` suite because it must outlive the tested worker. `tools/ci.sh` runs it on macOS after `tools/dev.sh build`. |
| `CANTOR_E2E_SLOW=1 tools/test/e2e.sh rust-hello` | The slow e2e (fetches about 80MB over the network). Fetches the toolchain, then builds and runs a Rust hello world. |
| `tools/test/e2e.sh` | Actually builds and checks the cases under `test/e2e/` with the executables (`cantor`, `cantor-worker`). Cases are placed as ordinary files ([test/e2e/README.md](../../test/e2e/README.md)). |

### Build caching

- `sync` restores the longest cached snapshot of the codebase (`~/.cache/cantor-dev/sync/`, keyed by the hashes of the template and of the files loaded so far; checkpoints every 8 files and after the last package file; `CANTOR_SYNC_CACHE`, `CANTOR_SYNC_CACHE_KEEP`=40) and loads only the files after it. Unchanged sources take 1 s instead of 110 s.
- **In place**: when the codebase was already loaded once, `sync` loads only the changed files into it and UCM's `update` carries the change to their dependents. It falls back to the load above when a file or a definition is gone, a type or ability declaration changed, or UCM rejects the update. The result is not the same as a clean load: definition hashes can differ (not fully explained), and a new name that makes a short name in an unchanged file ambiguous goes unnoticed. So its bundles are not put in the shared cache, and the full CI, which resets, never uses it. `CANTOR_SYNC_INCREMENTAL=0` turns it off.
- `sync` and the bundles are skipped when the sources are unchanged (stamps `synced` and `bin/.built` in `.cantor-dev/`; `reset` removes them).
- Bundles are also shared between dev directories in `~/.cache/cantor-dev/bundles/`, keyed by the package sources, the UCM release, and the pinned libraries (`CANTOR_BUNDLE_CACHE`, `CANTOR_BUNDLE_CACHE_KEEP`=10).

### CI

`tools/ci.sh` checks that there are no untracked files in `packages/`, `test/`, and `tools/`, recreates the codebase from the packages and `test/unit/*.u`, checks the package dependencies, and runs the tests and e2e cases.

- **When to run which**: `tools/ci.sh --fast` for commits on a topic branch; the full `tools/ci.sh` once, on the integration branch of the [merge queue](#merge-queue). The fast mode can miss what only a full run finds.
- `--fast` runs the build, all unit tests and a few e2e cases, and adds the stages that the files changed since the merge base with `main` call for (`CANTOR_CI_BASE` names another base), for example the remote store tests for `49_s3.u`. The mapping is `select_for` in `tools/ci.sh`; add to it with a new source file or test script. `--list` shows the stages without running them.
- Only one full run at a time on a machine: another one waits (lock `~/.cache/cantor-dev/ci.lock`, `CANTOR_CI_LOCK`), and it ends with the run that holds it, so there is nothing to clean up. A wait can exceed the time limit of a foreground command of a coding agent: run it in the background. The fast mode takes no lock.
- It prints the time of every stage; `tools/test/e2e.sh` runs 4 cases at a time (`E2E_JOBS=N`) and ranks the slowest.
- Run it under `caffeinate -i` on a laptop: a sleeping machine stops it.
- `CANTOR_CI_LINUX=1` also runs `tools/test/linux_ci.sh` (Linux worker image, its unit tests, `hello-linux`; needs docker/colima).
- **GitHub Actions** (`.github/workflows/ci.yml`) runs the full `tools/ci.sh` on macOS arm64 for a push to `main`, a pull request, or a manual start, without `CANTOR_CI_LINUX` (the runner has no docker). It takes UCM from the assets of a cantor release, whose name and SHA-256 are in the workflow: change them when the UCM that cantor is built with changes.

### Notes

- UCM is a [self-built one](#self-built-ucm) on `PATH`, not installed by `mise`.
- `tools/dev.sh build` records the normalized build-time release in `.cantor-dev/bin/.ucm-release` and rebuilds bundles when that release changes. The launcher and test scripts export it as `CANTOR_UCM_RELEASE`; export the same sidecar value when starting `cantor-worker` directly. It is required lazily for Function publication/execution, not for non-Function work, and is never inferred with an execution-time `PATH` fallback.
- The environment variable `CANTOR_DEV` changes the location of `.cantor-dev/`.

## Merge queue

Topic branches are tested **together** and `main` is only fast-forwarded to what a full run has passed, so `main` never holds a combination that no run has seen. `tools/merge_queue.sh` does this; no agent is needed.

For the author of a branch:

1. Pass `tools/ci.sh --fast` on the topic branch and commit.
2. File follow-up issues for what is not verified, and note what was verified. Label the issue `keep-open` if it must stay open once the change is in `main` (something is left to check there).
3. `tools/merge_queue.sh add <id> [branch]` (default: the current branch) records the branch in the issue and labels it `merge-ready`. Remove the worktree, keep the branch. Several issues may be added with one branch. An issue has one branch: for a second one, file another issue.
4. Take the next issue. One that depends on a waiting change may branch from that branch.

Running the queue (one terminal, left open):

```sh
tools/merge_queue.sh loop        # every 600 s; `run` works it once, `list` shows what waits
```

Each run:

- merges the waiting branches onto `main`, one merge commit per branch, oldest first, a branch before those stacked on it. `git log --first-parent main` shows one commit per branch. They are not squashed, so that a stacked branch still merges after its parent has landed, whether or not the parent got more commits;
- runs the full `tools/ci.sh` on the result, and once more if it fails. A change to documentation only (`docs/`, `*.md` at the root) needs no CI;
- if it passes, fast-forwards `main` (testing again if `main` has moved meanwhile), closes the issues (unless `keep-open`) and deletes the branches that no worktree has;
- if it fails twice, tries the branches one by one. A branch that fails alone, where `main` alone passes, is **returned**: the `merge-ready` label is removed and the reason is noted in the issue. A branch that conflicts with `main` is returned too.

CI logs are kept in `~/.cache/cantor-dev/merge-queue/`. The queue does not read the notes: a deployment step or a breaking change has to be told to the user by the author. Its rules are tested by `tools/test/merge_queue_test.sh` (stage `merge-queue`).

## Self-built UCM

Until a UCM release decodes compiled programs efficiently ([cold start](spikes/cold-start.md#what-the-startup-is-decoding-the-compiled-program-2026-12-26-to-2026-12-27)), use release/2.0.2 with one more commit. The commit puts

```haskell
{-# OPTIONS_GHC -fexpose-all-unfoldings -fspecialise-aggressively #-}
```

at the top of `Serialize`, `Serialize/Get`, `MCode/Serialize`, `ANF/Serialize`, `ANF/Serialize/CodeV4`, `ANF/Serialize/ValueV5` (under `unison-runtime/src/Unison/Runtime/`) and of `Standalone` (branch `decode-alloc` of the local clone of `unison`).

In that clone, with stack 3.9.3:

```sh
stack clean unison-cli-main unison-runtime   # the version strings are embedded at compile time and are not rebuilt by a branch switch
stack build :unison :unisonrt --ghc-options=-O2 --local-bin-path <dir>/unison --copy-bins
printf '#!/bin/sh\nexec "$(dirname "$0")/unison/unison" "$@"\n' > <dir>/ucm && chmod +x <dir>/ucm
```

Put `<dir>` on `PATH` and check that `ucm version` names the commit that was built. This is the layout of the official releases (`ucm` and `unison/` beside it, no links); `tools/package.sh` also takes a directory with the two binaries in it.

For the Linux worker image, build the same commit on linux-arm64 with the same `stack build` command, in a container of the image's base (the `FROM` of `tools/linux-worker/Dockerfile`; packages `build-essential ca-certificates curl git libffi-dev libgmp-dev libncurses-dev libtinfo-dev netbase xz-utils zlib1g-dev`, `LANG=C.UTF-8`, and about 12 GB of memory), from a clone, so that the version string names the commit. Lay it out as above and set `CANTOR_LINUX_UCM_DIR` to that directory when running `tools/linux-worker/build.sh` or `tools/test/linux_ci.sh`. For the x86_64 images the same on linux-x86_64, named by `CANTOR_LINUX_X86_64_UCM_DIR`; `tools/linux-worker/publish.sh` needs both or neither.

## Rules

- Write tests in the form `cantor.tests.<name> : '{IO, Exception} [Result]`. Put them in `test/unit/` (a file named after the source file it tests, `test/unit/<NN>_<name>_tests.u`). Definitions whose names start with `cantor.tests.` are run automatically.
- The entry points are `cantor.main` (the build tool) and `cantor.worker.main` (the worker).
- Definitions deleted from the codebase do not disappear with `sync`. When you want a clean state, run `reset` (it finishes quickly). If `sync` fails and the error touches a definition that is not in the sources or an ambiguous name (`ambiguous`), run `reset` and retry.
- `tools/dev.sh sync` makes UCM load a **copy** of the sources. When a loaded file redefines a definition in the codebase, UCM rewrites that file (sometimes deleting it), so the sources are not loaded directly.
- A `structural type` is the same type if its structure is the same. Make a type you want to distinguish a `unique type` ([ActionSpec composition](../design/execution/action-spec.md)).
- **Run `tools/ci.sh --fast` before committing, and `tools/ci.sh` on what is about to reach `main`** ([merge queue](#merge-queue)). If previously loaded definitions remain in the codebase, tests can pass even when a file is missing from the packages.

## How to use the first vertical slice

```text
export CANTOR_WORKER_BIN=.cantor-dev/bin/cantor-worker
export CANTOR_UCM_RELEASE="$(cat .cantor-dev/bin/.ucm-release)" # exact UCM release used for the bundles
export CANTOR_FRONTEND_CODEBASE=.cantor-dev/codebase   # UCM codebase holding cantor's definitions
export CANTOR_LIB_DIR=packages                              # sources of cantor's library (used for the bundle cache key)
.cantor-dev/bin/cantor build //hello:shout   # launcher. The main binary is cantor-bin. Exit status: design/execution/cli.md
```

- A target is written in each package's `BUILD.u` by **directly constructing** a `TargetSpec` value. Define `targets : cantor.Configuration -> [cantor.TargetSpec]` (it can read the configuration's settings and change the contents of the Action). `cantor.toml` is required at the repository root. [Helpers](../design/language-rules/build-helpers.md) shorten this. For an example, see `test/e2e/hello-basic/01-first-build/tree/hello/BUILD.u`.
- `BUILD.u` is compiled by UCM, and the build tool loads it as a bundle. The bundle is cached in `<store>/plan-cache/compile/` under a key determined by the contents of `BUILD.u` and the fingerprint of the library (the source and version of `CANTOR_LIB_DIR`).
- The repository root is the nearest ancestor directory with `cantor.toml`. Sources are read by paths relative to that root, such as `hello/input.txt`.
- Outputs are placed in `cantor-out/<package>/<name>/` and the store in `~/.cache/cantor/store/<repository id>/` ([location](../design/storage/local-store.md#location); changeable with the environment variable `CANTOR_STORE`, which must be an absolute path; empty means unset).
- UCM is specified with `CANTOR_UCM` (default `ucm`).

## Linux worker (container on macOS)

On Apple silicon macOS, a Linux arm64 worker can be run in a colima (docker) container ([sandbox](../design/hermeticity/sandbox.md#linux-worker-on-macos-container)).

| Operation | Content |
| --- | --- |
| `tools/linux-worker/build.sh` | Builds the base image and the worker image. Run again after changing `packages/`. |
| `tools/test/linux_worker_test.sh` | Runs the unit tests for tree, mode, worker, and sandbox in a Linux container. |
| `CANTOR_E2E_LINUX=1 tools/test/e2e.sh hello-linux` | The e2e with `--platform linux-arm64`. The store is created under the home directory (`test/e2e/hello-linux/env`). |

The base image pins its own Linux UCM release, verifies the token reported by `ucm version` while building, and exports it through image `ENV CANTOR_UCM_RELEASE`. Do not pass the host macOS `CANTOR_UCM_RELEASE` into the Linux worker. The containers are disposable (`docker run --rm`) and are visible in `docker ps` only while these run. With a [self-built UCM](#self-built-ucm) on the host, set `CANTOR_LINUX_UCM_DIR` to a linux-arm64 build of the same commit: otherwise the worker rejects Function Actions (runtime mismatch). `tools/ci.sh` runs them only with `CANTOR_CI_LINUX=1` (docker is a prerequisite; `tools/test/linux_ci.sh` builds the images and runs the Linux unit tests and `hello-linux`).

## Packaging

`tools/package.sh` builds `dist/cantor-<version>-<os>-<arch>.tar.gz` (see [packaging](../design/build-sources/packaging.md)); `tools/test/package_test.sh` unpacks it into an empty place and runs e2e cases with it. The archive needs UCM of the version recorded in it on the PATH.

`tools/bench/remote_io.sh <latency ms>` measures the build tool against a delayed test S3 server (see `docs/development/spikes/client-io.md`); `CANTOR_IO_JOBS` bounds the build tool's concurrent store requests (default 8, 1 = serial). `BENCH_TREE_FILES`, `BENCH_MANY_TARGETS` and `BENCH_JOBS` select the workload, and `CANTOR_TREE_PACKS=0/1` compares per-file and packed trees. `tools/test/remote_tree_pack_test.sh` checks whole trees, subpaths, legacy fallback, small trees and a separate worker against S3.
