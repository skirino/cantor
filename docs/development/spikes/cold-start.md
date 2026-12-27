# Spike: cold start of the frontend (BUILD.u compile)

Issue: cantor-9ts. UCM release/2.0.2, macOS arm64 (8 cores), 2026-12-19. Measured with `tools/bench/cold_start.sh`: a repository of N packages (three targets each) loaded by `cantor query validate`.

## Measurements

Wall-clock seconds.

| Packages | cold (empty store) | warm (plan-cache hit) | one BUILD.u edited | a library source changed |
| --- | --- | --- | --- | --- |
| 1 | 2.7 | 0.64 | 1.8 | 1.7 |
| 10, one UCM process per BUILD.u in turn | 11.5 | 0.70 | 1.75 | 11.3 |
| 10, compiled together (4 at a time) | 6.5 | 0.71 | 1.75 | 6.8 |
| 30, 4 at a time | 18.6 | 0.82 | 1.92 | 18.4 |
| 30, 8 at a time | 16.3 | 0.90 | 1.94 | 16.7 |

What one compile costs (single package, same machine):

| Step | Seconds |
| --- | --- |
| `ucm run.file` of an empty program (process start, opening the codebase) | 0.53 |
| `ucm run.file` of one BUILD.u with its driver | 1.13 |
| of which typechecking the BUILD.u (10 `load`s in one process: 5.1 s) | about 0.45 each |
| of which running the driver and serializing the closure | about 0.13 each |
| 10 BUILD.u in one UCM process (transcript with `load` and `run`) | 6.4 (0.64 each) |
| 10 `run.file` processes at once on one codebase | 4.5; 40 packages 8 at a time: 19.7 (serially 45) |

## Findings

1. **A compile is about 1.1 s per BUILD.u, linear in the number of packages**, and a warm load is below 1 s for 30 packages. 100 packages cold is about 110 s serially, about 55 s with the change below (extrapolated). A change to one BUILD.u costs one compile.
2. **The time is typechecking and process start, not running the driver or serializing the closure** (the bundle of a three-target package is 3 KB).
3. **Several `run.file` processes can use one codebase at once** (read only). A UCM transcript that loads many files in one process is faster per file (no repeated start) but writes to the codebase, so it cannot run concurrently on one codebase.
4. **A library change recompiles every BUILD.u** (the fingerprint covers the library sources): 10 packages 11.3 s, the same as cold. This does not happen to users of a released cantor (the library does not change between builds; a new version or a new rule-library pin changes it, correctly), only to cantor's own developers. Test sources are no longer part of the fingerprint.

## Decisions

- **Compile independent BUILD.u files together**: `cantor.frontend.precompile` compiles the BUILD.u files that are not in the compile cache, at most `CANTOR_COMPILE_JOBS` (default 4) UCM processes at a time, before the sequential load; used by `build`/`test` (the packages named, and each wave of dependencies) and by `query validate`. Result: 1.7x (4) to 2x (8) faster cold on 8 cores, bounded by the cores and by UCM itself. A compile that fails is reported by the sequential load, for its package, as before.
- **The key stays the content of the BUILD.u and the fingerprint, not the hash of the definition closure.** The closure is known only after the typecheck, which is the cost that the cache is there to avoid; a key from the hash would need the work that it should save. What the spec's wish (an unrelated change does not invalidate) needs is achieved per package already (each BUILD.u is its own module and cache entry: editing one costs one compile; an unrelated package or file costs nothing), and for the library by the fingerprint, which a released cantor does not change. A narrower fingerprint (only the library definitions a BUILD.u uses) would need the resolved names of the BUILD.u, which UCM does not give cheaply.
- **No module-level incremental compile inside a BUILD.u**: the typecheck of a typical BUILD.u is about 0.3 to 0.45 s, mostly fixed cost; splitting it would not pay.
- **No daemon for now**: the process start is half of the per-package cost, and the earlier measurement of a resident `ucm mcp` (0.6 s per evaluation, `ucm-integration.md`) did not beat it. Revisit if packages are in the hundreds and the compile time is still the complaint (compile together in one process per worker, with copies of the codebase, was not conclusive here).

Not measured: more than 30 packages, a larger BUILD.u, a slower disk.

## Warm builds, and what a resident engine could save (2026-12-26)

Measured to decide whether to go on with the resident engine (cantor-g29m). Repositories of N packages of three small targets each (`tools/bench/cold_start.sh` layout), everything cached, median of 7 runs, macOS arm64 with a load average of 4 to 7. Times in seconds.

| packages | `version` | `query validate` | `build //...` | build of one target |
|---|---|---|---|---|
| 1 | 0.96 | 1.01 | 1.08 | 1.07 |
| 10 | 0.97 | 1.32 | 1.74 | 1.08 |
| 30 | 0.97 | 2.08 | 3.25 | 1.07 |
| 100 | 0.97 | 5.43 | 9.79 | 1.09 |

- **Starting the process takes about 1 s**, and it follows the size of the compiled code: `cantor-broker` (26 MB file) 0.16 s, `cantor-worker` (30 MB) 0.59 s, `cantor-bin` (36 MB) 0.96 s; a bundle that only prints a line (24 MB) 0.02 s.
- A build of one target is almost all startup.
- Loading cached packages is cheap. A second measurement timed it directly: `query targets`, which loads every package and does nothing else, took 1.12 s for 30 packages and 1.39 s for 100, against 1.01 s for `version`; the frontend steps summed to about 0.1 s and 0.4 s. (An earlier version of this note put it at 45 ms a package by reading `query validate` as loading; that was wrong.)
- The rest of the time of the whole repository is in what comes after loading: `query validate` 2.1 s and 5.4 s, so about 1 s and 4 s of graph validation; `build //...` 3.0 s and 8.8 s. How the build's time divides between validation, cache checks and writing outputs has not been measured.

A resident engine keeps loaded packages, so it could save at most about 0.1 s for 30 packages and 0.4 s for 100. It does not keep graph validation across sessions (design), it does not remove the startup while the command line is `cantor-bin` itself, and the cache lookups and output writing remain. Retaining loaded packages was therefore not implemented.

## Graph validation and cached targets (2026-12-27)

Issue: cantor-29h0. The same repositories, self-built UCM (below), median of 5 runs, macOS arm64, load average about 5. Times in seconds, before -> after.

| packages (targets) | `query targets` | `query validate` | `build //...` |
|---|---|---|---|
| 100 (300) | 0.95 | 4.92 -> 1.02 | 9.62 -> 3.08 |

The time in validation was:

- a `find` process for every directory on the way to every output, to ask whether it is a symbolic link (there is no such question in `lib.base`); now asked once per directory that has to be entered (about 2.9 s);
- output roots compared in pairs, folding both paths each time; now each looks up its own folded prefixes (about 1 s);
- a dependency closure per target to look for cycles; now one over all targets unless there is one.

What is left of a cached `build //...` of 300 targets is about 1.5 s after loading (about 5 ms a target) for keys and cache lookups; `--digest-only` takes the same, so writing the outputs is not a factor. Not profiled further.

## What the startup is: decoding the compiled program (2026-12-26 to 2026-12-27)

Issue: cantor-uugl. UCM release/2.0.2, macOS arm64.

### Cause

Startup is the deserialisation of the compiled program in UCM's runtime. A `.uc` with an altered version string is decoded and rejected without running, and that alone allocates 3.055 GB of the 3.108 GB of a full `cantor-worker` start (`.uc` 6.2 MB, maximum residency 53 MB): about 500 bytes allocated per byte of code. All code of a bundle is decoded whatever it goes on to run, so every child mode of `cantor-worker` pays it too. It does not depend on the launch method (`bundle` and `run.compiled` are alike; JIT off).

The decoders in `unison-runtime` are polymorphic over their monad and were not specialised by GHC. Adding

```haskell
{-# OPTIONS_GHC -fexpose-all-unfoldings -fspecialise-aggressively #-}
```

to the modules of the decoders removes almost all of the allocation.

### Effect

The same `.uc`, release/2.0.2 with and without the pragma:

| program | allocation | time |
|---|---|---|
| `cantor-bin` | 5.39 GB -> 0.29 GB | 2.1 s -> 0.34 s |
| `cantor-worker` | 3.08 GB -> 0.175 GB | 1.2 s -> 0.21 s |
| `cantor-broker` | 0.72 GB -> 0.045 GB | 0.25 s -> 0.07 s |

With bundles made by the specialised build, `cantor version` takes 0.19 s (median of 5; 0.96 s in the table above, measured on another day under another load). The unit tests, e2e cases and test scripts of `tools/ci.sh` pass with it on macOS arm64.

### What we do until a release has it

- cantor-build uses a self-built UCM: release/2.0.2 plus the pragma ([how to build it](../dev-workflow.md#self-built-ucm)).
- The change was proposed upstream as [unisonweb/unison#6456](https://github.com/unisonweb/unison/pull/6456), against trunk.
- Self-built bundles are not minified and are several times larger (`cantor-bin` 121 MB; 36 MB with the release).

## Cached builds of many packages (cantor-0ag3, 2026-12-27)

A cached `build //...` grew faster than the number of packages: `loadPackages` checked its queue (one entry per dependency) against lists of the packages seen and loaded, and computed the library fingerprint twice for every package. With sets and one fingerprint per load, medians of five runs of the two versions taken in turn on a loaded host (load 8 to 28, three targets a package, everything cached):

| packages | `build //...` before | after | `query targets` before | after |
|---|---|---|---|---|
| 100 | 6.6 s | 2.8 s | 2.9 s | 1.7 s |
| 300 | 9.3 s | 2.0 s | 2.5 s | 1.3 s |

The two rows were taken at different loads and are not to be compared with each other. The earlier figures in this note for loading many packages include the repeated fingerprint.
