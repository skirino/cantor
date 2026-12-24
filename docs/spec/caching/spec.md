# Separation of cache responsibilities

## Purpose and scope

This area maps each processing step of the build to the purpose of the cache that holds its result. The source frontend, target discovery, target instantiation, Action execution, and distribution of code to workers are not handled with a single cache identity.

## Processing and caches

| Processing | Content | Corresponding cache |
| --- | --- | --- |
| Definition compile | Turns BUILD-equivalent modules and rule libraries into a code bundle the build tool can load | [compile cache](compile-cache.md) |
| target discovery | Discovers the set of targets and dependencies from the necessary source / config | [discovery cache](discovery-cache.md) |
| target instantiation | Computes the specified targets and dependencies to obtain `Target<P>` / `TargetSpec` | [instantiation cache](instantiation-cache.md) |
| Dynamic graph expansion | Adds targets / Providers from the content of generated Artifacts | [instantiation cache](instantiation-cache.md) (the cache of expansion results is also handled in that spec) |
| IR generation | Emits the necessary nodes / edges into the graph IR and freezes | No independent cache is defined here |
| Action execution | Passes the Action IR to the executor and obtains the result | [Action Cache identity](action-cache-identity.md) |
| Definition distribution to workers | Provides Function Action code closures to workers | [definition cache](../distribution/definition-loading.md) |

## Common principles

Each cache key is built from the inputs that its processing depends on, and is not casually made subordinate to the storage format of other caches or to worker-local state. In particular, the distribution cache of code to workers and the identity of the long-term Action Cache must not be confused.

Incremental compile / caching of build definitions and rule libraries is combined with query-driven lazy evaluation. Compiling / linking the whole repository into a single executable is not a precondition for execution, and loading or recompiling unrelated subtrees is not required.

A short-lived CLI and a long-lived evaluator are separated through the [resident engine daemon](../planning/resident-engine.md) for ordinary interactive use. State retained in memory does not replace these cache identities or relax read-set validation. Persistent plan caches and disposable process-local representations are two forms of the same optimization responsibility, not distinct sources of truth. Their performance, including interpreter / JIT behavior, is measured and compared against the non-resident path.

## Plan-side caches and the cantor-build version

The **key of the plan-side caches (compile cache, discovery cache, instantiation cache, including the cache of dynamic graph expansion results) includes the cantor-build version** (including the UCM version; the UCM version is [tied to the cantor-build version](../build-sources/ucm.md#ucm-version)). When the version changes, these caches are not reused. This is because the meaning of evaluation may change with the version. This is a conservative rule, and optimizations that widen the range reusable across version differences will be considered when they become necessary.

The key of the Action Cache does not include the cantor-build version. The Action protocol version is used. This is so that raising the build tool version does not discard the Action cache ([Action Cache identity](action-cache-identity.md)).

## Child specs

- [compile cache](compile-cache.md): reuse per module, cache identity, and verification of implementation form and performance.
- [discovery cache](discovery-cache.md): inputs of discovery before graph freezing and the boundary with normal Actions.
- [instantiation cache](instantiation-cache.md): dependency tracking for the results of target instantiation and dynamic graph expansion. The storage location is `plan-cache/` ([logical stores](../storage/logical-stores.md)).
- [Cache usage](cache-usage.md): the per-run choice of read-write / read-only / do not use.
- [Action Cache identity](action-cache-identity.md): normalization of the long-term Action key and its separation from transport.

The child specs are the authoritative source for the concrete inputs, normalization, and invalidation of each cache.
