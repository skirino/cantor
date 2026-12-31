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

None of these is a new kind of cache with weaker rules. The rules of the [compile cache](../caching/compile-cache.md), [discovery cache](../caching/discovery-cache.md), [instantiation cache](../caching/instantiation-cache.md), and [graph validation](graph-validation.md) apply whether the state is in memory or persistent:

- A retained value is reused only under the identity and read-set rules of its cache. In-memory representations must not leave out any required input.
- A different source snapshot or configuration does not by itself prevent reuse, and changes outside the identity and read set do not invalidate an entry.

A retained graph does not replace evaluation, freezing, or validation in the current session, except where it has a complete identity and dependency read set. Even then, a session's frozen graph is not handed to another, and later expansion or validation does not modify shared retained state.

A retained graph-validation result must record every source-tree observation it depends on, including undeclared sources: source/output collisions, nested-package boundaries, directory membership and ancestry, and case / Unicode-fold path checks. Target-instantiation read sets alone do not show that a graph is valid. If anything required is missing or cannot be checked, validation runs again.

Volatile retained state belongs to its engine, while snapshots, credentials, cancellation, and results remain session-scoped. Ownership, concurrent use, and reclamation of persistent stores remain governed by [retention and GC](../storage/retention-and-gc.md); introducing an engine does not assign itself exclusive ownership of a shared store or establish a new cache root.

In-memory state and JIT code are disposable optimizations. The user can select a **non-resident path** that uses no state left by a resident engine, for CI, diagnosis, recovery, and performance comparison. It may use ordinary persistent caches, but depends on no daemon, watcher, or process state from earlier builds. It works after all resident state is lost, with the same build semantics and results.

## Transparent use and compatibility

For ordinary interactive use, the CLI finds or starts a compatible resident engine without asking the user to manage it separately. An unavailable engine must produce an actionable error, not leave the invocation waiting indefinitely. It must not silently change repository, build version, configuration, execution backend, or trust domain in order to find a running process.

An engine belongs to one source checkout and one local security owner. A **source checkout** is one repository worktree, rooted at the [repository root](query-resolution.md#repository-root-and-labels).

- Linked worktrees and separate clones are different checkouts, even with the same repository, revision, or name. Resident evaluation state belongs to one worktree; persistent caches can still be shared under their own rules.
- A pathname, repository name, revision, or stale service record alone does not identify a checkout. Moving or replacing a checkout must not attach a session to state of unrelated content.

The identity used for reuse accounts for at least:

- the source checkout, independently of which revision or snapshot an individual build selects;
- the repository-selected cantor-build version, including its associated UCM version;
- the runtime, serialization formats, and engine / CLI protocol versions needed to interpret retained values;
- the local user or security principal allowed to use the service; and
- settings that define the service's permitted resources and trust boundaries.

A per-build configuration or credential is not made process-global by sending it to the engine. Settings that distinguish execution backends or stores are supplied and authorized per session, or are partitioned into an appropriately scoped service; they are never selected from an unrelated session's retained state.

An incompatible CLI or retained value is not used speculatively. A version or compatibility mismatch results in a separate compatible service, an explicit refusal, or safe replacement of an unused incompatible service. Replacement does not silently interrupt an active build. Engine and protocol compatibility does not weaken the repository's [version pin](../build-sources/settings.md#pinning-the-cantor-build-version), the plan-cache key requirements in [caching](../caching/spec.md#plan-side-caches-and-the-cantor-build-version), or [runtime compatibility](../distribution/runtime-compatibility.md).

Compatibility, ownership, and authorization are checked when an engine, broker, or worker is acquired, and again when a process is replaced:

- A surviving endpoint, PID, connection, or metadata record does not prove process identity.
- A replaced or reconfigured process is not assumed to own the old process's state or sessions, and an incompatible one is rejected.
- A failing process that serves a session follows the ordinary failure rules.
- Recovery from stale metadata must not terminate or take over an unrelated process.

A working CLI remains usable if it finds stale service metadata or a process that no longer responds. Such a process is not treated as a valid engine, and any replacement is distinguished from its old build sessions.

## Snapshot validation and filesystem watching

Each build uses one source snapshot as defined in [Source Artifacts](../artifacts/source-artifacts.md). The resident engine may maintain entries derived from several snapshots, but a session reuses a result or graph fragment only when its applicable dependencies match the observations of this session. A later background update, a second concurrent build, or a changed plan-cache entry must not modify the frozen graph or the source-derived decisions of an active session.

Every source / config observation on which a session relies, including an observation used to validate retained evaluation or graph-validation state, is included in that session's source-snapshot bookkeeping. Such an observation is subject to the same start-to-end edit detection as a freshly performed read. If a recorded dependency differs at the end, the build fails with the ordinary instruction to build again rather than hiding the edit behind an immutable retained graph.

Reuse follows the existing identity and read-set rules. The absence of a filesystem notification is not enough: the file digests, directory listings, and absent paths of the [read set](../caching/instantiation-cache.md) must match the current snapshot, or the entry is invalidated. The same holds for each dependency of a retained graph-validation result. Only those dependencies are checked; the whole repository is not scanned.

Filesystem watching may be used to:

- discover changes between builds and invalidate potentially affected entries;
- update indexes or prepare derived state for possible future use; and
- avoid revalidating entries already known to need invalidation, prioritize candidates for ordinary read-set validation, or prepare a later baseline observation.

Watching may trigger, prioritize, or narrow validation, but watch coverage or the absence of notification alone never establishes that a retained entry matches the current snapshot. It does not replace the dependency observations required by the applicable cache spec. Any uncertainty about observation coverage requires ordinary read-set validation or conservative invalidation. No resident-engine-specific alternative weakens the reuse conditions of the discovery, instantiation, or graph-validation requirements.

A watch-based observation counts only if it is ordered against a baseline observation with no gap in which a dependency could change, and coverage lasts through the later observation.

- Watching must account for changes before the baseline, replacement of the watched root, renames and replacements, listing and absent-path changes, unreadable paths, and unsupported or failed watches.
- Overflow, loss, disconnection, unreliable metadata, or any other uncertainty ends the guarantee for the affected paths, or for the whole checkout if they cannot be bounded. Entries can still be reused by checking the read set directly.
- An event, timestamp, or metadata comparison alone never proves that content is unchanged.

Background preparation does not broaden a query or eagerly evaluate the whole repository. It follows previously established dependency read sets and is marked as derived from a particular source state; a later build cannot accept it without its normal validation. It must not make an older build observe later source content, launch user build Actions outside an explicitly authorized build session, or publish a speculative plan result as a completed build result.

## Independent sessions, sharing, and cancellation

An active session has a unique identity throughout evaluation, scheduling, cancellation, and reporting. Output, progress, errors, and exit status are returned to the corresponding CLI, including while Actions are still running. A resident engine does not make several builds into one logical broker client merely because it owns or shares a process. The [client fairness and in-flight limits](../execution/scheduling.md#sharing-a-broker-and-workers) remain per build connection or its equivalent isolated broker-session boundary.

Interrupting or disconnecting one CLI requests cancellation of that build only. It does not require stopping the resident engine, terminating other active builds, or discarding unrelated valid cache entries. Cancellation of queued and running Actions follows [scheduling](../execution/scheduling.md). Loss of the CLI does not turn the abandoned session into an untracked background build.

Memory, retained graph state, watches, local workers, and background preparation are bounded by policy. Limits affecting scheduling and exchange of external artifacts are not silently transformed into changes to Action identity or expected build results. Policies may evict or stop unused resources, with an explicit distinction between stopping idle resources and cancelling active work.

Stopping is either graceful or forced:

- **Graceful retirement**: the engine accepts no new sessions, and a retiring pool admits no new work. Active sessions finish, or retirement reports that they prevent completion.
- **Forced discard** (requested by the user): affected sessions and their queued or running Actions are cancelled and reported before their owners are discarded, leaving no untracked background work.

Both affect only the addressed service and its own processes, never unrelated builds, other worktrees, or processes of other security owners.

There is no required fixed idle timeout. Idle retention and eviction values are operational policy, not cache identity, and an expired service must be restartable using the normal cold path.

## Authentication and permission boundaries

Access to a long-lived service is not authorized solely by possession of a loopback address, an endpoint, or a filesystem path known to another process. A client proves that it may use the selected engine, and the service accepts only its permitted local security principal. Requests do not expose the sessions, outputs, evaluated values, credentials, or execution capacity of other users merely because the processes share a machine.

A local pool retains the same build client / worker role separation and access control as [broker protocol](../distribution/broker-protocol.md#authentication-and-roles). Reusing a broker or worker does not make an earlier build's token an entitlement for a later build. Per-session authorization is established for the operations and resources that session is allowed to use, and revoked or expired credentials are not kept valid merely because a service connection remains open. A service partitioned by credentials holds them as service-owned credentials.

Outside such a service, per-build credentials and derived authorization grants are not reusable retained evaluation or execution-pool state. They are available only for their session's authorized operations and are not used after it reaches a terminal or cancelled state, except as needed to terminate that session's outstanding work. They cannot authenticate or authorize a later session. Service-owned credentials have a separately defined owner and lifetime. A service may take them from the build session that starts it only if it serves no session other than those that present the same credentials; it may then hold them until it exits.

Store credentials and rule-library or code-version compatibility are not interchangeable. Compatible code alone must not cause one session to use another session's private store, remote broker, or elevated permission. Changing authorization invalidates access derived from that authority, without requiring unrelated content-addressed evaluation or Action results to be discarded.

Action workers retain the same isolation as non-resident workers. They do not gain implicit access to the engine's memory, source working tree, codebase, command-line environment, credentials, or other sessions. Sharing local execution capacity cannot produce a daemon-only execution or caching semantic.

## Failure, replacement, and cold-path behavior

When a resident engine fails, its build sessions fail with a reportable error.

- Work left on a surviving broker or pool is cancelled, so that nothing runs without an owner.
- A new invocation may start a new engine, but no session silently continues as another or reports success from partial state.
- Completed, validated cache entries stay reusable. Partial or incomplete results never become cache entries.

An unresponsive or stale service is not left indefinitely as the preferred target for new sessions. It can be rejected or retired without waiting for its evaluation state to become authoritative. Recovery may discard any in-memory state, local worker state, and watches. It does not delete shared content-addressed data solely to recover, nor change remote execution into local execution.

A worker or broker failure follows the existing retry, cancellation, and early-output requirements; reuse of local processes does not relax them. A replacement service cannot inherit another service's live build-session state without an explicit compatible session identity and the guarantees of scheduling and broker protocol.

The non-resident path remains a tested first-class route. Correctness checks must be able to run without reuse of a resident engine, with a fresh process and with retained evaluation caches discarded. Benchmarks distinguish service startup, source loading and evaluation, cache validation, scheduling, and actual Action execution where these can be reported; a speedup in a warm daemon is not a substitute for checking the cold path or cache correctness.

## Open questions

- Reusing partially frozen graphs and graph-validation results across sessions is open. It includes the observations behind source / output collision checks; without complete identities and dependency observations, reuse cannot replace evaluation or validation.
- Whether several equivalent engine services may serve a checkout or share local capacity is open. Sharing must not merge their source snapshots, client identities, credentials, or authorization boundaries, and every service remains within the compatibility and permission boundaries above.
- Persistent-store ownership, concurrent use, and reclamation follow the open questions in [retention and GC](../storage/retention-and-gc.md#open-questions).
