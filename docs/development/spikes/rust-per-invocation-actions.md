# Spike: one cached Action per compiler invocation (Rust as the subject)

Issue: cantor-3ii. Question: can a language rule keep the user's own build description (here `Cargo.toml` / `cargo metadata`) while the build runs as fine-grained, cached Actions, one per `rustc` invocation, **without the cantor core blocking it**? Rust is only the subject.

## Result in one paragraph

Approach (A), a generator, works with the core as it is. A discovery process (`DISCOVER.json`, no core change) reads the output of `cargo metadata` and returns one `cantor.command` target per rustc invocation. The fixture `test/e2e/rust-workspace` (4 crates: a proc-macro, a library, a library with a `build.rs`, a binary) builds in 40 s cold (most of it fetching and extracting the toolchain). Editing the util library reruns util, the crates that depend on it, and the binary, and leaves the proc-macro and the build script cached (about 10 s); editing only the binary reruns only the binary (4 s); nothing changes on a second build (1 s). Approach (B) (a `RUSTC_WRAPPER` shim) needs a core feature that does not exist (an Action calling back for sub-Actions); it is sketched below, not built.

## The prototype (approach A)

Files: `test/e2e/rust-workspace/01-build-all/tree/` (`ws/tools/cargo_units.py` is the rule; `ws/DISCOVER.json` is its one-line declaration; `rust/BUILD.u` fetches and installs the toolchain as `//rust:toolchain`, copied from `test/e2e/rust-hello`).

For each package of the metadata the tool emits:

| Unit | Action | Inputs | Outputs |
| --- | --- | --- | --- |
| proc-macro crate | `rustc --crate-type proc-macro` | toolchain tree, the crate's `src/**.rs` listed one by one | `libX.dylib` |
| library | `rustc --crate-type rlib --extern dep=libdep.rlib -L dependency=.` | as above, plus the artifacts of **all transitive** dependencies | `libX.rlib` |
| `build.rs` | one Action compiles it, a second runs it | the script; then the compiled script | `out/` (OUT_DIR), `flags.txt` (the `cargo:rustc-cfg=` lines as `--cfg` flags) |
| a crate with a build script | the library Action above, with `OUT_DIR=$PWD/out` and `$(cat flags.txt)` on the command line | plus the two outputs of the run Action | |
| binary | `rustc --crate-type bin` | like a library | the executable |

The discovery result carries a read set: `ws/cargo-metadata.json` and the `src/` directory of each crate (listings only), so a new or removed source file re-runs discovery and an edit of a file's contents does not (the Actions' own inputs cover that; see step 04 of the case).

Why `$(cat flags.txt)` and not dynamic expansion: cargo's build-script protocol lets the script decide arguments of the *later* rustc call. With a shell substitution at Action time the target graph stays static and the flags stay a cached output of the run Action. This covers `cargo:rustc-cfg`; `cargo:rustc-link-lib`, `rustc-link-search`, `rustc-env` and `rerun-if-*` work the same way (more lines into files). A rule that needs the build script to decide *which inputs exist* (for example it generates source files that the next unit lists) would need dynamic expansion (gap 2).

The case's steps (`CANTOR_E2E_SLOW=1 scripts/test/e2e.sh rust-workspace`, needs the network):

1. `01-build-all`: everything runs (toolchain archives, units, run). The output of the binary is checked (it uses the proc-macro, `OUT_DIR`, the build-script cfg and the util library).
2. `02-same-again`: all cached, discovery cached.
3. `03-edit-util`: `[ran]` util, core_lib, app, app-run. `[cached]` the macros crate and the build script compile and run.
4. `04-edit-app`: `[ran]` app, app-run only; discovery stays cached.

## Answers to the questions of the issue

1. **Thousands of targets.** Not measured here (7 targets). Nothing in the protocol limits it; the costs that matter are the discovery process's JSON size (it is parsed with the library `Json` and validated), the one-at-a-time loading of packages, and per-target cache lookups, which are concurrent (`CANTOR_IO_JOBS`). A cargo workspace with its registry crates is typically 200-600 units. **Gap:** a synthetic benchmark with ~2000 targets (cantor-3oin).
2. **Is dynamic expansion enough for build.rs?** For the arguments it was not needed (above). It would not be enough for a build script whose output defines *new units* (expansions of expansions and an added target depending on another added target are not allowed, `docs/spec/planning/dynamic-graph.md`). In Cargo such a case does not exist: build scripts do not add crates. Verdict: sufficient for Rust; keep the limits.
3. **Toolchain and registry as inputs.** The toolchain is a tree produced by an install Action from fetched archives (`rust-hello`), used by every unit as an input tree; changes of the toolchain version are changes of the Action key. The registry: `cargo metadata` gives the packages, and `cargo vendor` output or fetched `.crate` archives would be inputs. Not built in the fixture (the workspace has no external crates). Whole-tree inputs mean that every unit has the full toolchain as an input, materialised per Action in the sandbox; this is the likely per-unit cost (the Action times of step 04 were not broken down, so it is a hypothesis). **Gap:** cheaper materialisation of large, constant input trees (hard links or a read-only shared mount for a tree input; cantor-f46r; cantor-cuc2 is related).
4. **Host vs target, proc-macros.** The fixture builds everything for one platform. A real build needs the proc-macro and build script for the *host* and the rest for the *target*. A target's platform is chosen by the build, not per Action. **Gap:** an Action attribute that pins a unit to a platform (e.g. `platform = "host"`) in one build. Cross compilation is the use case; not needed for a native build.
5. **Pipelining (metadata first, then codegen).** With one Action per unit the dependents wait for the whole rlib. Cargo starts dependents when `.rmeta` is ready. Doing this needs an Action that publishes an output early (before it exits). Not available; the cost is lost parallelism on a critical path, not correctness. **Gap:** early outputs (a partial completion of an Action). Related to the engine's design of cantor-it2 (pipelining), which is another meaning of the word. A standalone rustc demonstration and the proposed production contract are in [Early outputs of an Action](../../design/execution/early-outputs.md) and [its spike](early-action-outputs.md); these do not integrate the feature into this fixture.
6. **Linker and system libraries.** The fixture ran with `PATH=/usr/bin:/bin` and the system linker `cc` of the base environment (the platform id contains the base environment). That works on macOS and on the Linux worker image. An Action that needs another linker has to bring it as an input tree. No core gap; a rule decision (declare it, or rely on the platform id).
7. **Path normalisation, reproducibility.** The sandbox gives every Action its own relative work directory, and the rules use only relative paths (`./toolchain/bin/rustc`, `-L dependency=.`), so absolute paths hardly reach the outputs. For debug info a real rule adds `--remap-path-prefix=$PWD=/` and `-C metadata=<hash of the unit>` (the unit's identity must not depend on the work directory). The outputs were not compared bit for bit across machines (not tested; same-machine reruns only).
8. **Wrapper (B).** See below.
9. **Typed information of a discovered target.** A rule that wants typed information (e.g. "this target is a Rust library with these features") needs a Provider declared in the discovery result (cantor-5h5 added `provider {type, version, value}`). The prototype does not use it: `//ws:app-run` is requested by label. A BUILD.u that wants to write `rustLibrary.deps` in typed form can read the Provider with `cantor.provider.require`. No core gap.
10. **Rule-library pinning and `EXPORTS.u`.** The rule (`cargo_units.py`) is a file of the repository here. To be reusable it must be a pinned artifact: either a fetched tool (the discovery process is a fetched executable, cantor-5h5 left that open) or Unison code in a pinned library that emits the same JSON from a `BUILD.u` with `cantor.Build` reads. Both are possible today, and neither blocks the approach; the first is the better fit for a Python/Rust implemented generator. **Gap:** "the discovery process comes from a fetched/pinned tool" (the process is today a repository file run in the sandbox; its command may be any Action inputs, so a fetched tool already works as long as it is declared; not tried).

## Approach B: wrapper (sketch)

`cargo build` itself runs as one Action (the user's `Cargo.toml` is entirely in charge), with `RUSTC_WRAPPER=cantor-rustc-shim`. For each `rustc` call the shim:

1. computes a key from the rustc version, the full argument list after path normalisation (`--remap-path-prefix`), the environment variables cargo sets for the unit (`CARGO_PKG_*`, `OUT_DIR`, the build script's outputs), and the contents of the unit's inputs (the dep-info of an earlier run, or all of `src/`);
2. asks cantor, over a loopback service the Action can reach, "do you have this result?", and restores the outputs on a hit;
3. on a miss runs rustc (locally, or sends the invocation to a worker with the inputs) and stores the outputs.

What the core must provide: (i) a service reachable from inside the sandbox through which a running Action requests sub-Actions with their own keys (the sandbox denies the network today, and an Action is a leaf of the graph); (ii) a spec decision on hermeticity: the sub-Action's inputs are only known after rustc ran (dep-info), so a hit relies on a key computed from input *contents the shim chooses*, which cantor cannot verify; (iii) what the outer Action's own cache key means when the sub-Actions answered from cache (its inputs are the whole workspace; the outer Action reruns on any change, and only its inside is fast). The honest summary: (B) gives speed (the inside cache) and remote compilation, but not cantor's own view of the graph (progress per crate, sharing per crate between machines through normal Action keys), which is what (A) gives for free.

## Core gaps (each is its own issue; none is fixed in the spike)

See the bd issues linked to cantor-3ii. Summary and the evidence:

1. cantor-f46r: cheap materialisation of large constant input trees (toolchain), answer 3 (hypothesis, step 04 reruns two Actions in 4 s).
2. cantor-ojuz: a per-Action platform (host/target) in one build, answer 4.
3. cantor-m1z5: early outputs of an Action for pipelining, answer 5.
4. cantor-3oin: a scale test of the engine and discovery with thousands of targets, answer 1.
5. (B only) A sub-Action service for running Actions and its hermeticity rule, above.

## Recommendation

Make (A) the way a language rule is written: a discovery process (or Unison code) that turns the language's own metadata into `cantor.command` targets. The core already does not block it; what is missing is performance for very large unit graphs (gaps 1 and 4) and cross-platform builds (gap 2). Do not build (B) now: it needs a new core concept (a running Action requesting Actions) whose hermeticity story is weak; revisit it only for ecosystems whose unit graph cannot be known before running (where (A) must fall back on dynamic expansion). A real `cargo_workspace` rule should additionally handle features, `Cargo.lock` registry crates (fetched `.crate` archives as inputs), `-C metadata`, `--remap-path-prefix`, and `rustc --emit=dep-info` to list inputs exactly instead of whole `src/` directories.
