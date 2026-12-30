# Spike: sub-Actions requested by a running Action

Issue: cantor-r2q0. Follow-up to approach B of [one cached Action per compiler invocation](rust-per-invocation-actions.md), which was not built. The idea: an existing build tool (cargo, make, ...) runs as one outer Action, and a shim at its official hook (`RUSTC_WRAPPER`, `CC`, `go -toolexec`) turns each compiler invocation into an ordinary cached Action that cantor runs in a sandbox holding only the inputs the shim declares. No syscall or process interception, and no API for the shim to store results. No core change was made.

## Result

Feasible, and better founded than approach B assumed: because cantor runs the invocation itself on the declared inputs, an incomplete declaration makes the compile fail instead of storing a wrong result. The price is a small adapter per compiler, not per build tool, and three things the core has to provide: a request / reply channel, lending the outer Action's slot, and on macOS a placeholder for the repository root.

## Method

Scripts: `tools/spikes/sub_actions/` (`run.sh <scratch>` repeats everything).

- `shim.py` records argv, environment and directory of each invocation and runs it.
- `probes/rust.sh` builds the `rust-workspace` fixture with cargo, with cases added that stress input enumeration: `include_str!` of a file outside `src/`, an environment variable set by `cargo:rustc-env`, `env!("CARGO_MANIFEST_DIR")` and `file!()`, and a proc macro that reads a file of the calling crate without telling the compiler. `probes/c.sh` is a make project with `__has_include`, a generated header, a header next to the sources and an `#include` of `../data/`.
- `replay.py` moves the original tree away and runs each recorded invocation in a directory holding only the declared inputs, twice, under two roots of different lengths. It compares the key (argv, environment and input digests with the root replaced) and the output bytes.

macOS arm64 (rustc 1.101.0-nightly, Apple clang through `cc`), and Linux arm64 in a `rust:1-bookworm` container (rustc 1.101.0, gcc 12.2). Not isolated by the replay: the toolchain, system headers and the linker come from the host, and the replay is not cantor's sandbox. Not covered: registry crates, `go -toolexec`, cmake.

## 1. Can the shim enumerate a sufficient input set before running the compiler?

Yes, with a per-compiler adapter. Same results on both platforms.

| Adapter | What it declares | Result |
|---|---|---|
| rustc, coarse | the package directory, `OUT_DIR`, externs transitively; `CARGO*` variables | fails: the variable of `cargo:rustc-env` is not declared |
| rustc, scan | what a `--emit=dep-info` pre-pass lists (files and `env-dep` variables), externs | fails: the proc macro's untracked file is missing |
| rustc, union of both | | every unit succeeds |
| C, coarse | the source directory and `-I` directories | fails: `../data/table.inc` |
| C, scan | what a `cc -M` pre-pass lists | every unit succeeds |

For rustc the adapter needs:

- the union above. A proc macro may read any file, and the package directory is where it usually looks. One that reads elsewhere fails, and the user has to declare the file.
- **the `.rlib` next to each `.rmeta` when the unit links** (binary, proc macro, dylib). No argument names it.
- the closure of externs taken from earlier invocations, not the whole `deps/` directory, whose content depends on build order (and would make keys unstable).

The generic core needs only a list of input files, environment variables, argv and outputs. Everything language-specific stays in the adapter.

What the sandbox guarantees is that a cached result is a function of the declared inputs. It does not guarantee the result a plain build would give: a tool that treats a missing file or variable as "absent" instead of failing gives another result, consistently. Both pre-passes list the files that exist when they run, so a header that newly shadows another appears in the next key.

The pre-pass runs on every invocation, hits included. On a generated crate of 4000 small items it took 0.27 s against 3.0 s (metadata) to 15 s (optimised compile). Macro-heavy crates were not measured; dep-info includes macro expansion.

## 2. Are keys and outputs stable across sandbox paths?

The build tools are: cargo and make made identical command lines from two locations once the root was replaced, on both platforms.

The outputs are identical **when both runs use the same root** (rustc on both; C objects on both; C links on macOS also need `ZERO_AR_DATE=1`, or the linker records the objects' times). Under different roots:

| | Without flags | With flags |
|---|---|---|
| rustc libraries | differ | equal with `--remap-path-prefix` |
| macOS linked outputs | differ | equal with `-install_name` for dynamic libraries, `-oso_prefix` and `ZERO_AR_DATE=1` |
| C objects with `-g` | differ | equal with `-ffile-prefix-map` |
| `env!("CARGO_MANIFEST_DIR")` | differ | **still differ**, and so do all crates that depend on it |

Differing outputs do not make a result wrong. They lower the hit rate after a result was built a second time (another machine, eviction), and only then: a cache hit returns the same bytes.

Consequences for cantor:

- On Linux the Action sandbox is always at `/sandbox`, so sub-Actions can see exactly the paths of the outer Action. Nothing is needed.
- On macOS the sandbox path changes per attempt, and cargo passes absolute paths in argv and environment. Without help every outer attempt gives new sub-Action keys. The core needs **a placeholder for the repository root** in a sub-Action's argv and environment, in the key and expanded by the worker. The adapter adds the flags of the table with the same placeholder. `env!` of a path remains unshared and, at run time, points into a sandbox that is gone.

## 3. Sketch for the core

**Request.** The transport of [early outputs](../../design/execution/early-outputs.md) already works in a network-disabled sandbox: a helper writes a request atomically into the Action's private area. `cantor-worker --sub-action <control> <request>` would do the same and block until a reply file appears. The request lists argv, environment, input paths, output paths and capabilities; the worker adds the input digests after putting the files into the CAS.

**Who decides.** Workers only read the Action Cache. The request therefore goes worker -> broker -> client, which looks up the Action Cache, schedules a miss as a job, stores the result, and replies client -> broker -> worker. The first leg is like the `early` frame; the reply is new. The worker writes the result's outputs into the outer sandbox and returns exit status and logs to the shim. The local pool follows the same path.

**Slot and deadlock.** A waiting outer Action holds its worker, so with one worker nothing can run the sub-Action. Lend the slot: while its Action waits, the worker may be assigned that Action's own sub-jobs. This guarantees progress with `-j1` and with external brokers, whose workers cannot be spawned on demand. Other free workers take the rest. Sub-Actions cannot request sub-Actions at first, so one level of lending is enough. The outer tool's own parallelism should be high (it is mostly waiting); work it does itself, such as build scripts, is not counted by the scheduler.

**Outer Action.** Its key is unchanged: its declared inputs, which include the shim and adapter. Sub-results do not enter it. A sub-Action may only read what the outer Action has: its declared inputs and files it produced; the same platform, and no more network. Time spent waiting should not count against the outer timeout.

**Progress.** Sub-Actions are not graph nodes. Show them as counts under the outer target (`ran` / `cached`), with the log of a failed one.

**Nondeterministic build scripts** run inside the outer Action. If `OUT_DIR` differs between runs, that crate and its dependents miss. Nothing becomes wrong.

**Pipelining.** cargo starts dependents when rustc reports the `.rmeta`. A sub-Action that returns only at exit loses that parallelism. Early outputs exist, but need a wrapper inside the sub-Action that publishes when rustc reports the file, and a streamed reply so that the shim can report it to cargo. Leave it out of the first version and measure the cost.

## 4. Spec changes

- [Action semantics](../../spec/execution/action-semantics.md): an Action is a leaf today. An Action that requires the capability may request sub-Actions while it runs; their restrictions (inputs, platform, network, depth, timeout) and what a failure means for the outer Action.
- [Action Cache identity](../../spec/caching/action-cache-identity.md): a sub-Action has an ordinary key; the root placeholder; only cantor stores results.
- [Scheduling](../../spec/execution/scheduling.md): a waiting Action does not prevent its sub-Actions from running.
- [Results of a build](../../spec/execution/build-results.md): how sub-Actions are reported.

## Recommendation

Follow-ups: spec (cantor-ymfm), cost spike (cantor-cjqc), core (cantor-1q65), C/C++ adapter (cantor-gpm0), rustc adapter (cantor-shv9).

**Build it, narrowly.** Approach A (a generator that makes one target per unit) stays the better way where the tool can describe its units before building, as cargo can. This facility is for what A cannot do: make, cmake and other builds that only reveal their invocations by running, and keeping a cargo project's own build logic without a rule that has to follow it.

First version: command Actions, one level, no pipelining, C/C++ adapter first (the smallest: `-M` and prefix maps), rustc second. Before the implementation is committed to, two costs that this spike could not measure should be: the round trip of a sub-request through the broker, and staging a toolchain tree for every small compile (cantor-f46r). If either is of the order of a compile, hits still pay but misses get slower than a plain build.
