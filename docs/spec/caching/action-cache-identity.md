# Action Cache identity

## Purpose and scope

This spec defines the stable representation of `ActionSpec` used for the key of the long-term Action Cache, and its separation from Unison object transport and the definition cache. It does not cover where cache objects are stored or GC.

## Model

The authoritative source is [the structure of `ActionSpec`](../execution/action-semantics.md) for the Action Cache and external execution.

The key is built from the command, the inputs (resolved to content digests), the toolchain, the platform, the network access policy, the execution policy, the Action protocol version, and so on. Which items go into the key is decided by the following rule. Input content digests, and therefore the key, become computable when every actual input Artifact is ready. A final output becomes ready on producer success, while a declared early regular-file output can become ready independently before that completion. The key is not computed at graph freezing. For long-term storage, the canonical digest of a stable `ActionSpec` is used, not the opaque object used for Unison's higher-level value transport.

## Items in the key

**Anything that can change the content of the result goes into the key. Anything that only changes how the execution is done does not.**

| In the key | Not in the key |
| --- | --- |
| command argv | timeout |
| inputs (resolved to content digests) | resource requests such as CPU and memory |
| canonical package-qualified output paths, including ArtifactTree roots, and eligibility of regular files for early publication | worker / broker selection, routing |
| environment (variables passed to the Action), cwd | |
| platform (the configuration's target, or the host for a host-pinned Action) and the identifier of the [base environment](../execution/platform.md#base-environment) | |
| network access policy | |
| executor / tool identity, Action protocol version | |
| execution policy (Normal / Deterministic / Chaos and their settings) | |

The key uses the full `<declaring package>/<declared output path>` for each output, not only its package-relative declaration. The input root likewise associates every resolved immutable input digest with its [canonical repository-relative input path](../execution/action-semantics.md#canonical-repository-relative-paths). Otherwise identical Actions in different packages therefore cannot accidentally share an output-path identity.

An alias is a graph binding, not another Action, so it has no separate Action key or Action Cache entry. A consuming Action sees the alias's canonical path and the original Artifact's exact resolved content in its input root; changing the alias path changes the consumer's input identity without creating a copy-Action identity or weakening the dependency on the original producer. The resolved digest itself remains the original Artifact's digest.

- Changing the timeout does not change the key. A result that failed by timeout is [not cached](#results-that-are-cached), so a re-run with a longer timeout never returns an old failure result.
- Even if the resource amounts or the worker the Action is placed on change, the Action guarantees that the result does not change. An Action whose result depends on resource amounts declares that difference as a command or environment and reflects it in the key.
- The platform is also treated as part of the worker requirements, but it goes into the key because it changes the result. For the other worker requirements, whether they go into the key is decided by the rule above. In particular, the selected worker and its maximum advertised capabilities do not enter the key merely because they were used for dispatch; a required ISA or execution environment enters it when the requirement changes the meaning or verification result of the Action ([worker capabilities](../execution/worker-capabilities.md#action-cache-identity)).

### Early outputs

The `ActionSpec` identifies which declared regular-file outputs may become ready before Action completion. Eligible output paths and eligibility semantics are part of the Action's meaning and therefore of its key. An early ready Artifact supplies its digest as an ordinary resolved input to dependent Actions. Dependent input readiness, not upstream Action completion, determines when their Action key can be computed.

Publishing an early Artifact does not publish an `ActionResult` or a producer Action Cache entry. Only the complete final successful result, including all outputs and logs and reconciliation of every early digest, is cached for the producer. There are no partial or producer-success-independent producer entries.

A dependent successful Action Cache entry is keyed by its complete immutable input snapshot. It may remain valid even if an upstream producer subsequently fails: its entry records execution over immutable inputs, not certification of every upstream target outcome. That cached Action success does not bypass the [final target and build-result gates](../execution/scheduling.md#artifact-readiness-action-completion-and-final-outcomes).

See [design: early outputs](../../design/execution/early-outputs.md) for the execution forms.

## Results that are cached

The Action Cache stores only the results of successful Actions. The results of failed Actions (non-zero exit status, timeout, worker-side failure, etc.) are not stored. A failed Action is executed again in the next build.

- Test targets follow the same rule. The results of successful tests are cached, and failed tests are re-run every time.
- There is currently no per-Action cache policy such as "do not cache" or "always re-run". It will be added, including its reflection in the Action key, when it becomes necessary.
- A result that succeeded once for a flaky test is returned from the cache as long as the Action key is the same. Detecting flakiness and retrying are outside the scope of this specification.

## Meaning of an entry

### Definition of a hit

Even if an Action Cache entry is found, it is a cache hit only if **all** the objects it points to can be retrieved: the outputs and the stdout / stderr. This is a condition on what can be retrieved, not on what is fetched: an object, such as a log, may be fetched only when it is needed. If even one object cannot be retrieved (for example, lost to GC or eviction), it is treated as a miss and the Action is run again. This is the same treatment as the Bazel remote cache.

- An entry with an object that cannot be retrieved is not passed to subsequent Actions as a hit.
- An entry that cannot be retrieved may be replaced by the result of the re-run. This is an exception to the first write wins rule in the next item.
- The "case where a pinned result is lost" in [dynamic graph expansion](../planning/dynamic-graph.md) also follows this judgment.

### Results for the same key

An entry for the same Action key is not changed once written (**first write wins**). When different results are about to be published for the same key (a non-deterministic Action, or duplicates run in parallel), the entry published first is kept. The result that arrives later is not adopted as an entry.

- The build system does not detect that results for the same key differ. Making outputs deterministic is the responsibility of the Action author ([hermeticity](../hermeticity/spec.md)).
- Duplicates run in parallel by different clients or builds are not deduplicated ([scheduling](../execution/scheduling.md#abnormal-cases)). First write wins is the rule that keeps the result unique.

## Requirements and constraints

The canonical representation that expresses the meaning of an Action is distinguished from the byte sequence of a serialized Unison object. The distribution cache of code to workers, the worker-local definition cache, and the compatibility information of the runtime / codec must not be confused with the Action Cache key. This is so that changes to Unison's serialize format or runtime do not cause unrelated Action Cache invalidation.

Conversely, differences that affect the meaning of an Action, such as the command, inputs, toolchain, platform, and execution policy, must not be overlooked because of identity at the transport level. A Unison definition hash is useful, but it does not fully replace operational version management such as the broker protocol and runtime / codec compatibility.

Judging runtime / codec conformance and the stability of the Action key are treated as separate responsibilities. The long-term Action key must not be changed unnecessarily for schema evolution of object references or the broker envelope.

## Open questions

The concrete canonical representation of the Action key, the versioning of `ActionSpec`, and compatibility on runtime changes are undecided. Which field changes alter the Action key, and which compatibility information is used only to judge whether execution is possible, must be confirmed by experiments involving actual runtime / codec updates.
