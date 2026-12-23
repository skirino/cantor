# Early outputs of an Action

Corresponding specs: [Action semantics](../../spec/execution/action-semantics.md),
[Scheduling](../../spec/execution/scheduling.md), [Action Cache identity](../../spec/caching/action-cache-identity.md),
[Build results](../../spec/execution/build-results.md), [Graph freezing](../../spec/planning/graph-freezing.md),
[Dynamic graph](../../spec/planning/dynamic-graph.md), [Broker protocol](../../spec/distribution/broker-protocol.md),
[CAS](../../spec/storage/cas.md), and [language rules](../../spec/language-rules/spec.md).

Requirements satisfied: let an Action start when all its input Artifacts have immutable, retrievable
identities, rather than requiring every producing Action to exit first; preserve final target/build
semantics when a producer later fails. The initial use case is `.rmeta` publication during rustc
codegen from the [Rust per-invocation spike](../../development/spikes/rust-per-invocation-actions.md).

The corresponding specs define the behavior; this note defines the execution and protocol forms. The
standalone [early-output spike](../../development/spikes/early-action-outputs.md) remains useful history,
but its polling and manual scheduling are not production mechanisms. The normative-spec decision was
`cantor-k59v`; production integration is tracked by `cantor-ue89`.

## Boundary: Artifact readiness is not Action completion

An ordinary final result makes all of an Action's declared outputs ready at once. An early event adds
one more transition:

```text
output absent -> declared execution running -> immutable output ready -> producer Action complete
                                             \-> Action failed; no final target success
```

The output-ready transition resolves a particular `(output path, Artifact digest)`. It is not an
`ActionResult`, does not complete a target, and never becomes a partial Action Cache entry. The
existing final `ActionResult` remains the complete exit/output/log record.

Only inputs whose Artifacts are ready participate in dependent Action resolution and its Action key.
An early digest has no provisional marker: it is the same content identity the final result must
confirm. A dependent therefore reads a CAS snapshot, never the producer's mutable sandbox pathname.

## Declaration and immutable publication

- `ActionSpec` has validated package-relative `earlyOutputs : [Text]`, a subset of only the `RegularFile` `OutputDecl` paths; `ResolvedAction` package-qualifies these alongside all output paths/forms. An empty list means final-only behavior. Including this list in canonical Action key material is conservative: declarations with incompatible early-event sharing do not accidentally share same-key execution merely because their final-file semantics agree.
- A pure alias has no early event of its own. Its output cell forwards the original Artifact's validated immutable digest at the alias's canonical path, while the alias target and every final-only graph operation continue to wait for original producer success. The consumer Action key uses that alias path and original digest, without an alias cache entry.
- Early publication is optional at run time. Without an early event, final successful collection
  makes the output ready as usual.
- The first version permits regular files only, including the executable bit in their digest.
  ArtifactTree early outputs, Function Actions, and built-in fetches retain final-only publication.
  An input path below an early file is not separately publishable; a future early tree must publish
  its complete immutable manifest and byte/pack closure before making any subpath available.
- A tool or wrapper requests publication only after closing a complete file or atomically renaming it
  to the declared path. File existence, stdout, and polling for an apparently stable size/hash are
  not production publication signals.
- The worker validates the path and file kind, snapshots the file, computes its digest, and publishes
  the bytes as immutable CAS content. It acknowledges the request only after the configured shared
  store permits dependent workers to retrieve the complete representation. The acknowledgement tells
  the wrapper that publication succeeded; after requesting publication it must not modify, delete,
  rename over, or replace the path.
- The worker re-digests every early file during final collection. A missing file, changed executable
  bit, changed bytes, or different final digest is a failed Action, not a replacement version.
  Dependents continue to address the original immutable snapshot.

The publication helper is synchronous. The Action invokes `cantor-worker --publish-early <control> <path>`.
The helper rejects missing, non-regular, and symbolic-link outputs, snapshots the file and executable bit into
a private request directory, and atomically exposes the request. The worker publishes that snapshot to CAS and
atomically writes the acknowledgement only after shared-store visibility. Control files avoid stdout/stderr
ownership questions and also work in a network-disabled Linux sandbox.
The worker supplies `CANTOR_EARLY_OUTPUT_REPOSITORY` alongside the publisher and control paths. The helper
validates it as a normalized absolute root and reads `<CANTOR_EARLY_OUTPUT_REPOSITORY>/<path>`; Linux
uses `/sandbox`, while macOS uses the attempt-local repository. The control path is never used to
rediscover the repository root. The control/snapshot directory is in the attempt's private area,
while `<path>` is the canonical output resolved against the separate sparse repository root; it is
never interpreted relative to the attempt root. The immutable-snapshot and
no-subsequent-mutation requirements are unchanged.

Early CAS writes are transport between executions, not evidence of producer success. They therefore
remain possible with a read-only Action Cache, while `cache=off` retains its existing scratch-store
policy. Long-running early-only objects need in-flight retention; an unrelated local or remote GC
must not reclaim bytes on which pending/running dependents still rely. Each build has a marker directory
under `inflight/`; a heartbeat lets local GC expire markers left by a crashed build without collecting
artifacts of a concurrently running one. Publication and CAS reclamation of one content digest share a
short inter-process lock: the publisher installs the marker and checks CAS visibility inside it, while GC
rechecks the marker immediately before unlinking. Locks are never stolen based on age; an abandoned lock
causes a bounded error naming its path rather than unsafe recovery or an infinite wait. Remote store policies
remain responsible for equivalent shared retention when remote reclamation is introduced;
the current local GC does not delete remote objects.

## Per-output scheduling and final barriers

Each target execution has three distinct pieces of state:

```text
finalOutcome : Promise Outcome
outputs      : Map outputPath (Promise (Either Failure Digest))
execution    : shared early-event stream and final ActionResult
```

1. Every actual Artifact input waits for its referenced output cell. Different inputs from one
   producer may become ready at different times. An alias cell forwards its original cell and adds
   no worker execution; the resolved input retains the alias path and exact original digest.
2. An early cell resolves on a validated early event; every other output cell resolves on final
   successful collection. Final producer failure fails all unresolved cells so waiters cannot hang.
3. A dependent resolves and is submitted only after all inputs are ready and no failure prevents new
   admission. The early event neither resolves non-early outputs nor releases a worker slot.
4. `extraDeps`, test dependencies, and other explicit non-Artifact dependencies remain final
   completion barriers. `TargetSpec.deps` currently flattens these with input-derived dependencies;
   production needs dependency-kind metadata rather than inferring the distinction from the union.
5. Same-key in-build dedup shares the complete `execution`, including its output cells and early
   events—not just a final-result promise. Cross-client execution remains independent, as it is now.
6. Even after its Action succeeds, a dependent target's final success waits for final success of the
   upstream targets whose early readiness it used. A late upstream failure prevents successful target
   outcomes, tests, default-output materialization, and successful build completion.
7. Provider evaluation whose value depends on generated content, dynamic graph expansion, producer
   progress (`[ran]`/`[cached]` success), and producer Action Cache publication remain final-result
   operations. Final-only graph mutation avoids partially installing a graph after an early expansion
   Artifact is published.

Progress remains a dependency-ordered final report, not an assertion about real completion order.
Early events consume no worker-dispatch fairness turn, do not renew a lease, and do not release
connection in-flight counts. With one worker or an in-flight quota of one a dependent can simply
remain queued until producer exit; this loses overlap but does not deadlock because the producer
never waits for that dependent.

## Failure, cache, retry, and cancellation

| Situation after an early event | Required behavior |
| --- | --- |
| Producer exits nonzero, times out, loses another output, or changes the early file | Fail that Action and the build according to fail-fast policy; do not cache producer success. Fail unresolved output cells. |
| A dependent has already started or completed | Do not rewrite its input digest or pretend it never ran. Apply ordinary fail-fast/cancellation rules, but gate its target success on final upstream success and do not run its tests/materialize its outputs in the failed build. |
| A dependent Action succeeds | Its ordinary Action Cache entry may remain. It is keyed by immutable declared input content, not by producer execution success. No producer/partial-result cache key is introduced. |
| Producer worker is lost before any early event is externally visible | Apply the existing bounded worker-loss retry. Harmless unreferenced CAS objects from the lost attempt are permitted. |
| Producer worker is lost after the first visible early event | Treat the logical Action as failed; do not retry it in this initial design. A second attempt could expose a conflicting digest and fan out incompatible dependents. |
| Cancellation or timeout races publication | Commit no new event after terminal cancellation/timeout has been observed. Existing published snapshots are not rolled back; ordinary result-retention and later GC rules apply. |
| Duplicate, undeclared, non-early, wrong-kind, or post-final event | Reject it as a worker protocol error. Conflicting duplicate events must never replace the first digest. |

Disabling retry after visible publication is deliberately simpler than attempt-scoped speculative
execution. Restoring such retries would require execution epochs plus cancellation/restart rules for
dependents already using an earlier attempt's digest. Dependent Actions themselves keep ordinary
worker-loss retry because all their declared inputs are already immutable.

## Execution and protocol shapes

The local runner accepts a publication callback beside its final result:

```text
ResolvedAction
-> (EarlyOutputPublication -> {IO, Exception} ())
-> {IO, Exception} ActionResult

ExecutionEvent
  = EarlyOutput outputPath artifactDigest
  | FinalResult ActionResult
```

The callback returns only after CAS visibility. The engine validates event ordering and updates the
output cells; the worker independently enforces final digest reconciliation. Early admission and the
complete callback share one gate with process completion, cancellation, and timeout transitions. An
already-admitted callback finishes before terminal teardown; a terminal transition admitted first
prevents every later publication, including one whose helper request is already buffered.

Execution separates input resolution and preparation from external process execution:

```text
RESOLVE_INPUTS -> PREPARE (sandbox, immutable staging) -> EXEC
                                     |                        |
                                     |                  ACCEPT_EARLY -> EXEC
                                     |                        |
                                     +------------------> FINALIZE
```

`RESOLVE_INPUTS` waits on Artifact cells and resolves immutable input paths. `PREPARE` owns sandbox and
read-only staging, not target success. `ACCEPT_EARLY` synchronously validates, retains, and binds one
snapshot without releasing execution capacity. `FINALIZE` reconciles the complete result and only then
admits Action Cache writes and target/final-graph outcomes. An Action execution therefore has its own
state, distinct from both its Artifact cells and target outcome; queue capacity and lease waits are
reasons an execution has not started or completed, not Artifact readiness failures.

For remote execution, add an ordered per-job control frame beside the existing terminal result:

```text
worker -> broker: early job-id event-bytes
broker -> client: early job-id event-bytes
```

The broker continues to treat the output/path/digest payload as opaque. It records only whether an
early frame for that job became visible, for the no-retry decision, and ensures `early` precedes
`done`. Client fan-out preserves that order. Sharing one result writer must not reorder concurrent
early/final messages. An early frame leaves the job occupying its worker until `done`.

For each job, the early-acceptance check and complete client forwarding are one serialized operation with
respect to lease expiry. Once expiry wins, a buffered frame cannot be forwarded later. Visibility is
recorded before invoking the client callback, so callback or forwarding failure cannot make a conflicting
retry appear safe. Expiry after acceptance can still terminate the producer; the no-retry rule then applies.

Changing `ActionSpec`/`ResolvedAction` requires an explicit Action object/execution-semantics version;
the broker control protocol has its own version. Early-unaware peers must not silently accept the new
Action object or messages. Neither change requires a new final `ActionResult` representation. An
unsupported backend can run the declaration with ordinary final publication when that is part of its
negotiated contract, but must not deadlock waiting for an event it cannot transport.

The initial design leaves per-Action platform routing, Function Action loader/runner isolation,
read-only staging and credentials, memory/deadline controls, process-group cleanup, and existing
ArtifactTree final-result handling unchanged. Any later Function early publication must preserve
those boundaries rather than exposing the worker or broker control channel to evaluated function code.

## Verification and sequencing

The standalone rustc spike demonstrates the essential real-tool property: a dependent compiles its
metadata from an immutable early `.rmeta` while the logical producer remains incomplete, and final
publication digest/no-mutation checks pass. Its stable-file polling and manual scheduling are not a
production protocol and prove no end-to-end speedup.

Before implementation, settle the behavior above in the normative specs. Implementation should then
add deterministic injected-runner tests before external worker transport:

1. Block a producer after CAS publication and prove dependent start without a sleep-based ordering
   assertion; assert no producer cache entry, progress, materialization, or dynamic expansion yet.
2. Check final digest reconciliation, non-early output collection, per-input readiness, extra-dep/test
   final barriers, shared-event same-key dedup, and ordinary cache hits.
3. Exercise the failure matrix above, including worker loss immediately before and after visibility,
   cancellation/upload races, remote retrieval, retention, and one-worker fallback.
4. Add regular-file worker/helper and Unison broker integration, then rustc `.rmeta` overlap and
   critical-path measurements. Preserve current workers/backends when early publication is unused.

Do not claim distributed durability until remote visibility, GC retention, lease/hibernation behavior,
and workerd compatibility or explicit fallback are implemented and tested.
