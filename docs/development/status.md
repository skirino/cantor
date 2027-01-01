# Implementation status

A non-normative record. The spec is the authoritative source of the intended behavior; the state of the implementation is tracked here and in bd issues. It is updated at each milestone. Last checked against the code and the closed issues on 2027-01-02.

`tools/ci.sh` runs on macOS arm64. Linux is run only with `CANTOR_CI_LINUX=1` (a container on macOS); on a native x86_64 host the port was checked once at 1c0bc84 (cantor-f9q4) and the volunteer workers at 169846d (cantor-cvr3). The rest is cantor-f61e.

## What works (checked by `tools/ci.sh`)

| Area | Content | Main implementation |
| --- | --- | --- |
| build / test / query | `cantor build|test|query`. Multiple targets, `-k`, `--cache=rw|ro|off` (`--local-cache`, `--remote-cache`), `--show-output`, `--digest-only`, `--platform`, `--env`, `-j`. Also `cantor fingerprint`, `cantor gc`, `cantor cache withdraw`, `cantor volunteer`, `cantor engine`, `cantor version`, and `cantor pin` (launcher) | `packages/cantor-internal/99_cli.u` |
| `BUILD.u` | Builds `TargetSpec` directly. `targets : Configuration -> [TargetSpec]`. UCM compiles it and it is loaded as a bundle (`Code.cache_`). The bundle is cached | `packages/cantor-internal/85_frontend.u` |
| Settings | `cantor.toml`, `cantor.user.toml` (a subset of TOML). Repository root lookup, relative labels | `packages/cantor-internal/45_settings.u`, `packages/cantor-internal/86_platform.u` |
| engine | Concurrent execution in dependency order, the same Action key runs once, progress in dependency order, fail-fast / keep-going | `packages/cantor-internal/80_engine.u` |
| Action key / cache | Canonical encoding, only successes are cached, first write wins, an entry with missing outputs is a miss | `packages/cantor-internal/30_actionkey.u`, `packages/cantor-internal/50_store.u` |
| Execution | Local pool or external broker ([details](#execution)); re-run on worker loss, lease, interruption; fair sharing and in-flight limits; sandbox (macOS `sandbox-exec`, Linux bubblewrap) | `packages/cantor-internal/60_worker.u`, `packages/cantor-internal/62_broker.u` |
| Cross-package typing | `EXPORTS.u` + `-- cantor-import: //pkg`: one assembled file, typed `Target P` across packages | `packages/cantor-internal/85_frontend.u` |
| Frontend speed | BUILD.u files that are not cached compiled in parallel (`CANTOR_COMPILE_JOBS`, default 4); measured cold start, `tools/bench/cold_start.sh` | `packages/cantor-internal/85_frontend.u` |
| Scale | 2000 discovered targets build and rebuild without problems (20 ms per target cold with `-j 8`, 5 ms when cached, 350 MB); `tools/bench/many_targets.sh`, [spike](spikes/many-targets.md) | `packages/cantor-internal/83_discovery.u`, `packages/cantor-internal/80_engine.u` |
| Retention | `cantor gc`: age-based removal of plan-cache and Action Cache entries, reachability from the remaining entries for the CAS, grace for young blobs, unused installed releases, dry run. The R2 bucket of `tools/deploy/cloudflare/` expires old objects, and objects in use are rewritten before that | `packages/cantor-internal/56_gc.u` |
| Object store | `cas/`, `action-cache/` (local directory, optional S3 remote), `unison-objects/` (published values and their code; the worker loads the code of Function Actions from it) | `packages/cantor-internal/50_store.u`, `packages/cantor-internal/51_uo.u`, `packages/cantor-internal/49_s3.u` |
| Function Actions | A Unison function as an Action: its code closure is published as one object and run in isolated child processes | `packages/cantor-internal/57_fn.u`, `packages/cantor-internal/60_worker.u` |
| target patterns | `//...`, `//a/b/...`, `:all` for `build` and `test` | `packages/cantor-internal/84_pattern.u` |
| test | Test information, cache, log, exit status 3 | `packages/cantor-internal/82_testrun.u` |
| file mode | The executable bit is preserved in inputs, outputs, and the Action key | `packages/cantor-internal/20_digest.u`, `packages/cantor-internal/60_worker.u` |
| Network fetch and toolchain | A built-in fetch Action (the worker downloads over HTTP(S) with redirects, streams to disk, and verifies the SHA-256 itself; optionally executable; honors timeout and cancellation). Toolchains pinned by `mise.lock`, a Python environment from `uv.lock` (slow e2e) (URL and checksum read with `cantor.Build`): jq (`test/e2e/hello-toolchain/`); the Rust toolchain from fetched archives and a Cargo workspace as one Action per rustc invocation (slow e2e, [spike](spikes/rust-per-invocation-actions.md)) | `packages/cantor-internal/58_http.u`, `packages/cantor-api/88_fetch.u`, `test/e2e/rust-hello/`, `test/e2e/rust-workspace/` |
| ArtifactTree | Directory outputs and inputs (including source directories). The manifest is placed in the CAS. Relative symlinks inside a tree are preserved. A partial path (`OutputRef l "out/sub"`) can be an input | `packages/cantor-internal/52_tree.u`, `packages/cantor-internal/54_acache.u` |
| path rules | Paths that differ only in case or in Unicode normalisation form (common scripts, Hangul) are an error in Action inputs/outputs, trees and directory listings; names round-trip byte for byte | `packages/cantor-internal/21_pathrules.u`, [design](../design/execution/action-spec.md) |
| query | `targets`, `deps`, `rdeps`, `show`, `validate` (read-only) | `packages/cantor-internal/87_query.u` |
| source snapshot | Edits to sources, `BUILD.u`, and `cantor.toml` during a build are detected at the end and make the build fail. A symlink pointing outside the repository is an error | `packages/cantor-internal/80_engine.u`, `packages/cantor-internal/99_cli.u`, [design](../design/build-sources/source-snapshot.md) |
| packaging and the version pin | `tools/package.sh` builds an archive (launcher, bundles, library sources, frontend codebase); the launcher checks the UCM version and prepares a writable frontend codebase in the user cache; `version = "..."` in `cantor.toml` is checked | `tools/package.sh`, `tools/cantor-launcher.sh`, `packages/cantor-internal/45_settings.u`, [design](../design/build-sources/packaging.md) |
| Provider / `Target<P>` | `cantor.Target p` (a `TargetSpec` and typed public information), `Target.new` derives dependencies from the inputs; rules are ordinary functions; a wrong type is a UCM compile error. Within one `BUILD.u` | `packages/cantor-api/12_target.u`, [design](../design/model/provider-and-action.md#unison-realization-packagescantor-api12_targetu) |
| rule libraries of the repository | `[libs]` entries `path:<dir>`. The Python and Rust rules are packages of their own (`packages/cantor-{python,rust}-{types,rules}/`) used this way, as is the C and C++ rule (`packages/cantor-cc-rules/`); the engine has no language rule. Not yet released to Share | `packages/cantor-internal/85_frontend.u` |
| rule library pinning | `[libs]` in `cantor.toml` (Share release → namespace hash). Checked against the install before compiling | `packages/cantor-internal/45_settings.u`, `packages/cantor-internal/85_frontend.u`, [design](../design/build-sources/rule-libraries.md) |
| discovery | `BUILD.u` can read repository files and directories with `cantor.Build` (`readFile`, `listDir`). The read set is recorded, and a change invalidates the instantiation. An external process (`DISCOVER.json`) returns versioned JSON (`cantor.command` kind) that is validated and cached with a read set; the interpreter and tools outside the repository are pinned by `mise.lock`; a target can declare a Provider (type, version, value) that a BUILD.u reads typed with `cantor.provider.require` | `packages/cantor-internal/11_build.u`, `packages/cantor-internal/46_buildrun.u`, `packages/cantor-internal/47_json.u`, `packages/cantor-internal/83_discovery.u` |
| dynamic graph expansion | Optional `expansions` in `BUILD.u`. Adds targets from the contents of an anchor's output (additions only, one level, same package); a declared target that depends on the anchor may depend on the added ones | `packages/cantor-internal/81_expand.u`, [design](../design/language-rules/dynamic-expansion.md) |
| early outputs | A declared regular file of a running Action can be consumed before the Action exits | `packages/cantor-internal/80_engine.u`, `packages/cantor-internal/60_worker.u`, [design](../design/execution/early-outputs.md) |
| direct execution | Default outputs are listed and retrieved for the user to run; self-contained Python applications | `packages/cantor-api/90_direct_execution.u`, `packages/cantor-python-rules/`, [design](../design/execution/direct-execution.md) |
| managed dependencies | The launcher runs the release pinned by `version`; with `[closure]` the release and its UCM are verified against a committed digest. Base and JSON are resolved in an isolated environment | `tools/cantor-launcher.sh`, `tools/package.sh`, [design](../design/build-sources/managed-dependencies.md) |
| public API | A report of the public surface, compared with its baselines | `tools/api/`, [design](../design/distribution/public-api-compatibility.md) |
| standard shell tools | A declared bundle of a shell and coreutils, used by the DSL; sandboxes hide the host's shell and commands unless an Action requires `host-shell` or `host-commands`. Rust linking still uses the host's linker unless a rule is given one | [design](../design/hermeticity/shell-tools.md), [sandbox](../design/hermeticity/sandbox.md) |
| volunteer workers | `cantor volunteer start|stop|status`: Linux workers in containers of a developer's machine, with credentials of their own; the origin of their results is recorded, and `cantor cache withdraw` removes them | `packages/cantor-internal/98_volunteer.u`, `packages/cantor-internal/55_withdraw.u`, [design](../design/execution/volunteer-workers.md) |
| fingerprint | `cantor fingerprint`: whether what a target builds may differ between two source trees | [guide](../guide/commands.md#fingerprint) |
| resident engine | Default for build / test / query (`--no-resident` to opt out); `cantor engine serve|status|stop|kill`. Local workers are kept between sessions, and Ctrl-C or a lost client cancels the session's Actions; compiled, discovery and instantiation values are read again from the persistent caches | `packages/cantor-internal/64_engine_service.u`, `packages/cantor-internal/62_retained.u`, `packages/cantor-internal/98_session.u`, [design](../design/planning/resident-engine.md) |

### Execution

- Broker over TCP, `ws://`, or `wss://`, with token authentication per role; the local pool's broker accepts only its own build's processes.
- Two brokers. The TypeScript one (Workers + Durable Objects, `tools/deploy/cloudflare/`) is the primary one for a shared broker; the Unison one serves the local pool and tests.
- Both: round robin between connections, limits of jobs in flight, a report of why a job waits, re-run of a lost worker's job (up to 3 attempts, also across a broker replacement), reconnection and resubmission, detection of a silent peer, worker drain.
- Both: demand observations with an observer role, provisionable pools.
- Workers register by platform id, and advertise capabilities that an Action can require. Linux workers also run in containers (images for arm64 and x86_64).
- Actions are contained: macOS `sandbox-exec` and per-Action launchd coalitions, Linux bubblewrap. Function Actions run in isolated child processes.
- An S3-compatible remote object store (`CANTOR_REMOTE_STORE`), with tree packs, tested against a local server in CI and checked by hand against R2.
- The deployed broker has run builds of up to 1000 Actions ([measurements](../design/distribution/broker.md)).

## Not implemented or not verified

Each item names its bd issue (`bd ready`, `bd show <id>`) or says that it is not planned. "Not planned" records that there is no issue; it can be revisited. Grouped by what they are for.

**Releases and libraries**
- No release has been published. 0.1.0 is tagged and its old-consumer tests and API baselines are fixed. Release of the packages to Unison Share (cantor-32kx). Publishing the archive needs the publisher's key ([releasing cantor](releasing-cantor.md)).

**Sharing and remote execution**
- Volunteer workers: the owner's disk limit and a prompt end of a revoked worker (cantor-2xxn).
- Unison broker on Cloudflare Containers: only if the TypeScript broker reaches a limit (cantor-0cuy).
- Hibernation of the Durable Object: not planned; the [design](../design/distribution/broker.md) records when to revisit it.
- Weights, priorities and group shares: not planned (excluded by the [scheduling spec](../spec/execution/scheduling.md#sharing-a-broker-and-workers)). A bound on how long queued jobs wait and reports per job: not planned.

**Planning**
- Retaining compiled, discovery and instantiation values in the resident engine: not planned, little to gain (cantor-2plo). Reuse of frozen graphs across sessions: [defined](../design/planning/graph-validation-reuse.md), not adopted.
- External discovery: kinds besides `cantor.command` and `cantor.alias`, and negative or fractional numbers in Provider values: not planned (cantor-ipxj).
- A declared target cannot have its definition filled in from a value that an expansion computes: not planned (cantor-zk88). No separate cache of expansion results: not planned.
- Loading packages is one at a time (cached ones cost little, [measurements](spikes/cold-start.md)): not planned unless a profile asks for it.
- A definition-hash cache key and module-level reuse inside a `BUILD.u`: not planned.
- Pipelining of graph loading and execution: not planned ([measurement and decision](spikes/graph-load-pipelining.md)).

**Storage**
- Files are held in memory whole in places: about 4 times the size of a large file ([measurements](../design/storage/local-store.md)).

**Isolation and later**
- Hermit and ExecutionPolicy (cantor-des).
- A hermetic linker and sysroot for Rust, C and C++ rules: none is supplied.
- Proxies, mirrors and credentials for fetching: not planned ([design](../design/hermeticity/fetch.md)).
- macOS: the `TMPDIR` path differs per worker and there is no network namespace: not planned, inherent to `sandbox-exec` ([design](../design/hermeticity/sandbox.md)).
- Remaining checks on native x86_64 (cantor-f61e).
- Migration from Bazel (cantor-q8d7, deferred).

## Simplifications

- The `BUILD.u` bundle builds its cache key from the contents of `BUILD.u` and the library sources, not from the hash of the definition closure.
- The packaged frontend codebase is the full development codebase.
- The sandbox is macOS `sandbox-exec` and Linux bubblewrap. On Linux an Action works in the fixed directory `/sandbox`; on macOS the `TMPDIR` path differs per worker.
- Broker authentication is by bearer tokens per role (no scope narrower than a role, encryption only with `wss://`; the Unison broker itself speaks TCP and `ws://`). Only workers on `linux-x86_64` detect ISA levels and features, and no Action with such requirements has been run on a real x86_64 host.

## Development essentials

See [development workflow](dev-workflow.md). Sources are in `packages/<name>/` (loaded in dependency order), Unison unit tests in `test/unit/` (loaded after them), end-to-end projects in `test/e2e/`. Unison pitfalls (structural type collisions, UCM rewriting loaded files, buffering and deadlock, syntax restrictions) are recorded in `bd remember` under `unison-pitfalls`.
