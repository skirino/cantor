# Logical stores and object storage responsibilities

## Purpose and scope

This defines how objects with different purposes and identities are separated on the same object storage foundation, and which process stores them.

## Logical stores

At least the following prefixes / stores are distinguished.

| Logical store | What is stored | Identity / reference |
| --- | --- | --- |
| `cas/` | Immutable bytes such as ordinary files, ArtifactTree manifests, and Action outputs | Content digest, and references from ActionResult and so on |
| `unison-objects/` | Opaque bytes of serialized values and the code they refer to | definition hash, object reference, codec / runtime compatibility |
| `action-cache/` | Mapping from an Action key to an Action Result | Action identity based on a stable canonical ActionSpec |
| `plan-cache/` | Plan-side caches: the [compile cache](../caching/compile-cache.md), the [discovery cache](../caching/discovery-cache.md), the [instantiation cache](../caching/instantiation-cache.md), and the cache of dynamic graph expansion results | The key defined by each cache's spec (source / config, read set, cantor-build version, etc.) |

`plan-cache/` is a separate store from the other three stores. This is because its identity differs (the table above) and its nature also differs.

- **Can be regenerated**: its content is an optimization that can be recomputed from source / config, and even if lost, the result does not change (it only becomes slower). The correctness of reuse is maintained by the key and the read set ([instantiation cache](../caching/instantiation-cache.md)).
- **Does not reference other stores**: entries do not reference objects in `cas/` or `unison-objects/`. Therefore, deleting an entry does not affect the reachability of other stores, and any entry may be deleted at any time.
- **Outside the cache choice**: the read-write / read-only / do not use choice of [cache usage](../caching/cache-usage.md) does not extend to this store.
- **Not shared (initially)**: it is placed in a local store for each user (or build tool). Since the key includes the cantor-build version ([separation of cache responsibilities](../caching/spec.md#plan-side-caches-and-the-cantor-build-version)), even if shared in the future, entries are not mixed up across version differences.

Logical separation does not mean always using separate buckets / separate accounts. On the other hand, being able to place them in the same bucket is not a reason to merge the four identities or retentions into one.

The opaque bytes of `unison-objects/` are used for Unison's higher-level value transport. The long-term Action key has [Action Cache identity](../caching/action-cache-identity.md) as its authoritative source, and is not confused with the serialize format or definition transport. The owner / root / retention of each store is defined in [retention and GC](retention-and-gc.md).

## Default local store

Unless the user chooses a location, the local store is kept in the per-user cache, not in the source tree, and is scoped to a repository: linked worktrees of one repository share it, while independent clones, unrelated repositories and distinct nested repositories do not implicitly share one. Sharing a store does not share sources, settings or outputs between worktrees.

## Storage paths

```text
build tool / worker
  ├─ Artifact / output bytes ───────────→ cas/
  ├─ root values, code closures ─────→ unison-objects/ (written by the build tool only)
  ├─ Plan-side cache entries ────────→ plan-cache/
  └─ Action key / Result mapping ─────────→ action-cache/
         │
         └─ pass references via the protocol ─→ broker / other processes
```

- Workers are made able to fetch the input content and dependent definitions needed for execution, and to store execution outputs / results into the corresponding stores.
- A worker only reads `unison-objects/`: it has no write access to that part of the shared store, because write access amounts to the ability to run code on workers ([definition loading](../distribution/definition-loading.md#requirements-and-constraints)). Nor does it write the shared Action Cache, which the build tool alone writes. This does not restrict a worker's own local caches.
- The build tool side publishes not only the root value but also the dependency closure. It is not assumed that the root alone automatically creates the whole environment.
- The broker handles job state and references, and does not interpret opaque payloads or the whole reference graph.
- The content digest is computed and verified on the client side, and the ETag is not treated as identical to the generic CAS digest.
- The digest, size, codec, and necessary runtime compatibility are associated with the object reference. The necessary information follows [object references](../distribution/object-references.md).

To reduce the cost of uploading / downloading many small files one by one, ArtifactTree manifests, archives, and bulk upload are verified. Bulking is an optimization of content placement and operation count, and does not blur the CAS digest and the verification of individual content. The targets and measurement items have [CAS](cas.md) as their authoritative source.
