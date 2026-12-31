# Resident engine and retained local execution: design

Corresponding spec: [resident engine daemon](../../spec/planning/resident-engine.md). The related
normative boundaries are [source snapshots](../../spec/artifacts/source-artifacts.md#source-snapshot),
[graph freezing](../../spec/planning/graph-freezing.md),
[graph validation](../../spec/planning/graph-validation.md),
[compile](../../spec/caching/compile-cache.md), [discovery](../../spec/caching/discovery-cache.md) and
[instantiation](../../spec/caching/instantiation-cache.md) caches,
[local execution](../../spec/execution/local-execution.md),
[scheduling](../../spec/execution/scheduling.md), and
[runtime compatibility](../../spec/distribution/runtime-compatibility.md).

Requirements satisfied: transparent resident and explicit non-resident routing for the same build semantics;
isolated sessions, snapshots, credentials, results and cancellation; safe service replacement; reuse only
under existing cache identities and validated dependency observations; and disposable retained evaluator,
JIT and local execution capacity.

**Status: design only.** This document does not add an engine, a protocol, a watcher, a pool registry, or
an implementation of the data types below. It does not change a normative spec. In particular, a resident
route has no extra Action semantics and neither watch coverage nor process survival establishes correctness.
Concrete forms below use documentation types; they need not become Unison `structural type` wrappers merely
to obtain distinct types.

## Selected architecture and implementation boundaries

The selected topology is one short-lived CLI process per invocation, at most one owning engine
process per engine key, ordinary UCM compiler invocations when compilation is necessary, and separate
brokers/workers. UCM is not retained as the evaluator and workers never load engine memory. One engine
serves one source checkout and local security owner. Active, draining, and unresponsive-but-not-proven-dead
instances all retain sole ownership of their key, runtime records, and retained pool budget. A replacement
starts only after the old instance has retired or its owned-process death has been proved as specified
below. A timeout is not death, and an active old instance is never silently killed to make room for another
client.

| Concern | Selected decision |
| --- | --- |
| Public entry point | The existing `bin/cantor` launcher and `cantor-bin`; resident use is the default for `build`, `test`, and `query` |
| Engine entry point | `cantor-bin engine serve` of the same selected release, started by the client; there is no executable of its own for the engine |
| Shared semantics | Both resident and non-resident routes instantiate the same `BuildSessionDriver` and session finalizer; only the transport/engine adapter differs |
| Initial retained plan state | Loaded compiled bundles, discovery results, and static target-instantiation values, all admitted by direct identity/read-set validation |
| Initial graph state | A fresh, immutable graph and fresh graph validation per session; **no cross-session frozen-fragment or graph-validation reuse** |
| Initial change detection | Direct validation only. There is **no filesystem watcher** in the initial implementation |
| Execution | Existing external-broker route, a retained local pool of the engine, or a per-session local pool |
| Non-resident selection | `--no-resident`, with `CANTOR_NO_RESIDENT=1` as the environment equivalent; persistent caches still follow their ordinary rules |
| User-visible outputs | The CLI owns console rendering, exit status and signal UX. The session that runs the build, in the engine or in the non-resident process, writes `cantor-out` and the logs: the client stays a small program without the store's code |
| Cross-engine pool sharing | Not used. Each retained pool belongs to one engine incarnation; compatible engines do not implicitly share workers |

The implementation stages are deliberately separated:

| Stage | Scope | Issue |
| --- | --- | --- |
| 1 | Engine/control plane, non-resident routing, per-session source checks, conservative retained evaluation, and existing per-build pools | `cantor-g29m` |
| 2 | Retained compatible local broker/worker pools and optional worker caches | `cantor-6roh` |
| Deferred independent design | [Cross-session graph validation reuse](graph-validation-reuse.md): examined and not adopted | `cantor-bi7e` |
| Deferred independent experiment | Optional baseline-ordered, non-authoritative filesystem watching; does not block core implementation | `cantor-n63k` |
| Integration | End-to-end implementation acceptance across the selected stages | `cantor-yy2j` |

Stage 2 depends on stage 1. Stage 1 also depends on verified managed-release acquisition and isolated
managed dependency resolution (`cantor-m5ds`, `cantor-s3lw`), because a partial release/source identity
cannot satisfy the handshake or retained-code boundaries below. `cantor-bi7e` and `cantor-n63k` are
independent optional follow-ups, not dependencies of `cantor-g29m`, `cantor-6roh`, or the `cantor-yy2j`
implementation umbrella. Neither deferred issue is a license to weaken stage 1, and neither is required
for its acceptance or completion. No stage may silently resume a session on a replacement engine or
implicitly implement either deferred experiment.

## Ownership and the common session driver

The CLI remains the owner of invocation-local concerns:

- argument and label parsing, invocation working directory, terminal formatting, and exit-code mapping;
- the pin-selected launcher and location of the matching internal executables;
- signal handling, connection loss, and requesting cancellation of its one build session;
- receiving ordered events and choosing the existing stable progress/query presentation;
- reporting the outcome of the session.

The engine owns session execution concerns:

- constructing the effective per-session configuration and store/broker selection from that invocation,
  rather than copying process-global state from another request;
- frontend compilation, discovery, target evaluation, graph construction/validation, dynamic expansion,
  Action scheduling through an injected ordinary broker client, and the record of source reads;
- materializing requested default outputs, writing Action/test logs, and checking the reads again after
  that;
- retained plan entries and their reference/eviction state;
- per-session event queues, cancellation tokens, outstanding work, and any per-session local pool; and
- in stage 2, acquisition and retirement of retained pools, including their worker-group registry.

The broker continues to own opaque job routing, worker leases, per-client fairness/in-flight accounting,
and cancellation. It does not learn labels, Providers, source snapshots, or graph meaning. Platform
containment continues to own recursive Action cleanup after a worker disappears.

`ResultsReady` is not a successful terminal result. The session writes the outputs and logs, checks its
source reads again, and only then finishes with a final outcome
(`packages/cantor-internal/98_session.u`). Failure of that check can leave already written outputs; it never
turns them into a successful build report. There is no cross-invocation atomic output transaction: each file
or tree is renamed into place, and of two builds writing one output the last remains.

`query` uses the same start/finalize path but does not acquire workers or execute build Actions. `version`,
`gc`, and lifecycle administration remain direct CLI operations. An external discovery tool still runs
locally, on the platform of the build tool, under its existing input-isolation rules, with its process owned by the session;
it is not moved to an Action worker.

## Service identity and per-session compatibility

### Checkout and engine identities

A `CheckoutIdentity` contains all of:

```text
canonical absolute repository root
filesystem device/volume identity and root-directory file identity
canonical root path spelling used for all repository-relative observations
local security principal (for example, the OS user ID)
```

The absolute path distinguishes a moved checkout, while the filesystem identity detects replacement at the
same path. A stale pathname, Git common directory, revision, repository name, or matching inode at another
path is insufficient. Linked worktrees and independent clones therefore have different engine keys even if
an ordinary persistent store is shared elsewhere. A root replaced while a service is running does not
attach a later request to that service: acquisition repeats the check and selects a new key. Existing open
source files are not treated as an alternate checkout identity.

An `EngineKey` commits, in separately encoded fields rather than one informal version string, to the
following. A retiring instance retains its directory/key until all of its sessions finish, so acquisition
cannot create a second active engine for that same key:

- the complete `CheckoutIdentity` and engine owner's local principal;
- repository-selected cantor-build version and the selected managed release closure, including associated
  UCM/runtime executable identity and required frontend/library roots;
- runtime/execution form, serialization and bundle formats, engine wire protocol, and public typed core
  data compatibility needed to decode retained values;
- service resource/trust policy: permitted root paths, local process backend and containment policy, the
  runtime-directory parent, and any explicitly service-scoped store access realm; and
- engine executable identity and native helper compatibility.

Until the managed-release acquisition work supplies a complete authenticated closure, no field marked as a
release-closure substitute may be filled with just `cantor.internal.version`, an installation pathname, or UCM's
version token. Those are diagnostics, not proof of a complete compatible release. This design composes with
[managed packaging](../build-sources/packaging.md) rather than weakening its pin.

Per-build platform, `[env]`, labels, keep-going, cache mode, remote broker/store endpoints, and build
credentials remain in `SessionRequest`; they do not fork or mutate the engine-wide evaluation environment.
Bootstrap settings used to select a release/service are not implicitly the build's accepted configuration:
session setup reconstructs and validates them in the session's reads, including the repository pin.
Cache keys still include the configuration fields required by their own specs. Different pool/store realms
are partitioned below rather than solved by retaining the first invocation's environment.

### Runtime records, startup, and discovery

The per-user runtime root is:

```text
${XDG_RUNTIME_DIR}/cantor/engines/                       when XDG_RUNTIME_DIR is suitable
${XDG_CACHE_HOME:-$HOME/.cache}/cantor/run/engines/      otherwise
```

The fallback is only a location convention, not a persistent trust anchor. The user-private ancestors and
each engine directory are created with owner-only permissions. An engine directory is named by a digest of
the versioned `EngineKey`, not the raw repository path. It contains an ownership/locking
record, a random instance credential, and a readiness record (with the loopback port the engine listens on)
written atomically. It contains no source
bundle, Action object, output, session credential, or persistent cache root.

A starter atomically claims a creation lock, confirms that no live or ambiguous incumbent owns that key,
revalidates the checkout and executable identities, then starts
`cantor-bin engine serve`. It passes an explicit allowlist of release,
resource-policy, and executable settings; ambient repository, broker, and storage credentials are not
captured as permanent service defaults. The engine generates independent, cryptographically random,
at-least-256-bit `EngineInstanceId` and instance credential values, installs cleanup handlers, writes
readiness only after its socket can answer handshakes, and closes the creation lock. The private record,
not a protocol message, supplies the expected instance and credential to an owning client. Startup and
metadata probes have finite configurable deadlines and actionable diagnostics. A PID, stale readiness
record, or occupied socket by itself never grants control.

Ordinary acquisition performs the complete handshake even if a record and socket still exist. Once a
session has been accepted, transport failure fails that session; the CLI does not silently retry it
in-process or on another engine. With several incompatible engines present, the key, not endpoint
availability, selects the service.

A stale/corrupt record, wrong endpoint, handshake failure, or unresponsive socket **does not permit a new
instance**. Resident acquisition fails while the original instance retains the key. Replacement is allowed
only through one of these ownership-preserving paths:

1. the mutually authenticated addressed instance completes its requested graceful retirement or forced
   discard, including cleanup of its sessions and retained pools, and removes only its own runtime records; or
2. the original supervisor's native process handle, bound to this exact `EngineInstanceId`, authoritatively
   proves the owned process dead, after which the starter also acquires the exclusive ownership lock and
   recompares the observed instance records. It completes containment-backed cleanup of that exact
   instance's remaining owned brokers/workers before admitting another owner.

On the second path, the now-dead directory is atomically renamed to a unique owner-only quarantine
location before a new runtime directory is created. Quarantined proven-dead volatile records are retained
under a small diagnostic quota and never treated as a live endpoint. Shared CAS, Action Cache, plan-cache,
and definition objects are untouched. The replacement has a new instance identifier and credential and
cannot inherit sessions, grants, or pools. A client must never unlink/rename the incumbent socket, rotate its
records, or bind another socket for that key based on a probe deadline. If exclusive-lock or native death
proof is unavailable, startup remains failed rather than risking two resident pool owners.

For an ambiguous failure, the CLI may atomically write a small owner-only diagnostic quarantine sidecar
beside, not inside, the incumbent directory, containing only the expected key/instance and observed
failure. This sidecar grants no ownership and leaves the incumbent's directory, socket, locks, credential,
sessions, and processes untouched. It neither identifies a live endpoint nor authorizes deleting or
reusing the incumbent records. Repeated acquisition does not repeatedly spawn or kill candidates. Recovery
is an authenticated `stop`/`kill` if the incumbent resumes, later replacement only after the authoritative proof
above, or the user's explicit `--no-resident` route.

**First implementation** (`packages/cantor-internal/64_engine_service.u`, `tools/test/engine_service_test.sh`):
`build`, `test` and `query` use an engine unless given `--no-resident` or `CANTOR_NO_RESIDENT=1` (the launcher
decides, and `--resident` overrides the variable), and never fall back to running here. Such a
command starts the engine of its checkout and environment if none holds the records, in a process group of its
own, with its output in `logs/<key>.log` of the runtime root; `cantor engine serve` runs one in the foreground. The key has the canonical root, the directory's device and inode, the user id, the
cantor and UCM releases, the digest of the executable (`cantor-bin.sha256`, written when it is built), the release closure digest and the
digest of the environment that configures a build or a program that it starts: `CANTOR_*`, `XDG_*`, `DOCKER_*`,
`GIT_*`, `HOME`, `PATH`, `TMPDIR`, `SSH_AUTH_SOCK`, the certificate bundle and the proxy variables. An engine
keeps every other variable as it was when it started. The port is in the
readiness record. Unauthenticated connections are limited to 16 and 10 seconds. An engine is taken to be gone when a connection to its recorded port is refused (it keeps the port
open for as long as it owns its records, and a paused process still does) or when no process has its recorded
pid. The second is needed because processes that the engine starts inherit the listening socket, which
Unison cannot mark close-on-exec, so one that outlives a killed engine keeps the port open. A pid that was
given to another process only leaves the decision to the port. Unison offers no process handle or file lock
that would be a proof of its own. Records of a gone engine are removed under a takeover lock
by the next `serve`; anything else (no answer, a wrong proof) leaves them.

`status`, `stop` and `kill` address every engine whose records name the checkout, whatever environment it was
started in. `stop` makes an engine refuse new sessions; with active ones it says so and fails, and the engine
exits when the last one ends. `kill` makes the engine end its program without waiting; what its sessions
started goes with it, as when a command running here is killed. Both return once the records are removed. An
engine that does not answer is left alone, and the report gives its process id. An engine without a session
for three hours exits (`CANTOR_ENGINE_IDLE_SECONDS`, 0 for never; part of the key like every `CANTOR_`
variable).

Differences from this design in the first implementation:

- **Engines are partitioned by environment.** An engine runs with the environment it was started in, which
  its child processes (UCM, broker, workers, discovery) inherit; the environment variables that a build
  reads are part of the key. Passing them per session would need every read to be a session value and a way
  to give a child process variables without putting secrets on its command line.
- **Credentials partition engines.** S3 keys and broker tokens are part of the environment, so an engine holds
  the ones it was started with, for as long as it runs, and serves only commands that present the same ones.
  Its child processes get them as they do without an engine. Only the digest of the environment goes into the
  key, so that no record holds them.
- **The engine writes the outputs and logs** under `cantor-out`; the CLI shows the lines and the exit status.
- **Cancellation is the client going away.** The client sends nothing after its request, so the engine reads
  on the connection and cancels the session when that ends, for whatever reason: the client's broker
  connection is closed, or its local pool stopped, which stops its running Actions, and nothing is written
  under `cantor-out` any more. A compile or discovery process that is running is left to finish (its result
  is cached), and the session ends at its next report. The CLI does not wait for the cleanup: it cannot
  receive the signal of an interrupt and ask for one.
- The lifecycle commands address all engines of the checkout, not only the one of the current key: with
  engines partitioned by environment the others could not be reached otherwise.

For a command that uses the engine the launcher runs `cantor-client`, a bundle of the client alone, in place of `cantor-bin`
(cantor-4489). On an M-series Mac with a running engine, `query targets` takes 0.10 s and a cached build of
one target 0.15 s; without the engine they take 0.32 s and 0.37 s (medians of 20 runs).

Retained values are not implemented. There is no `cantor-engine` bundle: `cantor-bin` holds everything an engine
runs, and a second bundle of about the same content would only make the archive larger.

### Mutual authentication and authorization handshake

The local transport is TCP on the loopback interface, which is what the Unison base library offers; a
Unix-domain socket with the peer's OS principal would need a helper process of its own, and no process is
added for that. A known port or pathname alone is not authorization: the accepted principal is whoever can
read the instance credential in the owner-only runtime directory, proven by the handshake. Another user of
the machine can connect to the port, so the engine bounds the number and duration of unauthenticated
connections; a process that takes over the port of a dead engine learns nothing, because a client verifies
the server before it sends any proof. Administrative commands from lifecycle CLI
processes use the same checks as build clients. The exchange is versioned, canonical, length-bounded data,
not Unison code. **The raw instance credential is never transmitted in either direction.** It remains in
the owner-only runtime record and is used locally only as an HMAC key.

```text
ClientHello
  expected complete EngineKey
  expected readiness EngineInstanceId
  supported protocol range
  fresh client nonce

ServerHelloBody
  chosen protocol
  actual complete EngineKey and compatibility report
  actual EngineInstanceId
  fresh server nonce
  authorized peer principal and capability set

ServerHello       = ServerHelloBody || serverAuthenticator
ClientAuth        = clientAuthenticator

Transcript T      = framed(ClientHello) || framed(ServerHelloBody)
serverAuthenticator =
  HMAC-SHA-256(instanceCredential,
               "cantor-engine/server-authenticator/v1" || T)
clientAuthenticator =
  HMAC-SHA-256(instanceCredential,
               "cantor-engine/client-authenticator/v1" ||
               T || framed(serverAuthenticator))
```

Framing includes a protocol/domain tag and an explicit length for every field and message, so alternative
field boundaries cannot produce the same transcript. Both nonces are fresh, independent, at-least-256-bit
random values per connection. Thus the server authenticator covers the offered protocols as well as the
chosen protocol, expected and actual keys and instances, compatibility report, capabilities, and both
nonces. The client authenticator uses a separate domain and covers the same complete negotiated transcript
including the server authenticator.

The client first checks the actual key, actual instance, selected protocol, and compatibility locally and
verifies `serverAuthenticator` with the credential from its private expected-instance record. Only after
all checks pass does it send `ClientAuth`; an impostor therefore receives no client authenticator when it
cannot prove knowledge of the credential. The server checks `ClientAuth`, its
current checkout identity, and resource policy before accepting any request. The authenticators authorize
this connection only: they are not credentials for another nonce, instance, key, protocol, or connection.

The messages, the two authenticators and both sides' checks are implemented without a transport or a service (`packages/cantor-internal/63_handshake.u`, `cantor.tests.engineHandshake`; cantor-g29m). The checks of the checkout identity and resource policy belong to the service.

Any missing, different, replayed, downgraded/unknown, or unauthenticated required field closes the
pre-authorization connection without accepting a request. This includes a valid-looking authenticator
attached to a changed supported-protocol list, chosen protocol, `EngineKey`, `EngineInstanceId`, nonces,
compatibility report, or capabilities. Replayed hello/authenticator messages cannot succeed against fresh
connection nonces. Authentication failures do not reveal the credential or authenticator values in logs.
The protocol never negotiates away a runtime, store, or trust boundary to obtain a hit.

Only after the server verifies `ClientAuth` may the client send a `SessionRequest`, cancellation/finalize
request, or lifecycle command and its invocation settings and credentials. An unauthenticated or impostor
endpoint consequently obtains no reusable secret, build/store/broker credential, session contents, or
lifecycle capability. Session credentials are neither placed in runtime records nor inherited by later
sessions. Store, remote broker, and external-tool credentials have session handles, are excluded from
events/log diagnostics and cache keys, and are dropped when outstanding cancellation cleanup finishes. A
process replacement runs the full exchange again; TCP/socket continuity, PID continuity, or a familiar
executable path is not enough.

## Session protocol, results, and cancellation

Each CLI invocation uses a dedicated ordered connection for control/events, instead of multiplexing all
builds into one logical stream. The accepted handle includes a random `(EngineInstanceId, SessionId)` pair.
Every event carries that pair and a strictly increasing per-session sequence. Requests to cancel, finish,
retire, or discard also carry the instance; an old client cannot command a same-PID or same-endpoint
replacement.

The logical event forms are:

```text
SessionAccepted       session identity, effective non-secret configuration summary
FrontendStatus        existing compilation/discovery/instantiation presentation data
TargetStatus          label and ordinary target status
TestStatus            label and ordinary test outcome
WaitingReport         existing broker/client-capacity diagnostic
QueryItem             typed query result item or diagnostic
ResultsReady          immutable report/result references, not terminal success
FinalOutcome          Success | BuildFailure | TestFailure | UserError |
                      Interrupted | EngineFailure
```

The CLI retains ownership of wording, stdout versus stderr, deterministic dependency-ordered progress, and
mapping the final category to the existing 0/1/2/3/4 statuses. Engine loss is reported distinctly in the
diagnostic and maps to build failure unless the user's interruption already won. Large logs, Action values,
and Artifacts remain ordinary object references. Query output can be streamed but is not declared
successful until `FinalOutcome`. Early-output events are internal execution readiness, not a new public
successful-result event.

Each session has a bounded event queue and a bounded completed-session tombstone. A slow client applies
backpressure instead of growing an unbounded queue; a dead client causes cancellation and cleanup, not an
untracked background build or indefinite retention of its results. Exactly one final outcome is allowed.
Late, duplicate, out-of-order, wrong-instance, and post-final messages are rejected. A client that misses a
required event or final outcome cannot infer success.

Cancellation is session-scoped and idempotent. Interrupt/disconnect:

1. stops new evaluation expansions and new Action submission and admits no more materialization success;
2. closes only that session's broker-client boundary and revokes its grant, dropping queued work and
   requesting containment-backed cancellation of running attempts;
3. cancels session-owned UCM/discovery processes and a per-session pool without stopping other sessions;
4. retains a small cleanup record until outstanding process attempts have terminal cleanup, then releases
   credentials and references; and
5. lets the CLI exit with interruption after its bounded wait, while the engine still tracks any remaining
   cleanup. The existing fail-fast policy is unchanged: an ordinary Action failure stops new Actions but
   waits for already running Actions rather than being treated as user cancellation.

An engine crash closes all of its session broker connections and pool-owner control handles. Surviving
brokers cancel those clients, and owned process supervisors/containment clean up their work. No new engine
inherits live sessions, mutable graphs, pending results, or sessions' credentials. Once authenticated
retirement or authoritative death proof has released ownership, a subsequent invocation starts fresh with
a new instance and may read only completed ordinary persistent entries.

### Lifecycle commands and stale-process safety

The selected public administration surface is:

```text
cantor engine status
cantor engine stop
cantor engine kill
```

All locate the current checkout's selected engine key and address one `EngineInstanceId`. `status` reports
compatibility, instance, active-session counts, and resource use without revealing secrets. `stop` first
changes the instance to retiring, so it accepts no new sessions or pool grants. With no active work it
retires pools, removes only its own runtime record, and exits. With active work it remains draining and
reports that graceful retirement is incomplete; it does not cancel to make shutdown appear successful.
`kill` is the explicit forced operation: it reports/cancels the addressed sessions, closes their broker
boundaries, stops owned broker/workers and compiler/discovery processes under containment, and discards
volatile state before removing owned records. `status` succeeds with a not-running report when no engine
exists and fails only on an endpoint/authorization/inspection error. `stop` and `kill` are idempotent when
nothing is running. `stop` returns success only when retirement has completed; if active sessions prevent
completion it starts/remains in drain and returns the CLI's ordinary operation-failure status with that
explanation. `kill` succeeds after forced cleanup and returns failure on timeout or incomplete cleanup.
Argument/context errors retain the ordinary user-error status.

Engine IPC acceptance/admin handling is independent of evaluator worker threads so evaluation cannot make
retirement starve indefinitely. All lifecycle requests are sent only after the mutual transcript
authentication above and name the exact addressed instance; `status` cannot disclose session or secret
contents before that point. If the addressed process does not answer within the lifecycle deadline, the
CLI reports an ambiguous/unavailable incumbent, leaves its ownership and runtime files untouched, and
suggests explicit non-resident operation. It does not signal an arbitrary PID reconstructed from stale
metadata, take over its socket, or start a replacement. A native process handle opened by the supervising
owner and bound to the instance may establish death and perform last-resort cleanup, but a stale record,
timeout, or unverifiable PID alone never authorizes that path. Forced cleanup of a demonstrably live owned
process likewise requires its bound native handle, not merely evidence that some process once used the
record. Dead-process cleanup does not delete shared CAS, Action Cache, plan-cache, or definition objects.

## Source observations and retained evaluation

### What a session observes

There is no single journal object; a session keeps two records and checks them when it ends, and `build` and
`test` once more after the outputs were written ([source snapshot](../build-sources/source-snapshot.md)):

- the reads of plan construction with their results (settings, `BUILD.u` and `EXPORTS.u`, reads through the
  `Build` ability, the read sets of discovery and of reused cache entries, the packages matched by a
  pattern), checked by making the read again;
- the digests of the source inputs of Actions, checked by hashing them again.

What graph validation saw at output roots is checked by validating again. Both records belong to the session:
two simultaneous builds observe the same path independently. `tools/test/source_edit_test.sh` edits each
kind of read during a build.

A retained entry is admitted only if every read in its stored read set, made again by the session, has the
same result; those reads then join the session's record. A raw timestamp or a path's continued existence does
not stand in for them.

### Retained value forms and identities

The shared plan-cache boundary owns the same logical entries in memory and on disk. The in-memory index
points to validated immutable values; it does not invent weaker daemon-specific keys.

| State | Cross-session retention and key | Required admission / reconstruction |
| --- | --- | --- |
| Compiled bundle | The compile cache key (assembled source and library fingerprint), selected frontend/library roots and cantor/UCM versions, format/type markers, and recorded bundle digest | Re-read all source observations used to establish the key, verify digest/type/format before use, then reuse decoded data or the already loaded compatible code image. Rebuild through ordinary UCM if absent |
| Loaded definitions | `RuntimeImageKey`: compiled bundle identity plus runtime/execution form, codec, core type compatibility, JIT/runtime configuration and engine executable identity | `Code.cache_` only after the compiled checks. The in-memory code image never substitutes for source/config/session validation |
| Discovery result | Existing tool digest, arguments, target platform, protocol, cantor-build version, package/discovery dependencies and canonical configuration, with its complete read set | Full direct read-set and Provider validation in this session. Otherwise rerun the pinned discovery tool |
| Static target instantiation | Existing bundle/definition, target/package instantiation boundary, effective configuration, and every discovery/Provider dependency, with complete Build-ability read set | Full direct read-set validation. Values are immutable and later graph construction remains session-local. Current package-level entries are not relabelled as per-target entries |
| Frozen target graph | **Session only** | Construct fresh from admitted target values. Mutable builders, promise/cell links, resolved Action results and graph indices never escape that session |
| Graph validation/path index | **Session only** | Recompute fresh, recording all repository/path observations. No persistent or retained cross-session validation hit in the initial slice |
| Dynamic expansion | **Session only initially** | Existing definition/input/provider keys and ordinary persistent caches may be used, but no new retained expansion-to-frozen-graph shortcut is introduced |
| JIT/native code | Engine-local, optional, and tied to `RuntimeImageKey`; never a persistent source of truth | Admit only with its loaded definition identity. Discard freely and reconstruct from compiled bundles or source |

The retained compiled code is not a retained UCM frontend process. A new source edit may retain unrelated
loaded definitions, but still performs the compile identity's own required source/definition checks.
Similarly, warm JIT code is never a reason to skip target evaluation or graph validation.

### Immutable per-session views

A session receives an immutable snapshot view containing its configuration, record of reads, and selected target
values. The graph builder adds only session-owned maps, package indices, promise cells, and expansion
batches. Retained values are immutable persistent data or opaque runtime definitions, never the session's
mutable graph/cancellation/result store. Once a graph batch is committed, no other session, cache refresh,
edit, or background preparation can mutate it. Two simultaneous builds may validate different outcomes of
the same path independently; neither installs its reads globally.

The initial no-cross-session-graph decision also covers partial fragments, package path indices, and
"already validated" bits. Those require a separately reviewed composition identity for exactly which
package declarations and dynamic additions were present, not merely the union of target-instantiation read
sets. If that optional later extension is pursued, `cantor-bi7e` must settle those identities and complete
source/output, nested package, listing, ancestry and folded-path observations before any such reuse is
enabled. Neither that design nor its implementation blocks the selected resident stages. Until and unless
it is completed and separately adopted, omission is explicit, not a claim that partial reuse is
implemented.

### No filesystem watcher

There is no watcher process, watch-derived cache generation, or claim that an absence of events proves
stability. Every retained-entry admission is checked by the direct probes above and every recorded read by
the final edit checks, so there is no coverage gap to repair when files change between two looks, a watched
root is replaced, events overflow, or a platform cannot represent an absent-path observation.

### Compiling edited build definitions ahead

A compile of a `BUILD.u` takes about a second, so the engine does it before the next build asks
(`packages/cantor-internal/89_ahead.u`):

- It remembers the packages that its build and test sessions loaded, with the configuration of the latest
  one. Nothing else of the repository is looked at.
- Every `CANTOR_PRECOMPILE_SECONDS` (default 5, 0 for never) it reads each one's `BUILD.u` and the
  `EXPORTS.u` it imports, and compiles a changed one into the plan cache, under the ordinary compile-cache
  key. It polls; no events are involved.
- One compile at a time, and only while no session runs. A session that starts during one waits for it: it
  is likely the compile that the session would make itself.
- It runs no discovery, instantiates nothing, launches no Action and reports nothing. A failure is left to
  the build that loads the package.

The next build admits the entry as any compile-cache entry, so a change that was not seen, or an edit during
the compile, costs time and nothing else. A change of `cantor.toml`, a settings file or a rule library is
taken up by the next session; until then what is compiled ahead may go unused.

## Retained local execution pool (stage 2)

### Ownership and compatibility partitions

A retained pool is owned by exactly one engine instance and dies or is deliberately retired with that
owner. It is not a machine-global broker and is not shared across worktrees, local principals, or engine
incarnations. Existing externally managed brokers/workers remain usable under their own operators and are
not adopted. The existing per-build local pool remains the non-resident implementation and a valid
resident-session route when a request has no compatible service-owned store realm. A stalled engine still
owns its retained pools and their full budget until authenticated retirement/discard completes or its
native owner handle proves death. Acquisition timeout never launches a replacement broker/worker set for
the same engine key. An explicitly requested non-resident invocation instead uses its existing bounded
per-build pool and does not mutate the stalled engine or claim its retained pool.

The engine's own identity (its key) already covers the release, the executables' environment, the owner and
the checkout, so pools are told apart only by what varies between its sessions
(`packages/cantor-internal/62_retained.u`):

- the store root, also as a directory (one that was removed and created again is another);
- for every worker group, the command that starts a worker, the broker host, the platform, the platform id
  with its base environment and, for a container worker, the image's id.

A pool also records when it started: if the broker or a worker executable has changed since, or the broker no
longer answers, later sessions get a new pool. A pool that sessions still use is set aside, not stopped, and
goes when they have left. A worker that ended is replaced when the next session takes the pool.

A group holds as many workers as the largest `-j` that has asked for it; sessions share them, and each keeps
its own in-flight limit: the minimum of its `-j`, `--max-in-flight`, and the broker's. This does not change an
Action key or result. The non-resident `-j` keeps its per-build provisioning and build-wide meaning.

### Per-session brokers, grants, and fair shares

A pool has one ordinary Unison broker for its worker groups. Every build session receives a distinct broker
client connection, request-scoped client grant, in-flight counter, cancellation boundary and round-robin
fairness identity. There is no engine-wide client connection hidden behind all builds. Waiting reports are
routed only to the owning session, and a retry keeps the original job's session and execution requirements.

The engine creates a random client token for every session and registers it as a grant on the broker's
standard input, which only the engine can write (`cantor-broker --grants`: `grant <token> <limit> <seconds>`,
`revoke <token>`, `ping`). A grant ends after 60 seconds unless the engine renews it, which it does while the
session runs. Revoking it, or its expiry, closes the session's connection, which drops the session's waiting
jobs and cancels its running ones; an expired grant is noticed while the connection is open, not only when it
is set up. Worker tokens never authorize client submission, client tokens never register workers, and no
token is taken from an earlier build session.

The pool's credentials are the engine's, with the pool's lifetime, not the first build's. **Only pools whose
store is a local one without invocation-specific secrets are retained.** A build with a remote store (from a
settings file or the environment), with `--cache=off` (a scratch store of its own), or through an external
broker uses a per-build pool with its existing lifecycle (or the external broker). There is no automatic
promotion of ambient secrets into a service-owned realm. Retained evaluation can still be used in either case.
Action definitions, argument serialization, input realization and execution policy do not change between
pool routes.

### Capacity, worker caches, and revalidation

| Bound | Default (environment variable of the engine) | When it is reached |
| --- | --- | --- |
| Workers in all pools of the engine | 32 (`CANTOR_POOL_WORKERS`) | Unused pools are retired to make room; a build that still does not fit uses a pool of its own |
| Sessions on one pool | 64 (`CANTOR_POOL_SESSIONS`) | The build fails, saying so |
| Resident set of a worker | 2048 MiB (`CANTOR_POOL_WORKER_RSS_MB`) | The pool is retired when the last session leaves it: loaded code cannot be unloaded |
| Time without a session | 600 s (`CANTOR_POOL_IDLE_SECONDS`) | The pool is retired; the engine stays |

The budget is the engine's: it claims nothing about the machine. Workers keep no definition or code cache of
their own between Actions (a Function Action runs in a process of its own), so a reused worker and a new one
do the same. A replacement worker is a new process with a full handshake, and old results are accepted only
for a job and attempt that the broker still has.

An engine that stops lets its sessions end and then retires its pools; `engine kill` retires them with what
runs on them. Both are done before the engine gives up its records, and `engine status` shows the pools. An
engine that is killed by the system leaves nothing: the broker ends when its standard input closes, and the
workers end with the broker. A worker failure while running remains ordinary worker loss: bounded retry before
visible early publication, no producer retry after visible publication, and no retry for an Action failure or
worker processing error. A broker loss fails its affected sessions rather than inventing a second queue or
replaying from engine memory.

## Bounds, eviction, failure, and replacement

### Bounded volatile ownership

Every retained class has an owner and reclamation rule:

| Owner | Bounded contents | Reclamation |
| --- | --- | --- |
| Session | Configuration, record of reads, graph/cells/results, event queue, credentials, pool grant, session-owned processes | Release on final acknowledgement/cancellation cleanup; keep only a small bounded tombstone without secrets or large result values |
| Engine plan index | Entry-count and serialized-byte budgets for discovered/evaluated values; explicit pins for sessions; code-image/RSS budget | LRU/idle eviction of unpinned handles; direct revalidation on later use; restart/rebuild when representation cannot be reclaimed |
| Engine runtime | Loaded definitions/JIT and process RSS | Admission before new code images; at high water stop new admissions and gracefully recycle at idle. Never kill active work merely to evict |
| Retained pool | Worker/group counts, queued/grant state, process RSS and optional code caches | Stop idle workers, recycle replaced/retired workers, release grants, or stop the owned pool with session-aware drain |
| Ordinary persistent stores | Plan cache, CAS, Action Cache and `unison-objects` under their existing independent policies | No engine-owned exclusive root and no delete-to-recover behavior |

Serialized-size budgets alone cannot bound Unison runtime/JIT memory, so RSS and code-image admission are
also required. A cache handle eviction does not claim to unload `Code.cache_` definitions. Under pressure
the engine first drops unpinned handles and background work, then retires at idle; if it cannot safely admit
a new image it returns a bounded resource diagnostic rather than exceeding policy or silently moving the
build. Exact byte/count/idle defaults require measurement and are operational settings, not compatibility
or cache-key material. Both routes expose enough phase timings to tune service startup, source evaluation,
validation, scheduling, and Action execution separately.

### Failure and replacement matrix

| Event | Required behavior |
| --- | --- |
| Stale/corrupt record or unavailable endpoint before acceptance | Probe only within a deadline, then fail resident acquisition without replacing ownership. Retire through the authenticated addressed instance or prove exact owned-process death before dead-record quarantine; explicit non-resident recovery remains available |
| Protocol-speaking impostor without the instance credential | The client sends only its secret-free `ClientHello`. A missing, forged, mismatched, downgraded, or replayed server authenticator is rejected before `ClientAuth`; send no settings, build/store/broker credentials, session, cancellation, or lifecycle request, and leave runtime/process state untouched |
| Responsive endpoint with the wrong instance, key, policy, or transcript | Refuse before client/request authentication and disclose no session settings or credentials. Never delete its socket/records or redirect lifecycle control to it |
| Missing/invalid/replayed `ClientAuth` | Close the pre-authorization connection without accepting a session or lifecycle operation; fresh nonces prevent authenticator replay on another connection |
| Paused/hung incumbent with active sessions | Fail new resident acquisition and report quarantine/ambiguity; preserve its runtime files, socket, credential, sessions, processes, and retained pools. Start no second engine or retained pool owner and do not disturb existing work; offer `--no-resident` explicitly |
| Authenticated retirement/discard or authoritative native death proof | Clean up only the verified instance's work, then remove its own records or rotate proven-dead records into quarantine under the ownership lock. Only a subsequent start with a new key record, instance ID, and credential may admit new sessions |
| Engine loss after acceptance | Fail/interrupt affected sessions, close their broker clients, clean owned work; no transparent resume |
| CLI disconnect/Ctrl-C | Cancel only that session and track process cleanup; do not retire other sessions or valid retained entries |
| UCM/discovery result failure | Return ordinary plan-construction error for that session; no partial result is promoted to a new successful entry |
| Worker loss / malformed response | Existing broker retry bound, lease, cancellation, early-output and malformed-result behavior, independent of warm state |
| Retained-broker loss | Fail affected broker sessions and cancel outstanding work; reconstruct a pool only for later sessions after its owner is reconstructed under the single-owner rule |
| Idle worker replacement | Full compatibility/capability/credential handshake before registration; old warm entries remain disposable |
| Retirement with active work | Stop admissions, drain and report; do not cancel unrelated or active work to appear graceful |
| Forced discard | After mutual instance authentication, cancel/report the instance's sessions and contained processes, then drop volatile state; an unresponsive instance is left owned unless explicit native-handle cleanup has exact ownership and subsequent death proof, never an unverified stale PID |

A replacement never accepts an old `SessionId`, record of reads, cancellation token, output result, or event
sequence merely because identifiers happen to match. Only complete independently valid persistent entries
survive restart, under their normal store ownership and validation rules.

## Routing, packaging, and current gaps

### Resident, non-resident, and external routes

`build`, `test`, and `query` try resident acquisition by default. `--no-resident` (or
`CANTOR_NO_RESIDENT=1`) constructs a fresh non-resident driver for that invocation. It does not consult or
reuse an existing engine, watcher, retained evaluator or retained local pool, and it does not stop another
invocation's engine. It still uses ordinary persistent plan/Action/definition stores according to their
settings. CI and correctness tests can additionally use empty stores to exercise complete reconstruction.

An explicitly configured external `--broker`/settings endpoint is preserved in both routes and opened once
per build session with that invocation's credentials. Failure to connect remains an error; neither driver
changes it to local execution. Likewise a resident-start/acquisition/authentication failure is an
actionable engine error and never silently means `--no-resident`, whether before or after acceptance.
Recovery from a hung/quarantined incumbent is an authenticated lifecycle operation when it resumes or the
user's explicit `--no-resident` selection. A replacement resident instance is attempted only after the
single-owner retirement/death-proof procedure above, not as an ordinary retry after a timeout.

### Packaging impact

The installed archive has `libexec/cantor-client`, the client of the engine, beside `bin/cantor`,
`libexec/cantor-bin`, `libexec/cantor-broker` and `libexec/cantor-worker`; the engine is `cantor-bin`. The
launcher selects both from the same verified installation rather than `PATH`. Development `tools/dev.sh build`
and packaged archives have the same side-by-side behavior. No system-wide service installation, root daemon,
install-time repository registration, or resident UCM process is required.

The client is another Unison bundle built from the same release libraries; it implies no additional runtime
distribution or host-service installation. Packaging
tests must verify startup from an uninstalled archive location, runtime-directory creation, non-resident
operation when no engine can be launched, version/UCM incompatibility refusal, and a fresh engine
reconstruction after all volatile state disappears. These are complements to existing package and toolchain
tests; toolchains and discovery tools retain their own pinned Artifact/base-environment identities and gain
no engine-only installation shortcut.

### Gaps to close, not existing capabilities

| Current area | Current implementation and gap relative to this design |
| --- | --- |
| CLI (`packages/cantor-internal/99_cli.u`) | Parses settings, directly loads/evaluates packages, starts pools, renders progress, materializes outputs/logs and performs the definition/source final check. It has no common resident/non-resident driver, service protocol, session registry, lifecycle commands, per-session transport cancellation, or `--no-resident` route. Queries check only their plan reads at the end (`finishQuery`), not through a common finalizer |
| Frontend (`packages/cantor-internal/85_frontend.u`, `packages/cantor-internal/46_buildrun.u`) | Has persistent compile/discovery/instantiation caches and direct `cantor.internal.build.holds` checks, but values/read sets are returned to a short-lived CLI. There is no retained entry index/pinning/eviction or loaded `RuntimeImageKey`; current package-level values must not be represented as finer target or graph reuse |
| Graph and canonical paths | Validation constructs per-build graph/package indices and directly probes repository paths. The data needed to admit cross-session validation is not a complete standalone identity/observation record, which is why graph reuse is excluded rather than approximated |
| Broker (`packages/cantor-internal/62_broker.u`) | Has opaque Action routing, per-connection fairness/in-flight reports, role tokens, cancellation-on-disconnect, worker loss/retry and early-output transport. |
| Worker/definition stores | Ordinary serialized object and closure completion already provides the required cold reconstruction path. The design must not bypass it with engine-memory passing or assume a warm cache/codebase exists; worker RSS/code unloading requires measurement and recycling |
| Toolchain/frontend packaging | Pins/builds bundles and workers. |

## Verification strategy

The first correctness matrix compares the same fixtures (1) resident cold process/store, (2) resident warm
process, (3) explicit non-resident fresh process, and (4) non-resident with retained volatile state absent.
Plan-cache-enabled and empty-store runs are distinguished. Reused process/pool state is varied independently
of persistent Action/state caches, and reports compare graph/Status/Action keys, output/log content,
diagnostics classes and exit categories rather than timing.

Required tests include:

- **Cache dependencies:** dependent content file, new/deleted enumeration member, absent path becoming real,
  Provider/discovery and definition/config changes invalidate exactly the affected entries; unrelated edits
  retain them. Bundle digest/type/runtime mismatches never load stale code.
- **Path/graph observations:** source/output file, directory and dangling-link collisions; parent becoming a
  non-directory; nested package markers; ancestor membership/spelling and case/Unicode-fold changes. Every
  used observation is checked after an edit immediately before finalization. With graph cross-session reuse
  disabled, each run still performs fresh graph validation.
- **Per-session isolation:** simultaneous builds see their own working-directory labels, effective settings,
  graph, event order, cancellation and outputs. A changed source during one build cannot mutate another's
  snapshot. No shared mutable package index, graph cell, result or credential exists.
- **Materialization/results:** all build/test/query terminal classes, final-output retrieval and failure,
  partial-build output behavior, broken/slow event consumers, missing final event, exact success gating,
  cache-hit/rerun stdout behavior, and interruption status parity.
- **Cold reconstruction:** remove every process, engine runtime record, loaded code/JIT and worker-local
  cache; reconstruct from ordinary persistent plan/definition/object stores. Then remove those stores too
  and rebuild from source. Worker execution without UCM/codebase proves definition/object completion rather
  than engine-memory dependence.
- **Handshake impersonation:** place a protocol-speaking impostor without the instance credential at the
  recorded endpoint. It can receive only the secret-free `ClientHello`; a missing, forged, or replayed
  server authenticator makes the client refuse before `ClientAuth`. Assert on both connection sides that no
  raw instance credential, reusable equivalent, settings, source/session data, build/store/broker
  credentials, cancellation, finalization, or lifecycle request is disclosed or accepted and that the
  impostor cannot affect runtime/process ownership.
- **Transcript binding and authorization:** mutate the offered/chosen protocol, expected/actual complete
  key, expected/actual instance ID, compatibility report, capabilities, and either nonce; every downgrade,
  mismatch, or missing/unknown field fails closed. Captured server/client authenticators replayed on a
  fresh connection with new nonces fail, including an otherwise valid old lifecycle authenticator. Also
  cover clients without the credential, incompatible CLI/runtime/release, and prove that no request precedes complete
  mutual authentication.
- **Service identity and recovery:** cover checkout move/replacement, stale/corrupt readiness, crash before
  and after acceptance, and an unrelated process at an old endpoint. Requests for an old instance cannot
  affect its replacement or another worktree/principal. Proven-dead records rotate only under the verified
  native ownership/death procedure; new instance IDs/credentials reject old sessions and administrative
  requests.
- **Paused-owner preservation:** pause a genuine engine with active sessions and retained/per-session
  worker processes beyond acquisition and lifecycle deadlines. Competing acquisition fails into the
  documented quarantine/ambiguity state without unlinking/replacing its socket/records/credential,
  cancelling its work, or starting another resident engine or retained pool. Assert that the original
  process/session/process-group identities remain untouched; after resumption the same instance owns later
  acquisition and cleanup. A separate explicit non-resident request can complete with its bounded
  per-build pool without altering the paused instance. Contrast this with authoritative death proof, which
  permits quarantine and later cold replacement without overlap.
- **Cancellation/retirement:** disconnect and Ctrl-C during compile, discovery, queued/running Action and
  result streaming; fail-fast remains distinct; graceful stop rejects new admissions and reports/drains
  active work; forced kill cancels/reaps only owned descendants and completes cleanup without orphans.
- **Stage 2 pool behavior:** concurrent broker fairness/work conservation, independent in-flight limits,
  grant revocation/expiry, incompatible platform/base/backend/store credentials, capacity/idle budgets,
  worker crash before/after visible early publication, broker loss, idle replacement revalidation, malformed
  responses and stale results. A cold worker/cache-miss run is equivalent to a warm run, and per-session or
  non-resident pools preserve all of these cases.
- **Packaged routes:** development and unpacked-archive resident and non-resident builds, authenticated
  lifecycle UX, pin/runtime mismatch, permission failures, bounded startup diagnostics, default refusal on
  ambiguous incumbent ownership, and reconstruction after proven-dead runtime metadata quarantine.

Implementation benchmarks report cold start, source loading/evaluation, read-set/final validation,
scheduling, and actual Action execution separately. Warm speedup, entry hit rate and RSS are measurements
used to tune limits; they are never a substitute for any parity/failure case above. Watch tests are not
required for stage 1 because no watcher exists.

## Deliberately unresolved or excluded choices

- Cross-session partial graph/validation reuse remains unresolved and disabled unless the independent
  optional `cantor-bi7e` design is completed and separately adopted; this document does not silently
  resolve graph-freezing/instantiation open questions. That deferred issue does not block core stages.
- Filesystem watching and background preparation remain outside the implementation slice. The independent
  optional `cantor-n63k` experiment does not block core stages, and there is no guarantee that watching
  will later be adopted.
- Default memory/entry/byte/idle values and useful JIT/warm-worker-cache thresholds require real workload
  measurement. The bounds and admission behavior are selected; arbitrary unmeasured numeric constants are
  not asserted here.
- Persistent CAS/Action/definition/plan store root ownership and distributed GC remain under the existing
  retention/GC work. The engine owns only volatile indexes and its own runtime records.
- Cross-worktree/cross-engine retained worker sharing is not selected. A later proposal would require a
  separate security/resource-owner design and cannot be inferred from matching binaries.
- No automatic recovery is selected for a wholly unresponsive engine that cannot be reached through its
  authenticated control plane. It remains quarantined/owned and acquisition fails, with explicit
  non-resident operation as recovery. Only authenticated retirement/discard or authoritative
  native-handle death proof releases that ownership; socket age, PID state reconstructed from metadata, and
  timeouts are not substitutes. Platform support that cannot provide the required native ownership/death
  proof cannot automatically replace an ambiguous incumbent.

These exclusions retain a complete cold path and known per-session semantics. They are not hidden partial
implementations, and none requires a normative spec change for stages 1 or 2.
