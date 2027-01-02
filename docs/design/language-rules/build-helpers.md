# Helpers that make a BUILD.u short

Implementation: `packages/cantor-api/13_dsl.u` (`cantor.dsl.*`). Checked by the e2e case `hello-dsl`, whose three packages are the ones of `hello-basic`, `hello-test` and `hello-parallel` written with the helpers: the output of every step is the same as that of the original case.

The helpers are ordinary library functions that build the same `TargetSpec` / `ActionSpec` values as writing them out (the engine knows nothing about them), so a rule library can define its own in the same way. They exist because a `BUILD.u` is the first thing a user sees: spelling out a `TargetSpec` costs 15 lines per target.

## The vocabulary

| | |
| --- | --- |
| `here`, `package "hello"` | the package a BUILD.u belongs to (a value to pass to `target` and `src`); `here` is appended by the frontend to the file it compiles (at the end, so that line numbers do not change), `package` names one explicitly |
| `targets = targetsOf [a, b]` | the `targets` of a BUILD.u when it is just a list |
| `sh tools "script"`, `tool tools "name"`, `rootTools` | the bundle's shell with its commands as `PATH`; a command's path; the tree of the root package's bundle |
| `withTools tools spec` | the bundle as input, dependency and `PATH` of a `TargetSpec` written by hand that runs its commands |
| `shellTools config here` | the [standard shell tool bundle](../hermeticity/shell-tools.md) (bash, coreutils, GNU grep, sed, gawk, findutils, tar, gzip, xz): specs and the tree to declare as an input |
| `fetch here "n" url sha "file"`, `locked here "n" "aqua:o/t" "file"`, `lockedFile here "n" "aqua:o/t" "file"` | a pinned download, an executable tool or a non-executable archive pinned by `mise.lock` (`packages/cantor-api/89_dsl_tools.u`, which needs `88_fetch.u`). `lockedOn` / `lockedFileOn` take a platform before `here`, for a BUILD.u that selects the entry with `Configuration.platform` |
| `function here "n" f inputs outputs` | a pure byte-file-map Action: exact regular-file input bytes go in under canonical paths and it returns either a diagnostic or output bytes by package-relative declared path (`packages/cantor-api/89_dsl_tools.u`) |
| `target p "name" cmd` | the target `//hello:name` that runs `cmd`; the dependencies come from the inputs, the default outputs are the package-relative declared outputs |
| `alias here "n" ref`, `aliasAs here "n" "dir/new" ref` | a pure graph alias at `hello/n` or `hello/dir/new`; exact file/tree/subpath content, no copy Action (`packages/cantor-api/13_dsl.u`) |
| `fileSubpath ref "dir/file"`, `treeSubpath ref "include"` | an explicit file or directory inside a tree, at the base tree's canonical path plus the tree-relative path; the intended form is frozen |
| `sh "script"`, `cmd [argv]` | the command (shell script or argv) |
| `copy rootTools here (src p "in.txt") "out.txt"` | the bundle's `cp` from the input's canonical path to the target's canonical output path; `target p` supplies the output package |
| `\|> needs other "path"` | an input that is a complete output or alias of another target (and the dependency), at its own canonical path |
| `\|> reads ref`, `src p "file"` | an Artifact input with no renaming; a repository source selected relative to package `p` |
| `\|> outFile "path"`, `\|> outTree "path"` | a package-relative declared (and default) regular-file or tree output; actual collection must match |
| `\|> after other` | a dependency that no input implies |
| `\|> env "K" "V"`, `timeout n`, `network` | environment, time limit, network policy (defaults: none, 600 s, off) |
| `\|> onHost` | build-tool host platform and base environment instead of the configuration's target |
| `\|> requires "x86-64-v3"` | a [capability](../execution/worker-capabilities.md) the worker must provide |
| `\|> testedBy testCmd`, `outputOf p "name" "path"` | the test of the target, which takes the target's outputs |
| `cantor.python.application here "n" env main modules resources` | a Python application that runs outside the build: the outputs `n` (launcher) and `n.runtime` (interpreter, modules, resources), from an environment wrapped by `cantor.python.environment` (`packages/cantor-python-rules/90_python.u`, a [library the repository lists](../build-sources/rule-libraries.md#libraries-of-the-repository), [direct execution](../execution/direct-execution.md)) |

## Before and after

`hello-basic` (3 targets), `hello-parallel` (3 targets, a diamond), `hello-test` (4 targets, 3 tests):

| package | lines written out | lines with the helpers |
| --- | --- | --- |
| hello (greeting, shout, other) | 53 | 12 |
| p (a, b, c) | 53 | 8 |
| t (pass, fail, broken, lib; tests) | 89 | 21 |
| tc (jq pinned by mise.lock, one use) | 35 | 15 |

```unison
greeting = target here "greeting" (copy rootTools here (src here "input.txt") "greeting.txt")
shout =
  target here "shout"
    (sh "/usr/bin/tr a-z A-Z < hello/greeting.txt > hello/shout.txt" |> needs greeting "greeting.txt" |> outFile "shout.txt")
targets = targetsOf [greeting, shout]
```

The user-facing description is [Writing a BUILD.u](../../guide/build-files.md).

## Canonical paths and aliases

A `Cmd` stores `[ArtifactRef]` rather than `(sandbox name, ArtifactRef)` pairs. Literal argv helpers
require the author to use canonical repository-relative paths. Convenience builders such as `copy`
retain a small abstract argument form (`InputPath` or `OutputPath`); `target p` resolves those forms
using the input ownership and `p` when it constructs the final `ActionSpec`. It never searches the
host filesystem or invents a generated namespace. `outFile`/`outTree` create `OutputDecl` values,
and `outputOf` continues to name their package-relative declarations, while `src p` creates a
repository-qualified `SourceRef`. Finalization of abstract arguments must happen inside `target p`
for both its ordinary Action and any attached test Action; calling an old `toAction` before the
package is known cannot expand output placeholders safely.

`needs` does not take an input name and `reads` takes only the reference. Dependency edges deduplicate,
but Artifact occurrences remain until tree validation; identical regular files may coalesce only
afterwards. Exceptional rebinding uses `alias`/`aliasAs`, which erases to an `AliasProduction` with
the original producer dependency instead of inserting `/bin/cp`. `fileSubpath`/`treeSubpath`
construct an explicitly kinded `SubpathRef`; they do not lengthen an `OutputRef`'s declaration until
the engine happens to find a matching output prefix or infer the form from a runtime digest. The [common path and alias design](../artifacts/canonical-paths.md)
defines scheduling, key, validation, and materialization behavior.

A Share-installed rule library receives `Pkg`/label arguments from its caller and uses these same
constructors. Its Share namespace supplies code only: sources and generated outputs remain in the
caller's package. External tools and data are explicit local target outputs, optionally rebound by
local alias targets.

Higher-level application rules use these constructors to package complete target-owned default outputs. For example,
a Python application helper can generate an executable launcher RegularFile and copy an environment/dependency
ArtifactTree into a disjoint sibling runtime tree. Its typed Provider identifies the entry point; the core does not
need a Python rule kind or application flag. The concrete contract is in
[direct execution](../execution/direct-execution.md#concrete-python-application-and-generated-launcher) and is not
implemented by these low-level helpers.

## Function declarations

`cantor.api.internal.fn.action` stores both the function value and the digest of its serialized envelope in the plan-only `cantor.Execution.Function` of the `ActionSpec`. This keeps `BUILD.u` evaluation pure and lets instantiation-cache hits retain enough information to publish into the currently selected execution store. The engine publishes only the selected dependency closure, deduplicated by the pure declaration digest. Since collecting serialized code needs IO, that declaration digest is not the executable object reference: publication replaces it with the content digest of the one packed value-plus-closure object. An existing packed object is the durable completion record. Dynamic expansions and test Actions use the same publication boundary. Query-only operations inspect the declaration without publishing it.

Function declaration helpers use the byte-file ABI below; the declaration remains pure and publication supplies its runtime identity.

### Decided byte-file ABI

```unison
cantor.api.internal.fn.action :
  ([(Text, Bytes)] -> Either Text [(Text, Bytes)])
  -> [cantor.ArtifactRef]
  -> [Text]
  -> Text
  -> cantor.ActionSpec

cantor.dsl.fnAction :
  ([(Text, Bytes)] -> Either Text [(Text, Bytes)])
  -> [cantor.ArtifactRef]
  -> [Text]
  -> cantor.ActionSpec

cantor.dsl.function :
  cantor.dsl.Pkg
  -> Text
  -> ([(Text, Bytes)] -> Either Text [(Text, Bytes)])
  -> [cantor.ArtifactRef]
  -> [Text]
  -> cantor.TargetSpec
```

The input list fixes the Artifacts visible to the function; the function receives them as pairs keyed by their canonical repository-relative paths, sorted by path, not by caller-selected names. The output list declares package-relative paths before execution, which these helpers convert to `RegularFile` `OutputDecl`s. Inputs must likewise resolve to regular files at graph/resolution time. `Right outputs` uses those package-relative keys and succeeds only if every declared output has an entry; missing entries fail, entries outside that set are ignored, and a path returned twice fails the Action. The parent qualifies returned paths and applies the ordinary canonical-output validation. `Left message` is value-level failure with `message` on diagnostic stderr and no successful outputs. These are regular-file bytes; typed values are decoded by ordinary wrapper functions rather than by making the core Action ABI generic. Directory inputs, executable outputs, symlinks, and streaming are not part of this ABI. The parent uses the resolved declaring package (empty at the root) to qualify returned entries. Function staging and protocol maps live in a private area outside the sparse repository root, so this ABI change does not alter the base environment or sealed-store boundary. The function takes and returns lists, so that its type does not depend on `lib.base`'s `Map`; the Function identity is `byte-file-list-v3` / `cantor-fn-runtime-v3`, and peers of earlier ABIs are incompatible. A function Action has no env, network or early outputs. The inputs together, and the outputs together (every returned entry, declared or not), may be at most 64 MiB (`cantor.internal.worker.functionBytesLimit`): the worker adds up the input sizes before reading any, refuses a result file that is larger than the limit plus 1 MiB of framing before reading it, and then adds up the returned bytes. The worker holds several copies of them: passing 255 MiB through unchanged took about 1.3 GiB in the worker and 1 GiB in the run child, 64 MiB about 0.5 GiB in each (measured on macOS on 2026-12-30, cantor-v2ye).

The function code does not choose the runtime identity: BUILD declarations are pure. Publication/resolution injects the identity of the detected UCM runtime, the code and value codecs, the ABI, and the Cantor executor into the erased argv. The mapping to the Action key and worker check is specified in [Function Actions](../execution/action-spec.md#function-actions-implementation).

## Python native code

No rule covers it yet. With the [C toolchain](#c-and-c), a `BUILD.u` can do the three cases (e2e `python-native`, `python-native-linux`, both slow):

- **A native wheel** is installed by `uv sync` like any package.
- **A source distribution** is built by `uv sync` when the Action of the environment reads the toolchain and sets `CC`, `CXX`, `AR` and the `PATH` to it. The compilations are not sub-Actions.
- **An extension of the repository** is an Action of `cantor.cc.sh` that reads the environment for the headers (`include/python3.13`): `$CC -shared` (macOS: with `-undefined dynamic_lookup`), and `<name>.abi3.so` or the interpreter's suffix as the file name.

Things to watch:

- A package whose extension is optional (markupsafe) installs **without it and reports success** when its compilation fails: import the extension module in a test.
- `--no-config` leaves `[tool.uv]` of `pyproject.toml` unread, `no-binary-package` included: give such choices on the command line.
- The build dependencies of a source distribution (`setuptools`) are not in `uv.lock`: without more, `uv` takes the newest that fits, and the same Action can build with another one later. Give `uv sync --exclude-newer <date>` in the command (and `uv lock` the same, which records it): then only what was uploaded before it is considered, transitive build dependencies included, and the date is in the Action key. A release that is yanked or deleted afterwards can still change the choice.
- Libraries of the OS (OpenSSL, libpq) are not provided.

## Rust

`packages/cantor-rust-rules/90_rust.u`, a [library the repository lists](../build-sources/rule-libraries.md#libraries-of-the-repository) with `cantor-rust-types`.

| Rule | What it declares |
|---|---|
| `cantor.rust.toolchain rootTools here "name" dist platform` | the fetches `name-rustc-archive` and `name-std-archive` and the installed tree `name`; returns their specs and the `Target cantor.rust.ToolchainInfo` |
| `cantor.rust.binaryLinkedBy linker linkerInputs rootTools here "n" …` | `binary`, linked by the declared executable `linker` (`-C linker`); `linkerInputs` are its other files |
| `cantor.rust.binary rootTools here "n" rust cc edition root sources check` | the program `n` compiled from the crate at `root`, directly executable (`cantor.DirectExecutionInfo`); `check` is an optional test command |

- The toolchain is the caller's `cantor.rust.Dist` (two URLs and their SHA-256). `cantor.rust.dist_1_100_1_aarch64AppleDarwin` is one to use; nothing is chosen implicitly.
- Toolchains of different names coexist in one package.
- The archives are unpacked and installed by the [shell tool bundle](../hermeticity/shell-tools.md) given to `toolchain`; `binary` runs its command with the shell of the bundle given to it (cantor-ccvd.4).
- **The linker is declared**: `binary` links with `bin/cc` of the [C toolchain](#c-and-c) given to it, for the same platform, and takes nothing of the host. The frameworks of macOS cannot be linked that way (no SDK is an input, [decision](#what-stays-of-the-host)); `binaryLinkedBy` takes another linker, and its compilation requires [`host-commands`](../hermeticity/sandbox.md#host-commands). Test: e2e `rust-hello` (slow).
- `binary` compiles one crate. A workspace is built either by cargo ([below](#cargo)) or as one target per crate from discovery (`test/e2e/rust-workspace`).

Example: `test/e2e/rust-hello/01-build-hello/tree/rust/BUILD.u`.

### cargo

`packages/cantor-rust-rules/91_cargo.u`. It keeps the project's own build by cargo and caches each compilation of a crate through [sub-Actions](../execution/sub-actions.md).

| Rule | What it declares |
|---|---|
| `cantor.rust.toolchainWithCargo rootTools here "name" dist cargo platform` | `toolchain` with cargo in the same tree |
| `cantor.rust.cargoShim rootTools here "n" rust cc` | the program `n`: the `RUSTC_WRAPPER`, compiled from the source that the library holds |
| `cantor.rust.cargo rootTools rust cc shim "script"` | a command like `cantor.dsl.sh` with cargo on the `PATH`, the shim set, the compilers of `cc` and sub-Actions allowed |
| `cantor.rust.hostCargo rootTools rust shim "script"` | `cargo` with the linker and C compilers of the host; not hermetic |
| `cantor.rust.vendor rootTools here "n" "Cargo.lock"` | the [crates of crates.io](#crates-from-cratesio) that the lockfile names, and the tree `n` of their sources |
| `cantor.rust.vendored tree command` | the command with cargo taking those crates from the tree |

```text
(toolchain, rust) = cantor.rust.toolchainWithCargo rootTools here "toolchain" dist cargo platform
(ccSpecs, cc) = cantor.cc.toolchain rootTools here "cc" platform
shim = cantor.rust.cargoShim rootTools here "cargo-shim" rust cc
app = target here "app"
  (cantor.rust.cargo rootTools rust cc shim "cd ws && cargo build && cp target/debug/app app" |> reads (src here "Cargo.toml") |> ... |> out "app")
```

- **There is no network and no registry** in the command: dependencies from crates.io are [fetched by the rules](#crates-from-cratesio) or vendored in the repository (`cargo vendor` and `.cargo/config.toml`). `Cargo.lock` has to be up to date, since inputs cannot be rewritten.
- **The linker and the C compiler** are those of the [C toolchain](#c-and-c) `cc`: build scripts find them in `CC`, `CXX` and `AR`, and cargo links with it. A compilation that links takes the toolchain tree as an input. `hostCargo` uses the host's instead, requires [`host-commands`](../hermeticity/sandbox.md#host-commands) and puts the output of `cc --version` in the environment of every compilation that links. A build script that runs other programs of the host (cmake, pkg-config) works only with `hostCargo`.
- **What becomes a sub-Action**: a compilation of a crate with `--out-dir`. Queries, incremental compilation, response files, a failing pre-pass and inputs through symbolic links run as they are. Build scripts are compiled by sub-Actions and run by cargo, inside the outer Action.
- **Inputs** of a compilation: the toolchain, what a `--emit=dep-info` pre-pass lists, every file of the package directory and of `OUT_DIR` (a proc macro may read any of them without saying so; the tree of fetched crates is left out, and of the toolchain only the tree as a whole is an input), the directories of `-L native`, the C toolchain when the unit links (as a whole, also where it lies in a package directory), the `--extern` files with those of their own dependencies, and the `.rlib` next to each `.rmeta` when the unit links. A proc macro that reads elsewhere fails in the sub-Action.
- **Environment**: the `CARGO*` variables, `OUT_DIR` and the variables that the dep-info names with `env!`.
- **Outputs** are written to a directory of the sub-Action, taken as a tree and moved to cargo's `--out-dir`. The dependency file is the one of the pre-pass.
- **Not supported on macOS: a path of the sandbox that is compiled into a program**, as `env!("CARGO_MANIFEST_DIR")` does, and used when the program runs. A sub-Action has a sandbox of its own, which is gone afterwards, so a test that opens a fixture by such a path does not find it (one that skips when the file is absent passes without testing anything). Use paths relative to the working directory or read the variable at run time. Linux has fixed paths.
- **Pipelining**: the compilation of a library that does not link asks for its `.rmeta` as an early output. Inside the sub-Action the shim runs `rustc` and publishes the file when `rustc` says it is written; outside, it tells cargo when the file is in place.
- **Cost**: a hit is about 0.1 s. 8 crates that depend on each other in a chain, on an M-series Mac in release mode: 9 s when all of them are compiled again, against 5 s with plain cargo. A store that has not run this many compilers at once takes longer (22 s in all from an empty one): macOS checks each freshly staged compiler on its first run, about 3 s, one at a time.

Tests: e2e `rust-cargo`, `rust-cargo-linux` (slow).

### Crates from crates.io

```text
(crates, sources) = cantor.rust.vendor rootTools here "crates" "Cargo.lock"
app = target here "app"
  (cantor.rust.cargo rootTools rust cc shim "cd ws && cargo build && ..." |> cantor.rust.vendored sources |> ...)
targets = ... ++ crates ++ [app]
```

- The lockfile is read while `BUILD.u` is evaluated, as `mise.lock` is. Each `[[package]]` of crates.io becomes a fetch Action of `static.crates.io`, pinned by its `checksum`; packages without a `source` are of the workspace or of paths.
- One Action unpacks all the archives into a directory source of cargo. It runs again when any crate changes; the fetches of the others stay cached. Every package of the lockfile is fetched, also those for other platforms.
- The command writes the source replacement to `config.toml` of its own `CARGO_HOME`, which a `.cargo/config.toml` of the repository overrides: that file must not replace crates.io itself.
- Git dependencies and other registries are refused: the lockfile has no checksum to pin them with.

Tests: e2e `rust-cargo-crates`, `rust-cargo-crates-linux` (slow).

## C and C++

`packages/cantor-cc-rules/90_cc.u`, a [library the repository lists](../build-sources/rule-libraries.md#libraries-of-the-repository). It keeps the project's own build (make and the like) and caches each compilation through [sub-Actions](../execution/sub-actions.md).

| Rule | What it declares |
|---|---|
| `cantor.cc.toolchain rootTools here "name" platform` | the fetch `name-archive` of zig (`"zig"` of `mise.lock`) and the tree `name` with `bin/cc`, `c++`, `ar` and `ranlib`; returns their specs and the tree |
| `cantor.cc.sh rootTools cc "script"` | a command like `cantor.dsl.sh` with `$CC` and `$CXX` set to the shim, `$AR` and `$RANLIB` to the toolchain's, sub-Actions allowed |
| `cantor.cc.hostSh cc cxx rootTools "script"` | the same with compilers of the worker's host; not hermetic |

```text
(ccSpecs, cc) = cantor.cc.toolchain rootTools here "cc" (cantor.Configuration.platform config)
app = target here "app"
  (cantor.cc.sh rootTools cc "cd app && make -j16" |> reads (src here "Makefile") |> ... |> out "app")
```

- **The toolchain** is [zig](../../development/spikes/zig-cc-toolchain.md). The programs of `bin/` are a small C program that the toolchain's own Action compiles: it runs zig as the tool its file is named after, with `-target` for the platform (Linux: glibc 2.28; macOS: 11.0 or later, as Rust and CPython build by default — `zig cc` ignores `-mmacosx-version-min` and would otherwise require 15.0), drops a `--target=` of another tool and `-Wl,--fix-cortex-a53-843419` (rustc passes it for aarch64 Linux and zig refuses it: programs that must run on an early Cortex-A53 need another linker), drops `-Wl,--exclude-libs,ALL` (CPython passes it on Linux and zig refuses it: symbols of static libraries are then exported too), links `-bundle` on macOS as `-shared` (CPython links extensions that way and `zig cc` 0.17.1 crashes on it), and keeps zig's cache under `$TMPDIR`. Being a program, it needs no shell. The platform that the toolchain runs on and the one it builds for are separate in the rule, and equal for now.
- **make** is the shell tool bundle's, where `mise.lock` pins `"conda:make"` ([shell tools](../hermeticity/shell-tools.md)). With it `sh` needs no command of the host.
- **An empty cache**: each Action that links builds the runtime libraries of its target again (seconds, more for C++; cantor-347e).
- **Debug information** on macOS differs between two builds of the same sources.
- **What becomes a sub-Action**: a call with `-c`, one C or C++ source and only options that are known to write nothing but the object and to read nothing but what the preprocessor lists. Everything else (linking, `ar` - which is not replaced -, preprocessing, assembly, unknown options, response files, a failing preprocessor, an input through a symbolic link) runs as it is, inside the outer Action.
- **Inputs** are the files that a `-M` pre-pass lists and that are in the sandbox, and the toolchain tree as a whole (system headers are in it). With `hostSh` system headers are the host's. A dependency file asked for with `-MD` or `-MMD` is written by another pre-pass in the outer Action, so that it names the outer paths.
- `-ffile-prefix-map=<repository root>=.` keeps the path of one attempt out of debug information and `__FILE__`.
- make runs recipes with the shell of the bundle (`MAKEFLAGS`), not the host's `/bin/sh`; `ZERO_AR_DATE=1` keeps macOS links of a host linker the same from attempt to attempt.
- Change directory in the script (`cd app && make`) rather than with `make -C app`: make leaves `PWD` behind, the bash of the bundle then finds the current directory by walking its parents, which the sandbox does not allow (macOS and Linux), and each shell prints `shell-init: ... getcwd: cannot access parent directories`. The build is unaffected. The same holds for `$(MAKE) -C` inside a Makefile.
- Sub-Actions that are compiling count against `-j` of the build; give make a high `-j` of its own, since it mostly waits.
- Cost: every call starts the shim and a pre-pass and asks for a result (about 0.13 s in all for a hit on an M-series Mac), and a miss adds the cost of an Action. A build from nothing of many small files is much slower than plain make (40 small files: 9 s against 0.4 s with `make -j8`; 2.4 s when every compilation is a hit).

### What stays of the host

Decided for cantor-krwi. The default rules take the compiler, linker and libc from the toolchain. What they cannot build is built with an explicitly named host form (`hostSh`, `hostCargo`, `binaryLinkedBy`), which requires `host-commands`:

- **The SDK of macOS** (frameworks) stays on the host: storing it in a shared cache depends on Apple's licence, and it was not tried as an input.
- In the host forms the key of the outer command does not hold the host compiler: it can be a hit after a compiler update that leaves the base environment as it is (cantor-umyo, for macOS).

Tests: e2e `cc-make`, `cc-make-linux`.

## What is still boilerplate, and ideas

- The two `use` lines (`use lib.base` is needed for the base library; a prelude that imports both is possible).
- Rule-library level helpers (fetch + extract a toolchain, a tree of outputs, `cargo_workspace` of cantor-3ii) belong in libraries, written on top of these.
- Layout pitfall: an argument of `target` on the line after `shout = target p "shout"` does not parse; start a new line after `=`.
