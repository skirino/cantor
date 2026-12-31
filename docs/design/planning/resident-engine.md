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

The selected topology is one short-lived CLI process per invocation, at most one owning `cantor-engine`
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
| Engine entry point | A new internal `libexec/cantor-engine` bundle from the same selected release, started and supervised by the CLI-side launcher logic |
| Shared semantics | Both resident and non-resident routes instantiate the same `BuildSessionDriver` and session finalizer; only the transport/engine adapter differs |
| Initial retained plan state | Loaded compiled bundles, discovery results, and static target-instantiation values, all admitted by direct identity/read-set validation |
| Initial graph state | A fresh, immutable graph and fresh graph validation per session; **no cross-session frozen-fragment or graph-validation reuse** |
| Initial change detection | Direct validation only. There is **no filesystem watcher** in the initial implementation |
| Initial execution | Existing external-broker route or a per-session local pool; a subsequent stage adds retained local pools |
| Non-resident selection | `--no-resident`, with `CANTOR_NO_RESIDENT=1` as the environment equivalent; persistent caches still follow their ordinary rules |
| User-visible outputs | The invoking CLI owns console rendering, `cantor-out` materialization, log writes, exit status, and signal UX |
| Cross-engine pool sharing | Not used. Each retained pool belongs to one engine incarnation; compatible engines do not implicitly share workers |

The implementation stages are deliberately separated:

| Stage | Scope | Issue |
| --- | --- | --- |
| 1 | Engine/control plane, non-resident routing, session snapshot journal, conservative retained evaluation, and existing per-build pools | `cantor-g29m` |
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
- retrieving and materializing requested default outputs and writing Action/test logs; and
- reporting success only after session finalization has validated every used source observation.

The engine owns session execution concerns:

- constructing the effective per-session configuration and store/broker selection from that invocation,
  rather than copying process-global state from another request;
- frontend compilation, discovery, target evaluation, graph construction/validation, dynamic expansion,
  Action scheduling through an injected ordinary broker client, and the source-snapshot journal;
- retained plan entries and their reference/eviction state;
- per-session event queues, cancellation tokens, outstanding work, and any per-session local pool; and
- in stage 2, acquisition and retirement of retained pools, including their worker-group registry.

The broker continues to own opaque job routing, worker leases, per-client fairness/in-flight accounting,
and cancellation. It does not learn labels, Providers, source snapshots, or graph meaning. Platform
containment continues to own recursive Action cleanup after a worker disappears.

Conceptually, the common driver interface is:

```text
BuildSessionDriver.start(SessionRequest)   -> SessionHandle
BuildSessionDriver.events(SessionHandle)   -> ordered SessionEvent stream
BuildSessionDriver.results(SessionHandle)  -> ResultsReady
BuildSessionDriver.finish(SessionHandle,
                          ClientMaterializationOutcome) -> FinalOutcome
BuildSessionDriver.cancel(SessionHandle)   -> cancellation acknowledgement

ResidentDriver    = versioned transport to a retained engine
NonResidentDriver = fresh in-process engine value, destroyed after this invocation
```

`ResultsReady` is not a successful terminal result. The CLI performs the same materialization and log
operations it performs today, calls `finish` with any client-side output failure, and only then receives a
final outcome. Finalization repeats the observation journal check after those client operations. This keeps
all source-derived results subordinate to start-to-end edit detection without moving repository writes into
the engine. Failure of finalization can leave already written outputs, as the current direct CLI path can;
it never turns them into a successful build report. This design adds no cross-invocation atomic output
transaction or new concurrent-writer semantics.

The lifecycle of a session (identity and sequence of events, results that are not yet success, one final
outcome, cancellation) is in `packages/cantor-internal/98_session.u`, and `build` and `test` present their
progress from its events. `query`, the request and result forms of the driver, and the resident adapter are
still to come.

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
session setup reconstructs and validates them through the session journal, including the repository pin.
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
`cantor-engine --serve --runtime-dir <private-dir>`. It passes an explicit allowlist of release,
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
readiness record. Unauthenticated connections are limited to 16 and 10 seconds. An engine is taken to be gone when a connection to its recorded port is refused: it keeps the port
open for as long as it owns its records, and a paused process still does. Unison offers no process handle
or file lock that would be a proof of its own. Records of a gone engine are removed under a takeover lock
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

A separate `cantor-engine` entry point and retained values are not implemented.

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

### One observation journal per session

The initial slice replaces the split definition/source/read-set checks with one `SourceSnapshotJournal`
used by every frontend, discovery, graph-validation, Action-input, and query path. A cached and an uncached
read call the same observation operation. The journal is not a whole-repository scan and stores only paths
actually consulted plus their query-specific outcomes.

An observation key contains an operation-schema version, canonical repository-relative path, and any
operation parameters (for example Provider type/version). Its value preserves the complete semantic result,
not only a timestamp:

| Observation | Recorded and later compared result |
| --- | --- |
| File read | Missing/not-a-regular-file distinction, confinement result, and content digest; the same read primitive returns the bytes |
| Directory enumeration | Missing/not-a-directory distinction and exact visible-name sequence with normal exclusions, sorting and folded-name validation |
| `SourceRef` resolution | Exact regular-file or tree content/form identity, including the selected tree/subpath representation and symlink/confinement behavior |
| Output/path ancestry probe | `lstat`-style object kind for every consulted component, dangling-link presence, real-parent/ancestor spellings and required link/confinement evidence |
| Nested-package/path-membership probe | Presence and content/identity of every consulted package marker and any directory listing used to establish membership or folded ancestry |
| Provider/discovery dependency | Provider label, expected type/version, canonical returned value identity, plus the discovery entry's own complete key and read set |

Operation-specific evidence is intentional: revalidation invokes the **same resolver/read primitive** and
compares its canonical outcome. A raw metadata timestamp, a path's continued existence, or a file digest
alone does not stand in for directory, ancestry, link, listing, or folded-path behavior. A content digest
is computed rather than inferred from file size or mtime. UCM source assembly and other direct frontend
reads go through this layer. A fresh external discovery uses either a mediated snapshot or its versioned
observation report; the engine obtains and journals every reported operation before accepting the result,
and a missing/malformed observation record is an ordinary discovery failure rather than an unrecorded
dependency. This preserves the existing option of a pinned discovery process reporting its reads without
copying the repository, while giving fresh and retained discovery the same final check.

Recording a second incompatible result for the same observation key in one session fails immediately as a
changed source. Equivalent observations coalesce and share cost. The journal retains all first-use results,
including observations made solely to validate an in-memory or persistent cache hit. Discovery Provider
lookups validate their backing discovery read sets rather than treating a Provider returned by another
cached value as independent proof.

Admission of any retained entry is therefore:

1. compute its complete existing logical key using the current definitions and session configuration;
2. pin a candidate immutable entry so eviction cannot remove it during use;
3. directly probe every source/path/discovery observation in its stored read set through this session's
   journal; if anything is absent, unknown, incomparable, or different, discard the candidate for this
   session and recompute it; and
4. use the value only after all required observations match, retaining those observations for final
   validation.

No repository-wide invalidation stamp is added: an edit outside an entry's key/read set does not invalidate
it. Conversely, an unchanged unrelated set cannot compensate for a missing required observation.
Finalization repeats every operation used by that session, including direct compile/source/settings reads
and graph path probes. Any difference makes the result the ordinary "changed during the build (build
again)" failure, regardless of cache hits or an immutable graph. Persistent entries written from mixed
reads remain regenerable data; their identities/read sets prevent promotion to a later successful session,
and the failed session is not reported as successful.

### Retained value forms and identities

The shared plan-cache boundary owns the same logical entries in memory and on disk. The in-memory index
points to validated immutable values; it does not invent weaker daemon-specific keys.

| State | Cross-session retention and key | Required admission / reconstruction |
| --- | --- | --- |
| Compiled bundle | Definition-closure identity required by the compile-cache spec, selected frontend/library roots and cantor/UCM versions, format/type markers, and recorded bundle digest | Re-read all source observations used to establish the key, verify digest/type/format before use, then reuse decoded data or the already loaded compatible code image. Rebuild through ordinary UCM if absent |
| Loaded definitions | `RuntimeImageKey`: compiled bundle identity plus runtime/execution form, codec, core type compatibility, JIT/runtime configuration and engine executable identity | `Code.cache_` only after the compiled checks. The in-memory code image never substitutes for source/config/session validation |
| Discovery result | Existing tool digest, arguments, target platform, protocol, cantor-build version, package/discovery dependencies and canonical configuration, with its complete read set | Full direct read-set and Provider validation through the journal. Otherwise rerun the pinned discovery tool |
| Static target instantiation | Existing bundle/definition, target/package instantiation boundary, effective configuration, and every discovery/Provider dependency, with complete Build-ability read set | Full direct read-set validation. Values are immutable and later graph construction remains session-local. Current package-level entries are not relabelled as per-target entries |
| Frozen target graph | **Session only** | Construct fresh from admitted target values. Mutable builders, promise/cell links, resolved Action results and graph indices never escape that session |
| Graph validation/path index | **Session only** | Recompute fresh, recording all repository/path observations. No persistent or retained cross-session validation hit in the initial slice |
| Dynamic expansion | **Session only initially** | Existing definition/input/provider keys and ordinary persistent caches may be used, but no new retained expansion-to-frozen-graph shortcut is introduced |
| JIT/native code | Engine-local, optional, and tied to `RuntimeImageKey`; never a persistent source of truth | Admit only with its loaded definition identity. Discard freely and reconstruct from compiled bundles or source |

The retained compiled code is not a retained UCM frontend process. A new source edit may retain unrelated
loaded definitions, but still performs the compile identity's own required source/definition checks.
Similarly, warm JIT code is never a reason to skip target evaluation or graph validation.

### Immutable per-session views

A session receives an immutable snapshot view containing its configuration, journal, and selected target
values. The graph builder adds only session-owned maps, package indices, promise cells, and expansion
batches. Retained values are immutable persistent data or opaque runtime definitions, never the session's
mutable graph/cancellation/result store. Once a graph batch is committed, no other session, cache refresh,
edit, or background preparation can mutate it. Two simultaneous builds may validate different outcomes of
the same path independently; neither installs its journal globally.

The initial no-cross-session-graph decision also covers partial fragments, package path indices, and
"already validated" bits. Those require a separately reviewed composition identity for exactly which
package declarations and dynamic additions were present, not merely the union of target-instantiation read
sets. If that optional later extension is pursued, `cantor-bi7e` must settle those identities and complete
source/output, nested package, listing, ancestry and folded-path observations before any such reuse is
enabled. Neither that design nor its implementation blocks the selected resident stages. Until and unless
it is completed and separately adopted, omission is explicit, not a claim that partial reuse is
implemented.

### Watching is not in the initial slice

Stage 1 performs the direct probes above on every retained-entry admission and performs final edit checks
on every used journal entry. There is no watcher process, watch-derived cache generation, fallback interval,
or claim that an absence of events proves stability. Consequently there is no coverage gap to repair when
files change before watching, a watched root is replaced, events overflow, or a platform cannot represent
an absent-path observation.

The independent optional `cantor-n63k` experiment may later inform a separate proposal to use events for
eager eviction or validation prioritization. It does not block core implementation, cannot change these
admission rules, and need not ever be adopted. Any future watch preparation remains outside an authorized
build's Action execution, is tagged by its baseline, and cannot publish a speculative build result. A
missing or uncertain ordered baseline always falls back to the same direct probes or conservative
recomputation.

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

A `PoolKey` includes the engine owner/principal plus separately encoded:

- cantor/managed release closure, worker executable and native helper identities;
- runtime/execution form, serialization/definition codecs, broker protocol and platform-native protocols;
- local execution backend, worker isolation/containment policy, host/container runtime compatible identity,
  worker OS/architecture and exact base environment (including container image digest); and
- worker object/definition store access realm, remote/store authorization scope, resource owner and policy.

Within a pool, a `WorkerGroupKey` additionally identifies its independently advertised execution
capabilities and platform/base environment. One process advertising several environments does not
multiply its capacity. Each group has explicit capacity; all groups share pool-wide process/worker and
memory budgets. Each retained session keeps the current effective broker-client limit: the minimum of
its `-j`, configured/build-tool `--max-in-flight`, and broker-admitted limits. Worker retention does not
create another `N` persistent workers per group for every invocation's `-j`. The non-resident `-j` retains
its current per-build provisioning and build-wide concurrency meaning. Neither route changes an Action key
or result.

### Per-session brokers, grants, and fair shares

A pool has one ordinary Unison broker for its worker groups. Every build session receives a distinct broker
client connection, request-scoped client grant, in-flight counter, cancellation boundary and round-robin
fairness identity. There is no engine-wide client connection hidden behind all builds. Waiting reports are
routed only to the owning session, and a retry keeps the original job's session and execution requirements.

The pool owner creates cryptographically random, finite per-session client grants and distinct worker-role
credentials. Broker-side registration is required because the current static token sets alone do not
express finite per-build grants. Revocation closes the session connection and invalidates the grant;
expiry is checked by broker activity as well as at connection setup, not suspended merely because a
connection stays open. Worker credentials never authorize client submission, client credentials never
register workers, and no token is taken from an earlier build session.

Service-owned pool/store credentials are established explicitly for the pool's access realm and have the
pool's lifetime, not the first build's lifetime. **Stage 2 initially retains only pools whose worker store
is a user-private local filesystem store with no invocation-specific remote-store secret; that local store
root is part of the pool/access key.** A remote/custom store, explicit remote credentials, or another
per-invocation store identity without a matching pool uses a per-session local pool with its existing
lifecycle (or its explicitly configured external broker). There is no automatic promotion of ambient
secrets into a service-owned realm. Retained evaluation can still be used in either case. Action definitions,
argument serialization, input realization and execution policy do not change between pool routes.

### Capacity, worker caches, and revalidation

Pool policy contains at least a total worker/group slot budget, a queued/grant limit, a worker RSS
high-water policy, and bounded idle retirement. Capacity is work-conserving: idle sessions reserve no
workers, while one active session may use available compatible capacity. Independent pools have their own
explicit budgets; the resident engine does not claim an unconfigured machine-wide entitlement. Resource
exhaustion produces a bounded wait/capacity diagnostic, not an unbounded process launch or a changed
execution backend.

Every initial acquisition and every reconnect/replacement validates the pool and worker identity, currently
advertised platform/base environment and capabilities, available capacity, protocol/codec/release/backend,
store access realm and owner. A replacement process gets a fresh process-instance identity and full worker
handshake. Old worker results are accepted only for the still-valid broker job/attempt and session; an
endpoint or PID match cannot restore ownership. Starting a different runtime or base environment creates a
different group/pool, never a label-only "compatible" worker.

Warm worker definition/JIT caches are optional, process-local and initially disabled. Their keys bind object
and definition digests to runtime/codec/worker executable compatibility; they never become Action identity
or publish an output. A cache miss uses ordinary CAS/`unison-objects` retrieval and definition completion.
A fresh worker with no codebase and no warm cache must produce exactly the same result. Local eviction never
deletes shared objects. Because runtime code tables and JIT allocations may not be individually unloadable,
worker RSS/loaded-code high-water marks trigger **idle** worker recycling rather than pretending an LRU
reference decrements native memory.

Idle broker/workers may retire after policy deadlines with no effect on persistent caches. Graceful engine
or pool retirement stops new grants and work, then drains or reports active sessions. Forced discard cancels
session attempts and owned compiler/discovery/worker descendants before releasing the owner. A worker
failure while running remains ordinary worker loss: bounded retry before visible early publication, no
producer retry after visible publication, and no retry for an Action failure or worker processing error.
A broker loss fails its affected sessions rather than inventing a second queue or replaying from engine
memory.

## Bounds, eviction, failure, and replacement

### Bounded volatile ownership

Every retained class has an owner and reclamation rule:

| Owner | Bounded contents | Reclamation |
| --- | --- | --- |
| Session | Configuration, journal, graph/cells/results, event queue, credentials, pool grant, session-owned processes | Release on final acknowledgement/cancellation cleanup; keep only a small bounded tombstone without secrets or large result values |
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

A replacement never accepts an old `SessionId`, journal, cancellation token, output result, or event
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

The installed archive extends its current layout with `libexec/cantor-engine`; `bin/cantor`,
`libexec/cantor-bin`, `libexec/cantor-broker`, and `libexec/cantor-worker` retain their roles. The launcher
selects the engine sibling from the same verified installation rather than `PATH`, and supplies the already
validated UCM/runtime and frontend identities explicitly. Development `tools/dev.sh build` and packaged
archives need the same side-by-side behavior. No system-wide service installation, root daemon, install-time
repository registration, or resident UCM process is required.

The engine is another Unison bundle built from the same release libraries; it implies no additional runtime
distribution or host-service installation. Its archive-size cost is measured rather than assumed. Packaging
tests must verify startup from an uninstalled archive location, runtime-directory creation, non-resident
operation when no engine can be launched, version/UCM incompatibility refusal, and a fresh engine
reconstruction after all volatile state disappears. These are complements to existing package and toolchain
tests; toolchains and discovery tools retain their own pinned Artifact/base-environment identities and gain
no engine-only installation shortcut.

### Gaps to close, not existing capabilities

| Current area | Current implementation and gap relative to this design |
| --- | --- |
| CLI (`packages/cantor-internal/99_cli.u`) | Parses settings, directly loads/evaluates packages, starts pools, renders progress, materializes outputs/logs and performs the definition/source final check. It has no common resident/non-resident driver, service protocol, session registry, lifecycle commands, per-session transport cancellation, or `--no-resident` route. Queries check only their plan reads at the end (`finishQuery`), not through a common finalizer |
| Frontend (`packages/cantor-internal/85_frontend.u`, `packages/cantor-internal/46_buildrun.u`) | Has persistent compile/discovery/instantiation caches and direct `cantor.internal.build.holds` checks, but values/read sets are returned to a short-lived CLI. The current compile key substitutes BUILD content and library fingerprint for the normative definition-closure identity, which a retained implementation must close rather than relabel. There is no retained entry index/pinning/eviction or loaded `RuntimeImageKey`; current package-level values must not be represented as finer target or graph reuse |
| Source snapshot (`packages/cantor-internal/80_engine.u`, source-snapshot design) | Action sources and definitions have separate final checks; Build read-set checks are not all journaled. The current limitation for mid-build `readFile` edits, graph/path probes, Provider/discovery dependencies, cached reads and query finalization requires the unified observation layer; merely porting current digest pairs is insufficient |
| Graph and canonical paths | Validation constructs per-build graph/package indices and directly probes repository paths. The data needed to admit cross-session validation is not a complete standalone identity/observation record, which is why graph reuse is excluded rather than approximated |
| Broker (`packages/cantor-internal/62_broker.u`) | Has opaque Action routing, per-connection fairness/in-flight reports, role tokens, cancellation-on-disconnect, worker loss/retry and early-output transport. It lacks finite dynamically issued per-session grants/expiry and retained owner/instance registration; individual client cancellation and client protocol negotiation also remain gaps to avoid conflating with the new engine protocol |
| Pool (`cantor.internal.pool.startGroups`, CLI `withLocalPool`) | Creates per-build random credentials and broker/worker groups, waits for readiness and always stops them. It has no retained registry, compatibility partitions, shared capacity policy, per-session demand/limit mapping, idle retirement, replacement revalidation, or worker-cache bound/eviction policy |
| Worker/definition stores | Ordinary serialized object and closure completion already provides the required cold reconstruction path. The design must not bypass it with engine-memory passing or assume a warm cache/codebase exists; worker RSS/code unloading requires measurement and recycling |
| Toolchain/frontend packaging | Pins/builds bundles and workers but does not ship `cantor-engine` or its readiness protocol. Managed release closure acquisition is separate work, so complete closure identity must not be replaced by visible version strings |
| Output/result ownership | Engine library helpers expose reports/materialization and CLI performs writes. That split is preserved; a transport result must carry references/status rather than letting a long-lived process independently change another invocation's `cantor-out` presentation |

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
