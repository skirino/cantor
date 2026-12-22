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

None of these is a new kind of cache with weaker identity rules. The [compile cache](../caching/compile-cache.md), [discovery cache](../caching/discovery-cache.md), [instantiation cache](../caching/instantiation-cache.md), and [graph-validation](graph-validation.md) requirements apply independently of whether their state resides in memory or a persistent plan cache. A retained value is reused only under the identity and read-set rules of its existing cache. A different source snapshot or effective configuration does not itself prohibit reuse when every input required by those rules is valid for the later session; conversely, an in-memory representation must not omit any required input. Changes outside the applicable identity and dependency read set do not invalidate the entry.

Retaining a graph representation does not imply that it can replace evaluation, freezing, or validation for the current session. A retained graph fragment or validation result can do so only at a boundary with a complete identity and dependency read set. Reusing it does not transfer a session's mutable frozen graph or permit later expansion or validation to modify shared retained state. A retained graph-validation result must include every source-tree observation on which it depends: source/output collisions, nested-package boundaries, directory membership and ancestry, and case- or Unicode-fold path checks, including sources not declared as Action inputs. Target-instantiation read sets alone do not establish graph validity. If any required graph validation identity or observation is missing or cannot be validated, that validation is rerun.

Volatile retained state belongs to its engine, while snapshots, credentials, cancellation, and results remain session-scoped. Ownership, concurrent use, and reclamation of persistent stores remain governed by [retention and GC](../storage/retention-and-gc.md); introducing an engine does not assign itself exclusive ownership of a shared store or establish a new cache root.

In-memory state and JIT code are disposable optimizations. There must be a supported non-resident execution path, selectable by the user, which does not reuse state left by a resident engine. That path supports CI, diagnosis, recovery, and performance comparison. It may use ordinary persistent caches under their normal rules, but it must not depend on a daemon, filesystem watcher, or process-local state retained from an earlier build's engine or workers. Running it must be possible after all resident state has been lost, without changing build semantics or expected results.

## Transparent use and compatibility

For ordinary interactive use, the CLI finds or starts a compatible resident engine without asking the user to manage it separately. An unavailable engine must produce an actionable error, not leave the invocation waiting indefinitely. It must not silently change repository, build version, configuration, execution backend, or trust domain in order to find a running process.

An engine belongs to one source checkout and one local security owner. A **source checkout** is one repository worktree whose root is the [repository root used by query resolution](query-resolution.md#repository-root-and-labels). Linked worktrees and separate clones are distinct source checkouts even when they share a Git repository, revision, or repository name. Source-derived resident evaluation state is scoped to one worktree; persistent caches can still be shared under their own identity and storage rules. A pathname, repository name, revision, or stale service record alone does not establish checkout identity. Moving or replacing a checkout must not attach a session to resident state for unrelated source content. The identity used for reuse accounts for at least:

- the source checkout, independently of which revision or snapshot an individual build selects;
- the repository-selected cantor-build version, including its associated UCM version;
- the runtime, serialization formats, and engine / CLI protocol versions needed to interpret retained values;
- the local user or security principal allowed to use the service; and
- settings that define the service's permitted resources and trust boundaries.

A per-build configuration or credential is not made process-global by sending it to the engine. Settings that distinguish execution backends or stores are supplied and authorized per session, or are partitioned into an appropriately scoped service; they are never selected from an unrelated session's retained state.

An incompatible CLI or retained value is not used speculatively. A version or compatibility mismatch results in a separate compatible service, an explicit refusal, or safe replacement of an unused incompatible service. Replacement does not silently interrupt an active build. Engine and protocol compatibility does not weaken the repository's [version pin](../build-sources/settings.md#pinning-the-cantor-build-version), the plan-cache key requirements in [caching](../caching/spec.md#plan-side-caches-and-the-cantor-build-version), or [runtime compatibility](../distribution/runtime-compatibility.md).

Compatibility, ownership, and authorization are checked when an engine, broker, or worker is initially acquired and whenever a service or process is replaced. An endpoint, PID, connection, or metadata record continuing to exist does not alone establish process identity. A responsive but unexpectedly replaced or reconfigured process is not assumed to own the old process's state or sessions. An incompatible replacement is rejected; a failure of a process already serving a session follows the ordinary session, broker, or worker failure rules. Recovery based on stale metadata must not terminate or commandeer an unrelated replacement process.

A working CLI remains usable if it finds stale service metadata or a process that no longer responds. Such a process is not treated as a valid engine, and any replacement is distinguished from its old build sessions.

## Snapshot validation and filesystem watching

Each build uses one source snapshot as defined in [Source Artifacts](../artifacts/source-artifacts.md). The resident engine may maintain entries derived from several snapshots, but a session reuses a result or graph fragment only when its applicable dependencies match the observations of this session. A later background update, a second concurrent build, or a changed plan-cache entry must not modify the frozen graph or the source-derived decisions of an active session.

Every source / config observation on which a session relies, including an observation used to validate retained evaluation or graph-validation state, is included in that session's source-snapshot bookkeeping. Such an observation is subject to the same start-to-end edit detection as a freshly performed read. If a recorded dependency differs at the end, the build fails with the ordinary instruction to build again rather than hiding the edit behind an immutable retained graph.

Reuse follows the existing dependency identity and read-set rules. In particular, a retained target-instantiation result is not used merely because there is no filesystem notification: the file-content digests, directory-enumeration results, and absent paths in its [read set](../caching/instantiation-cache.md) must match the current build's snapshot or the entry is conservatively invalidated. The same applies to each dependency of a retained graph-validation result. Validation remains limited to dependencies needed for the retained result and query and does not require scanning the whole repository.

Filesystem watching may be used to:

- discover changes between builds and invalidate potentially affected entries;
- update indexes or prepare derived state for possible future use; and
- avoid revalidating entries already known to need invalidation, prioritize candidates for ordinary read-set validation, or prepare a later baseline observation.

Watching may trigger, prioritize, or narrow validation, but watch coverage or the absence of notification alone never establishes that a retained entry matches the current snapshot. It does not replace the dependency observations required by the applicable cache spec. Any uncertainty about observation coverage requires ordinary read-set validation or conservative invalidation. No resident-engine-specific alternative weakens the reuse conditions of the discovery, instantiation, or graph-validation requirements.

A watch-based observation is useful only when the engine can establish its ordering against a baseline snapshot / read-set observation, leaving no unobserved interval in which a dependency could change. Coverage must remain valid through the later source observation. Changes before the baseline, watched-root replacement, rename or replacement of files and directories, directory-listing and absent-path changes, unreadable paths, and unsupported or failed watches must be accounted for. Overflow, loss, disconnection, unavailable reliable metadata or content, and other uncertainty end the affected observation guarantee; if the affected coverage cannot be bounded, all watch-derived guarantees for the checkout are invalidated. Direct read-set validation can still reuse entries or establish a new baseline. An event, timestamp, or metadata comparison alone does not prove content unchanged.

Background preparation does not broaden a query or eagerly evaluate the whole repository. It follows previously established dependency read sets and is marked as derived from a particular source state; a later build cannot accept it without its normal validation. It must not make an older build observe later source content, launch user build Actions outside an explicitly authorized build session, or publish a speculative plan result as a completed build result.

## Independent sessions, sharing, and cancellation

An active session has a unique identity throughout evaluation, scheduling, cancellation, and reporting. Output, progress, errors, and exit status are returned to the corresponding CLI, including while Actions are still running. A resident engine does not make several builds into one logical broker client merely because it owns or shares a process. The [client fairness and in-flight limits](../execution/scheduling.md#sharing-a-broker-and-workers) remain per build connection or its equivalent isolated broker-session boundary.

Interrupting or disconnecting one CLI requests cancellation of that build only. It does not require stopping the resident engine, terminating other active builds, or discarding unrelated valid cache entries. Cancellation of queued and running Actions follows [scheduling](../execution/scheduling.md). Loss of the CLI does not turn the abandoned session into an untracked background build.

Memory, retained graph state, watches, local workers, and background preparation are bounded by policy. Limits affecting scheduling and exchange of external artifacts are not silently transformed into changes to Action identity or expected build results. Policies may evict or stop unused resources, with an explicit distinction between stopping idle resources and cancelling active work.

An engine entering graceful retirement stops accepting new sessions, and a pool entering retirement stops admitting new work to the capacity being retired. Existing sessions either reach a terminal state or retirement reports that active work prevents completion without ending them unexpectedly. A user-requested forced discard of resident state and termination of managed local processes is separately supported. Forced discard reports and cancels the affected sessions and their queued or running Actions under scheduling and process-containment rules before discarding their owners. It must not leave untracked background work; preserving active work requires graceful retirement. An explicit retirement or discard must affect only the addressed compatible service and its owned local processes; it must not terminate unrelated builds, independent worktrees, or shared processes belonging to other security owners.

There is no required fixed idle timeout. Idle retention and eviction values are operational policy, not cache identity, and an expired service must be restartable using the normal cold path.

## Authentication and permission boundaries

Access to a long-lived service is not authorized solely by possession of a loopback address, an endpoint, or a filesystem path known to another process. A client proves that it may use the selected engine, and the service accepts only its permitted local security principal. Requests do not expose the sessions, outputs, evaluated values, credentials, or execution capacity of other users merely because the processes share a machine.

A local pool retains the same build client / worker role separation and access control as [broker protocol](../distribution/broker-protocol.md#authentication-and-roles). Reusing a broker or worker does not make an earlier build's token an entitlement for a later build. Per-session authorization is established for the operations and resources that session is allowed to use, and revoked or expired credentials are not kept valid merely because a service connection remains open.

Per-build credentials and derived authorization grants are not reusable retained evaluation or execution-pool state. They are available only for their session's authorized operations and are not used after it reaches a terminal or cancelled state, except as needed to terminate that session's outstanding work. They cannot authenticate or authorize a later session. Service-owned credentials have a separately defined owner and lifetime and are not inherited from a build session.

Store credentials and rule-library or code-version compatibility are not interchangeable. Compatible code alone must not cause one session to use another session's private store, remote broker, or elevated permission. Changing authorization invalidates access derived from that authority, without requiring unrelated content-addressed evaluation or Action results to be discarded.

Action workers retain the same isolation as non-resident workers. They do not gain implicit access to the engine's memory, source working tree, codebase, command-line environment, credentials, or other sessions. Sharing local execution capacity cannot produce a daemon-only execution or caching semantic.

## Failure, replacement, and cold-path behavior

Failure of a resident engine fails or interrupts its affected build sessions with a reportable error. If a broker or local pool survives, the affected isolated broker-session boundaries and their queued or running work are terminated or cancelled so that work cannot continue orphaned under a lost owner. A new CLI invocation may establish a new engine, but a session must not silently continue as another session or report success from unverified partial state after an engine replacement. Completed, validated cache entries remain reusable under their ordinary identities; partial evaluation and incomplete results are not promoted to successful cache entries merely because an engine survives or restarts.

An unresponsive or stale service is not left indefinitely as the preferred target for new sessions. It can be rejected or retired without waiting for its evaluation state to become authoritative. Recovery may discard any in-memory state, local worker state, and watches. It does not delete shared content-addressed data solely to recover, nor change remote execution into local execution.

A worker or broker failure follows the existing retry, cancellation, and early-output requirements; reuse of local processes does not relax them. A replacement service cannot inherit another service's live build-session state without an explicit compatible session identity and the guarantees of scheduling and broker protocol.

The non-resident path remains a tested first-class route. Correctness checks must be able to run without reuse of a resident engine, with a fresh process and with retained evaluation caches discarded. Benchmarks distinguish service startup, source loading and evaluation, cache validation, scheduling, and actual Action execution where these can be reported; a speedup in a warm daemon is not a substitute for checking the cold path or cache correctness.

## Operational choices and open questions

- The concrete lifecycle commands and option names, communication protocol, supervision, and readiness records are determined in design.
- Default limits, idle retention, eviction policy, background-preparation budget, and timeout values require measurement and operational experience.
- The granularity of retained evaluation entries and dependency propagation follows the open cache-key questions in [instantiation cache](../caching/instantiation-cache.md).
- Reusable boundaries and dependency identities of partially frozen graphs and graph-validation results remain open with [graph freezing](graph-freezing.md#open-questions) and [graph validation](graph-validation.md). This includes the representation of source/output collision and related validation observations; absent complete identities and dependency observations, reuse cannot replace evaluation or validation.
- Whether one or several equivalent engine services may serve a checkout, and how independent retirement and resource ownership identify their targets, is open. Every service remains within the compatibility and permission boundaries above.
- Whether local capacity is shared across multiple engine services that have identical compatibility and permission boundaries is an operational choice. Sharing must not merge their source snapshots, client identities, credentials, or authorization boundaries.
- Volatile state ownership is defined above. Persistent-store ownership, concurrent use, and reclamation follow the open questions in [retention and GC](../storage/retention-and-gc.md#open-questions); resident engine state does not resolve them.
