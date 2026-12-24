# instantiation cache

## Purpose and scope

This spec covers reuse of the results of target instantiation, which computes `Target<P>` / `TargetSpec` from a target ID and its definition. Separately from the compile cache, discovery cache, and Action Cache, it identifies the inputs that instantiation depends on.

Target instantiation is computation on the plan construction side and is not an Action (external execution). Reusing results is an optimization, and its necessity is judged after PoC measurements. The storage location is [`plan-cache/`](../storage/logical-stores.md).

## Model

The instantiation cache is built from the target ID, the version of the definition, the configuration, the discovery results depended on, the [cantor-build version](spec.md#plan-side-caches-and-the-cantor-build-version), and so on. Even when a result is reused, the graph of the necessary dependency closure and the normalized target representation must be the same as in instantiation without the cache.

If the same target is referenced from multiple dependencies, it is memoized by target ID and so on and instantiated only once. Unison is basically strictly evaluated and defers by explicit thunks, so instantiation and memoization on demand are made explicit regardless of whether there is a cache hit.

## Reuse judgment by read set

Target instantiation can read source / config through the `Build` ability ([typed rule](../language-rules/typed-unison-rules.md)). What is read is recorded as a read set, [the same as in discovery](../planning/target-discovery.md).

- The result of instantiation is kept paired with the read set.
- Reuse happens only when the read set (the content digests of the files read, the results of the directories listed, and the paths that did not exist) exactly matches the current snapshot. If even one differs, instantiation is run again.
- A change to a file not included in the read set does not prevent reuse.
- Differences in the rule library or definitions go into the key as the hash of the Unison definition.
- Checking covers only the files necessary for instantiation of the requested target, and does not require scanning the whole repository.

## Requirements and constraints

The cache must not require eager registration of all targets or generation of a list of all targets. Query-driven target instantiation is maintained, and only the targets necessary for the dependency closure of the requested target are instantiated.

The key reflects not only the target definition but also the configuration and discovery dependencies that instantiation refers to. It is necessary not to use an old result as is when a depended-on discovery result changes, but how to track this is not settled.

The result of target instantiation is not handled with the same key as IR generation or the Action Cache. The result of [dynamic graph expansion](../planning/dynamic-graph.md) can be cached keyed by the content digests of the input Artifacts the definition and configuration of the expansion, and the [cantor-build version](spec.md#plan-side-caches-and-the-cantor-build-version). It is kept paired with the read set of the source / config that the expansion read, and is reused under the [same judgment](#reuse-judgment-by-read-set) as instantiation. However, a path that recomputes Providers or targets from Action outputs without going through an expansion is not added as a way to update the cache.

## Open questions

- How to implement dependency tracking and invalidation of the instantiation cache. It must be decided at what granularity changes to definitions, rule libraries, repo-wide settings, configuration, and package / discovery definitions are propagated to results. Since one build uses a single configuration, the configuration is an input of the key, and there is no need to keep partial graphs or dependency expressions per configuration.
