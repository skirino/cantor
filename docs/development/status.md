# Implementation status

A non-normative record. The spec is the authoritative source of the intended behavior; the state of the implementation is tracked here and in bd issues. It is updated at each milestone.

## What works (checked by `scripts/ci.sh`)

| Area | Content | Main implementation |
| --- | --- | --- |
| build / test / query | `cantor build|test|query`. Multiple targets, `-k`, `--cache=rw|ro|off`, `--show-output`, `--platform`, `--env`, `-j` | `src/99_cli.u` |
| `BUILD.u` | Builds `TargetSpec` directly. `targets : Configuration -> [TargetSpec]`. UCM compiles it and it is loaded as a bundle (`Code.cache_`). The bundle is cached | `src/85_frontend.u` |
| Settings | `cantor.toml`, `cantor.user.toml` (a subset of TOML). Repository root lookup, relative labels | `src/45_settings.u`, `src/86_platform.u` |
| engine | Concurrent execution in dependency order, the same Action key runs once, progress in dependency order, fail-fast / keep-going | `src/80_engine.u` |
| Action key / cache | Canonical encoding, only successes are cached, first write wins, an entry with missing outputs is a miss | `src/30_actionkey.u`, `src/50_store.u` |
| Execution | broker (TCP), worker (registered by platform id), local pool, external endpoint (`--broker`, TCP, `ws://` or `wss://`), token authentication per role (the pool's broker takes only its own build's processes), a broker on workerd (spike, local only), S3-compatible remote object store (`CANTOR_REMOTE_STORE`; tested against a local server, not R2), sandbox (macOS: sandbox-exec, Linux: bubblewrap). A Linux arm64 worker in a container on macOS. Re-run on loss of a worker (up to 3 times), lease, interruption stops the Action. Fair sharing of a broker among connections (round robin), a limit on jobs in flight (broker's, told at connect, and the build tool's own), jobs of a closed connection dropped and cancelled, reports of why a job waits | `src/60_worker.u`, `src/62_broker.u` |
| Cross-package typing | `EXPORTS.u` + `-- cantor-import: //pkg`: one assembled file, typed `Target P` across packages | `src/85_frontend.u` |
| Frontend speed | BUILD.u files that are not cached compiled in parallel (`CANTOR_COMPILE_JOBS`, default 4); measured cold start, `scripts/bench_cold_start.sh` | `src/85_frontend.u` |
| Scale | 2000 discovered targets build and rebuild without problems (20 ms per target cold with `-j 8`, 5 ms when cached, 350 MB); `scripts/bench_many_targets.sh`, [spike](spikes/many-targets.md) | `src/83_discovery.u`, `src/80_engine.u` |
| Retention | `cantor gc`: age-based removal of plan-cache and Action Cache entries, reachability from the remaining entries for the CAS, grace for young blobs, dry run | `src/56_gc.u` |
| Object store | `cas/`, `action-cache/` (local directory, optional S3 remote), `unison-objects/` (published values and their code, fetched on demand by the loader; not used by the worker yet) | `src/50_store.u`, `src/51_uo.u`, `src/49_s3.u` |
| test | Test information, cache, log, exit status 3 | `src/82_testrun.u` |
| file mode | The executable bit is preserved in inputs, outputs, and the Action key | `src/20_digest.u`, `src/60_worker.u` |
| Network fetch and toolchain | A built-in fetch Action (the worker downloads over HTTP(S) with redirects and verifies the SHA-256 itself; optionally executable). Toolchains pinned by `mise.lock` (URL and checksum read with `cantor.Build`): jq (`e2e/hello-toolchain/`); the Rust toolchain from fetched archives and a Cargo workspace as one Action per rustc invocation (slow e2e, [spike](spikes/rust-per-invocation-actions.md)) | `src/58_http.u`, `src/88_fetch.u`, `e2e/rust-hello/`, `e2e/rust-workspace/` |
| ArtifactTree | Directory outputs and inputs (including source directories). The manifest is placed in the CAS. Relative symlinks inside a tree are preserved. A partial path (`OutputRef l "out/sub"`) can be an input | `src/52_tree.u`, `src/54_acache.u` |
| path rules | Paths that differ only in case or in Unicode normalisation form (common scripts, Hangul) are an error in Action inputs/outputs, trees and directory listings; names round-trip byte for byte | `src/41_pathrules.u`, [design](../design/execution/action-spec.md) |
| query | `targets`, `deps`, `rdeps`, `show`, `validate` (read-only) | `src/87_query.u` |
| source snapshot | Edits to sources, `BUILD.u`, and `cantor.toml` during a build are detected at the end and make the build fail. A symlink pointing outside the repository is an error | `src/80_engine.u`, `src/99_cli.u`, [design](../design/build-sources/source-snapshot.md) |
| packaging and the version pin | `scripts/package.sh` builds an archive (launcher, bundles, library sources, frontend codebase); the launcher checks the UCM version and prepares a writable frontend codebase in the user cache; `version = "..."` in `cantor.toml` is checked | `scripts/package.sh`, `scripts/cantor-launcher.sh`, `src/45_settings.u`, [design](../design/build-sources/packaging.md) |
| Provider / `Target<P>` | `cantor.Target p` (a `TargetSpec` and typed public information), `Target.new` derives dependencies from the inputs; rules are ordinary functions; a wrong type is a UCM compile error. Within one `BUILD.u` | `src/12_target.u`, [design](../design/model/provider-and-action.md#unison-realization-src12_targetu) |
| rule library pinning | `[libs]` in `cantor.toml` (Share release → namespace hash). Checked against the install before compiling | `src/45_settings.u`, `src/85_frontend.u`, [design](../design/build-sources/rule-libraries.md) |
| discovery | `BUILD.u` can read repository files and directories with `cantor.Build` (`readFile`, `listDir`). The read set is recorded, and a change invalidates the instantiation. An external process (`DISCOVER.json`) returns versioned JSON (`cantor.command` kind) that is validated and cached with a read set; a target can declare a Provider (type, version, value) that a BUILD.u reads typed with `cantor.provider.require` | `src/11_build.u`, `src/46_buildrun.u`, `src/47_json.u`, `src/83_discovery.u` |
| dynamic graph expansion | Optional `expansions` in `BUILD.u`. Adds targets from the contents of an anchor's output (additions only, one level, same package) | `src/81_expand.u`, [design](../design/language-rules/dynamic-expansion.md) |

## Not implemented (in the spec but not yet present)

Each item has a bd issue (`bd ready`, `bd show <id>`). Grouped by what they are for.

**The central idea of the spec**
- Typed `Target<P>` across rule libraries: across packages it works through `EXPORTS.u`; a rule library pinned by `[libs]` is loaded the same way, but there is no declaration of the Provider types a library exports.
- External discovery: pinned/fetched tools, a container for another target platform, and kinds besides `cantor.command` (cantor-5h5).
- The loader of `unison-objects/` is not used by the worker yet (no value with code reaches one); large closures are unmeasured.

**Using cantor for real**
- A launcher that obtains the pinned cantor version by itself, and a place to publish archives (cantor-gja).
- Sharing a broker: no weights or priorities, no bound on how long queued jobs wait, reports are per platform (not per job).
- Client-side I/O to the remote store is concurrent with a bound (`CANTOR_IO_JOBS`, default 8: tree files, output digests, hit checks, fetching outputs; [spike](spikes/client-io.md)); loading packages and digesting sources are still one at a time.
- Remote execution: a deployed broker on Cloudflare (workerd spike done: `scripts/miniflare-broker/`; needs hibernation and deployment; cantor-zc0), the R2/TLS path of the remote store is unverified (cantor-inp), a Terraform setup for that environment (cantor-8ta), bulk upload of small files (cantor-xfw).
- Cold-start performance: a definition-hash cache key and module-level reuse are not done (measurements and parallel precompile are: `docs/development/spikes/cold-start.md`).
- Retention: `cantor gc` is manual; there is no scheduled run, and no GC of a remote store.

**Later**
- Toolchains: a Python environment from a lockfile (form (b)), archives from `mise.lock` extracted by a rule, large downloads streamed to disk, proxies and credentials for fetching.
- Isolation gaps: macOS `TMPDIR` per worker, network namespace, a Linux x86_64 host (cantor-woa).
- Pipelining: not worthwhile on the measured cold 30-package build (optimistic saving 13%; [measurement and decision](spikes/graph-load-pipelining.md)). Revisit only with a profile where uncached Actions dominate package loading.
- Hermit and ExecutionPolicy (cantor-des).
- An optional Linux job in `scripts/ci.sh` (cantor-xod).
- Limits of dynamic graph expansion: a statically declared target cannot depend on an added one; no separate cache for expansion results.

## Simplifications

- The `BUILD.u` bundle builds its cache key from the contents of `BUILD.u` and the library sources, not from the hash of the definition closure.
- The frontend codebase reuses the development codebase (how it is prepared in a user's environment is undecided).
- The sandbox is macOS `sandbox-exec` and Linux bubblewrap (verified only inside a container on macOS). On Linux an Action works in the fixed directory `/sandbox`; on macOS the `TMPDIR` path differs per worker.
- Broker authentication is by bearer tokens per role (no scope narrower than a role, encryption only with `wss://`; the Unison broker itself speaks TCP and `ws://`). A worker declares only its platform id (platform + base environment) and protocol version as its capability.

## Development essentials

See [development workflow](dev-workflow.md). Sources are in `src/` (loaded in file-name order), Unison unit tests in `test/` (loaded after `src/`), end-to-end projects in `e2e/`. Unison pitfalls (structural type collisions, UCM rewriting loaded files, buffering and deadlock, syntax restrictions) are recorded in `bd remember` under `unison-pitfalls`.
