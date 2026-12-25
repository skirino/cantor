# Implementation status

A non-normative record. The spec is the authoritative source of the intended behavior; the state of the implementation is tracked here and in bd issues. It is updated at each milestone.

## What works (checked by `tools/ci.sh`)

| Area | Content | Main implementation |
| --- | --- | --- |
| build / test / query | `cantor build|test|query`. Multiple targets, `-k`, `--cache=rw|ro|off`, `--show-output`, `--digest-only`, `--platform`, `--env`, `-j` | `packages/cantor-internal/99_cli.u` |
| `BUILD.u` | Builds `TargetSpec` directly. `targets : Configuration -> [TargetSpec]`. UCM compiles it and it is loaded as a bundle (`Code.cache_`). The bundle is cached | `packages/cantor-internal/85_frontend.u` |
| Settings | `cantor.toml`, `cantor.user.toml` (a subset of TOML). Repository root lookup, relative labels | `packages/cantor-internal/45_settings.u`, `packages/cantor-internal/86_platform.u` |
| engine | Concurrent execution in dependency order, the same Action key runs once, progress in dependency order, fail-fast / keep-going | `packages/cantor-internal/80_engine.u` |
| Action key / cache | Canonical encoding, only successes are cached, first write wins, an entry with missing outputs is a miss | `packages/cantor-internal/30_actionkey.u`, `packages/cantor-internal/50_store.u` |
| Execution | Local pool or external broker ([details](#execution)); re-run on worker loss, lease, interruption; fair sharing and in-flight limits; sandbox (macOS `sandbox-exec`, Linux bubblewrap) | `packages/cantor-internal/60_worker.u`, `packages/cantor-internal/62_broker.u` |
| Cross-package typing | `EXPORTS.u` + `-- cantor-import: //pkg`: one assembled file, typed `Target P` across packages | `packages/cantor-internal/85_frontend.u` |
| Frontend speed | BUILD.u files that are not cached compiled in parallel (`CANTOR_COMPILE_JOBS`, default 4); measured cold start, `tools/bench/cold_start.sh` | `packages/cantor-internal/85_frontend.u` |
| Scale | 2000 discovered targets build and rebuild without problems (20 ms per target cold with `-j 8`, 5 ms when cached, 350 MB); `tools/bench/many_targets.sh`, [spike](spikes/many-targets.md) | `packages/cantor-internal/83_discovery.u`, `packages/cantor-internal/80_engine.u` |
| Retention | `cantor gc`: age-based removal of plan-cache and Action Cache entries, reachability from the remaining entries for the CAS, grace for young blobs, dry run | `packages/cantor-internal/56_gc.u` |
| Object store | `cas/`, `action-cache/` (local directory, optional S3 remote), `unison-objects/` (published values and their code; the worker loads the code of Function Actions from it) | `packages/cantor-internal/50_store.u`, `packages/cantor-internal/51_uo.u`, `packages/cantor-internal/49_s3.u` |
| Function Actions | A Unison function as an Action: its code closure is published as one object and run in isolated child processes | `packages/cantor-internal/57_fn.u`, `packages/cantor-internal/60_worker.u` |
| target patterns | `//...`, `//a/b/...`, `:all` for `build` and `test` | `packages/cantor-internal/84_pattern.u` |
| test | Test information, cache, log, exit status 3 | `packages/cantor-internal/82_testrun.u` |
| file mode | The executable bit is preserved in inputs, outputs, and the Action key | `packages/cantor-internal/20_digest.u`, `packages/cantor-internal/60_worker.u` |
| Network fetch and toolchain | A built-in fetch Action (the worker downloads over HTTP(S) with redirects and verifies the SHA-256 itself; optionally executable). Toolchains pinned by `mise.lock` (URL and checksum read with `cantor.Build`): jq (`test/e2e/hello-toolchain/`); the Rust toolchain from fetched archives and a Cargo workspace as one Action per rustc invocation (slow e2e, [spike](spikes/rust-per-invocation-actions.md)) | `packages/cantor-internal/58_http.u`, `packages/cantor-api/88_fetch.u`, `test/e2e/rust-hello/`, `test/e2e/rust-workspace/` |
| ArtifactTree | Directory outputs and inputs (including source directories). The manifest is placed in the CAS. Relative symlinks inside a tree are preserved. A partial path (`OutputRef l "out/sub"`) can be an input | `packages/cantor-internal/52_tree.u`, `packages/cantor-internal/54_acache.u` |
| path rules | Paths that differ only in case or in Unicode normalisation form (common scripts, Hangul) are an error in Action inputs/outputs, trees and directory listings; names round-trip byte for byte | `packages/cantor-internal/21_pathrules.u`, [design](../design/execution/action-spec.md) |
| query | `targets`, `deps`, `rdeps`, `show`, `validate` (read-only) | `packages/cantor-internal/87_query.u` |
| source snapshot | Edits to sources, `BUILD.u`, and `cantor.toml` during a build are detected at the end and make the build fail. A symlink pointing outside the repository is an error | `packages/cantor-internal/80_engine.u`, `packages/cantor-internal/99_cli.u`, [design](../design/build-sources/source-snapshot.md) |
| packaging and the version pin | `tools/package.sh` builds an archive (launcher, bundles, library sources, frontend codebase); the launcher checks the UCM version and prepares a writable frontend codebase in the user cache; `version = "..."` in `cantor.toml` is checked | `tools/package.sh`, `tools/cantor-launcher.sh`, `packages/cantor-internal/45_settings.u`, [design](../design/build-sources/packaging.md) |
| Provider / `Target<P>` | `cantor.Target p` (a `TargetSpec` and typed public information), `Target.new` derives dependencies from the inputs; rules are ordinary functions; a wrong type is a UCM compile error. Within one `BUILD.u` | `packages/cantor-api/12_target.u`, [design](../design/model/provider-and-action.md#unison-realization-src12_targetu) |
| rule libraries of the repository | `[libs]` entries `path:<dir>`; the Python rules are used this way | `packages/cantor-internal/85_frontend.u` |
| rule library pinning | `[libs]` in `cantor.toml` (Share release → namespace hash). Checked against the install before compiling | `packages/cantor-internal/45_settings.u`, `packages/cantor-internal/85_frontend.u`, [design](../design/build-sources/rule-libraries.md) |
| discovery | `BUILD.u` can read repository files and directories with `cantor.Build` (`readFile`, `listDir`). The read set is recorded, and a change invalidates the instantiation. An external process (`DISCOVER.json`) returns versioned JSON (`cantor.command` kind) that is validated and cached with a read set; a target can declare a Provider (type, version, value) that a BUILD.u reads typed with `cantor.provider.require` | `packages/cantor-internal/11_build.u`, `packages/cantor-internal/46_buildrun.u`, `packages/cantor-internal/47_json.u`, `packages/cantor-internal/83_discovery.u` |
| dynamic graph expansion | Optional `expansions` in `BUILD.u`. Adds targets from the contents of an anchor's output (additions only, one level, same package) | `packages/cantor-internal/81_expand.u`, [design](../design/language-rules/dynamic-expansion.md) |

### Execution

- Broker over TCP, `ws://`, or `wss://`, with token authentication per role; the local pool's broker accepts only its own build's processes. A broker on workerd exists as a local spike.
- Workers register by platform id. A Linux arm64 worker runs in a container on macOS.
- An S3-compatible remote object store (`CANTOR_REMOTE_STORE`), tested against a local server, not R2.
- A lost worker's job is re-run (up to 3 attempts).
- A shared broker serves connections round robin, limits jobs in flight (broker's and build tool's limits), drops the jobs of a closed connection, and reports why a job waits.

## Not implemented (in the spec but not yet present)

Each item has a bd issue (`bd ready`, `bd show <id>`). Grouped by what they are for.

**The central idea of the spec**
- Typed `Target<P>` across rule libraries: across packages it works through `EXPORTS.u`; a rule library pinned by `[libs]` is loaded the same way, but there is no declaration of the Provider types a library exports.
- External discovery: pinned/fetched tools, and kinds besides `cantor.command`.
- Large code closures of Function Actions are unmeasured.

**Using cantor for real**
- An official place to publish release archives.
- Sharing a broker: no weights or priorities, no bound on how long queued jobs wait, reports are per platform (not per job).
- Client-side I/O to the remote store is concurrent with a bound (`CANTOR_IO_JOBS`, default 8: tree files, output digests, hit checks, fetching outputs; [spike](spikes/client-io.md)); loading packages and digesting sources are still one at a time.
- Remote execution: a deployed broker on Cloudflare (`tools/deploy/cloudflare/broker/`, deployed and checked with small builds; no hibernation; Durable Object usage and behaviour under a large build unmeasured), tree packs and a Linux worker container against R2.
- Cold-start performance: a definition-hash cache key and module-level reuse are not done (measurements and parallel precompile are: `docs/development/spikes/cold-start.md`).
- Retention: `cantor gc` is manual; there is no scheduled run, and no GC of a remote store.

**Later**
- Toolchains: proxies and credentials for fetching.
- Isolation limits of macOS (`TMPDIR` per worker, no network namespace); Linux x86_64 is unverified.
- Pipelining: not worthwhile on the measured cold 30-package build (optimistic saving 13%; [measurement and decision](spikes/graph-load-pipelining.md)). Revisit only with a profile where uncached Actions dominate package loading.
- Hermit and ExecutionPolicy (cantor-des).
- Limits of dynamic graph expansion: a statically declared target cannot depend on an added one; no separate cache for expansion results.

## Simplifications

- The `BUILD.u` bundle builds its cache key from the contents of `BUILD.u` and the library sources, not from the hash of the definition closure.
- The packaged frontend codebase is the full development codebase.
- The sandbox is macOS `sandbox-exec` and Linux bubblewrap (verified only inside a container on macOS). On Linux an Action works in the fixed directory `/sandbox`; on macOS the `TMPDIR` path differs per worker.
- Broker authentication is by bearer tokens per role (no scope narrower than a role, encryption only with `wss://`; the Unison broker itself speaks TCP and `ws://`). A worker declares only its platform id (platform + base environment) and protocol version as its capability.

## Development essentials

See [development workflow](dev-workflow.md). Sources are in `packages/<name>/` (loaded in dependency order), Unison unit tests in `test/unit/` (loaded after them), end-to-end projects in `test/e2e/`. Unison pitfalls (structural type collisions, UCM rewriting loaded files, buffering and deadlock, syntax restrictions) are recorded in `bd remember` under `unison-pitfalls`.
