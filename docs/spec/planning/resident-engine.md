# Resident engine daemon

## Purpose and scope

This document defines how a short-lived CLI uses a resident build engine, how evaluation state survives across builds, and how local broker / worker capacity can be retained with that state. Action execution through a broker and the consistency rules of the [source snapshot](../artifacts/source-artifacts.md) are unchanged.

A resident engine is the normal optimization path for interactive local development. It is not required for build semantics and must not become the authority from which correct results can only be reconstructed. The requirements here concern logical services and state ownership, not a particular IPC, process layout, or supervision mechanism.

## Build sessions and retained state

Every `build`, `test`, or `query` invocation creates a distinct **build session**. A session has its own request, working-directory context for resolving targets, effective configuration, source snapshot, credentials and permissions, progress reporting, cancellation, and terminal result. Its source snapshot and configuration do not change merely because another build starts or a watched file changes.

A **resident engine** accepts sessions from the CLI and retains reusable state after an individual CLI invocation exits. It may retain:

- compiled build definitions and rule-library code;
- code loaded into a runtime, including JIT-compiled code compatible with that runtime;
- discovery and target-instantiation results with their dependency identities and read sets;
- materialized partial graphs and their validation results;
- indexes needed to find and reuse these entries;
- other derived plan-side state whose dependencies are explicit; and
- references to local execution capacity managed under [local execution](../execution/local-execution.md).

None of these is a new kind of cache with weaker identity rules. The [compile cache](../caching/compile-cache.md), [discovery cache](../caching/discovery-cache.md), [instantiation cache](../caching/instantiation-cache.md), and graph-validation requirements apply independently of whether their state resides in memory or a persistent plan cache. Retaining a value does not permit reusing it for a different definition, configuration, discovery result, or source snapshot.

In-memory state and JIT code are disposable optimizations. There must be a supported non-resident execution path, selectable by the user, which does not reuse state left by a resident engine. That path supports CI, diagnosis, recovery, and performance comparison. It may use ordinary persistent caches under their normal rules, but it must not depend on a daemon, filesystem watcher, or state left in a worker's memory. Running it must be possible after all resident state has been lost, without changing build semantics or expected results.

## Transparent use and compatibility

For ordinary interactive use, the CLI finds or starts a compatible resident engine without asking the user to manage it separately. An unavailable engine must produce an actionable error, not leave the invocation waiting indefinitely. It must not silently change repository, build version, configuration, execution backend, or trust domain in order to find a running process.

An engine belongs to one source checkout and one local security owner. Different worktrees do not share source-derived evaluation state merely because they have the same repository name. The identity used for reuse accounts for at least:

- the source checkout, independently of which revision or snapshot an individual build selects;
- the repository-selected cantor-build version, including its associated UCM version;
- the runtime, serialization formats, and engine / CLI protocol versions needed to interpret retained values;
- the local user or security principal allowed to use the service; and
- settings that define the service's permitted resources and trust boundaries.

A per-build configuration or credential is not made process-global by sending it to the engine. Settings that distinguish execution backends or stores are supplied and authorized per session, or are partitioned into an appropriately scoped service; they are never selected from an unrelated session's retained state.

An incompatible CLI or retained value is not used speculatively. A version or compatibility mismatch results in a separate compatible service, an explicit refusal, or safe replacement of an unused incompatible service. Replacement does not silently interrupt an active build. Engine and protocol compatibility does not weaken the repository's [version pin](../build-sources/settings.md#pinning-the-cantor-build-version), the plan-cache key requirements in [caching](../caching/spec.md#plan-side-caches-and-the-cantor-build-version), or [runtime compatibility](../distribution/runtime-compatibility.md).

A working CLI remains usable if it finds stale service metadata or a process that no longer responds. Such a process is not treated as a valid engine, and any replacement is distinguished from its old build sessions.

## Snapshot validation and filesystem watching

Each build uses one source snapshot as defined in [Source Artifacts](../artifacts/source-artifacts.md). The resident engine may maintain entries from several snapshots, but a session chooses results and graph fragments compatible with its own snapshot. A later background update, a second concurrent build, or a changed plan-cache entry must not modify the frozen graph or the source-derived decisions of an active session.

Reuse follows the existing dependency identity and read-set rules. In particular, a retained target-instantiation result is not used merely because there is no filesystem notification: the required content digests, directory results, and absent paths in its [read set](../caching/instantiation-cache.md) must either match the current build's snapshot or be conservatively invalidated. Validation remains limited to dependencies needed for the query and does not require scanning the whole repository.

Filesystem watching may be used to:

- discover changes between builds and invalidate potentially affected entries;
- update indexes or prepare derived state for possible future use; and
- reduce unnecessary validation work when observation is known to be complete and current.

Watching is an optimization, not proof that a file or directory is unchanged. Before reuse, either a matching read-set observation against the current snapshot or a separately justified complete-observation guarantee is required. A watch that cannot provide this guarantee only marks entries as candidates for checking or invalidation.

The engine must account for changes before an observation is established, rename or replacement of files and directories, directory-listing and previously absent-path changes, unreadable paths, and unsupported or failed watches. Overflow, loss, disconnection, or uncertainty about watch coverage invalidates the affected observations. Coverage that cannot be established is treated as incomplete rather than assuming that unobserved files were unchanged.

Background preparation does not broaden a query or eagerly evaluate the whole repository. It follows previously established dependency read sets and is marked as derived from a particular source state; a later build cannot accept it without its normal validation. It must not make an older build observe later source content, launch user build Actions unnoticed, or publish a speculative plan result as a completed build result.

## Independent sessions, sharing, and cancellation

An active session has a unique identity throughout evaluation, scheduling, cancellation, and reporting. Output, progress, errors, and exit status are returned to the corresponding CLI, including while Actions are still running. A resident engine does not make several builds into one logical broker client merely because it owns or shares a process. The [client fairness and in-flight limits](../execution/scheduling.md#sharing-a-broker-and-workers) remain per build connection or its equivalent isolated broker-session boundary.

Interrupting or disconnecting one CLI requests cancellation of that build only. It does not require stopping the resident engine, terminating other active builds, or discarding unrelated valid cache entries. Cancellation of queued and running Actions follows [scheduling](../execution/scheduling.md). Loss of the CLI does not turn the abandoned session into an untracked background build.

Memory, retained graph state, watches, local workers, and background preparation are bounded by policy. Limits affecting scheduling and exchange of external artifacts are not silently transformed into changes to Action identity or expected build results. Policies may evict or stop unused resources, with an explicit distinction between stopping idle resources and cancelling active work.

A graceful engine or local-pool retirement either finishes draining active sessions or reports that they prevent retirement without ending them unexpectedly. A user-requested discard of resident state and termination of managed local processes is separately supported and identifies whether active sessions will be cancelled. An explicit retirement or discard must affect only the addressed compatible service and its owned local processes; it must not terminate unrelated builds, independent worktrees, or shared processes belonging to other security owners.

There is no required fixed idle timeout. Idle retention and eviction values are operational policy, not cache identity, and an expired service must be restartable using the normal cold path.

## Authentication and permission boundaries

Access to a long-lived service is not authorized solely by possession of a loopback address, an endpoint, or a filesystem path known to another process. A client proves that it may use the selected engine, and the service accepts only its permitted local security principal. Requests do not expose the sessions, outputs, evaluated values, credentials, or execution capacity of other users merely because the processes share a machine.

A local pool retains the same build client / worker role separation and access control as [broker protocol](../distribution/broker-protocol.md#authentication-and-roles). Reusing a broker or worker does not make an earlier build's token an entitlement for a later build. Per-session authorization is established for the operations and resources that session is allowed to use, and revoked or expired credentials are not kept valid merely because a service connection remains open.

Store credentials and rule-library or code-version compatibility are not interchangeable. Compatible code alone must not cause one session to use another session's private store, remote broker, or elevated permission. Changing authorization invalidates access derived from that authority, without requiring unrelated content-addressed evaluation or Action results to be discarded.

Action workers retain the same isolation as non-resident workers. They do not gain implicit access to the engine's memory, source working tree, codebase, command-line environment, credentials, or other sessions. Sharing local execution capacity cannot produce a daemon-only execution or caching semantic.

## Failure, replacement, and cold-path behavior

Failure of a resident engine fails or interrupts its affected build sessions with a reportable error. A new CLI invocation may establish a new engine, but a session must not silently double as another session or report success from an unverified partial state after an engine replacement. Completed, validated cache entries remain reusable under their ordinary identities; partial evaluation and incomplete results are not promoted to successful cache entries merely because an engine survives or restarts.

An unresponsive or stale service is not left indefinitely as the preferred target for new sessions. It can be rejected or retired without waiting for its evaluation state to become authoritative. Recovery may discard any in-memory state, local worker state, and watches. It does not delete shared content-addressed data solely to recover, nor change remote execution into local execution.

A worker or broker failure follows the existing retry, cancellation, and early-output requirements; reuse of local processes does not relax them. A replacement service cannot inherit another service's live build-session state without an explicit compatible session identity and the guarantees of scheduling and broker protocol.

The non-resident path remains a tested first-class route. Correctness checks must be able to run without reuse of a resident engine, with a fresh process and with retained evaluation caches discarded. Benchmarks distinguish service startup, source loading and evaluation, cache validation, scheduling, and actual Action execution where these can be reported; a speedup in a warm daemon is not a substitute for checking the cold path or cache correctness.

## Operational choices and open questions

- The concrete lifecycle commands and option names, communication protocol, supervision, and readiness records are determined in design.
- Default limits, idle retention, eviction policy, background-preparation budget, and timeout values require measurement and operational experience.
- The granularity of retained graph entries and dependency propagation follows the open cache-key questions in [instantiation cache](../caching/instantiation-cache.md).
- Whether local capacity is shared across multiple engine services that have identical compatibility and permission boundaries is an operational choice. Sharing must not merge their source snapshots, client identities, credentials, or authorization boundaries.
