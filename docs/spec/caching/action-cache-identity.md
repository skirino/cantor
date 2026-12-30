# Action Cache identity

## Purpose and scope

This spec defines the stable representation of `ActionSpec` used for the key of the long-term Action Cache, and its separation from Unison object transport and the definition cache. It does not cover where cache objects are stored or GC.

## Model

The authoritative source is [the structure of `ActionSpec`](../execution/action-semantics.md) for the Action Cache and external execution.

The key is built from what defines the Action, such as the command, inputs (as content digests), toolchain, platform, network policy, execution policy, and Action protocol version; the rule below decides what goes in. It can be computed only when every input Artifact is ready ([early outputs](#early-outputs) can be ready before their producer finishes), so it is not computed at graph freezing. It is the digest of a stable canonical `ActionSpec`, not of the Unison object used for transport.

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
- The platform is a worker requirement that also changes the result, so it is in the key. Other worker requirements follow the rule above: which worker ran the Action and what it can do do not enter the key, while a required ISA or execution environment does when it changes the meaning or verification of the result ([worker capabilities](../execution/worker-capabilities.md#action-cache-identity)).

### Early outputs

Which regular-file outputs may become ready early is part of the Action's meaning, and therefore of its key. An early Artifact is an ordinary input of dependent Actions: their keys can be computed once their inputs are ready, without waiting for the producer to finish.

- The producer is cached only with its complete successful result (all outputs, logs, and early digests confirmed). There are no partial entries.
- A dependent's cache entry records execution over immutable inputs, so it stays valid even if the producer later fails. A hit still does not bypass the [final target and build-result gates](../execution/scheduling.md#artifact-readiness-action-completion-and-final-outcomes).

See [design: early outputs](../../design/execution/early-outputs.md).

### Sub-Actions

A [sub-Action](../execution/action-semantics.md#sub-actions) has an ordinary Action key and an ordinary entry: the same Action asked for by another outer Action, or in another build, is a hit.

- Its inputs and outputs are identified by their paths in the sandbox, not by a declaring package.
- Where the request uses a placeholder for the repository root or the temporary area, the key holds the placeholder, not the path of one attempt.
- As for every Action, only cantor stores the result. The outer Action and its command cannot write the entry.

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
