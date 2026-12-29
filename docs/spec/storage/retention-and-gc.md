# retention and GC: roots and reference ownership

## Purpose and scope

This organizes the issues of owner / root / reference needed to safely retain and delete the CAS, opaque Unison definitions / values, and the Action Cache. GC policy is undecided, so this defines the targets and constraints, and the concrete deletion rules are a subject of future design.

## Model

```text
valid entries in repo / build / evaluation / Action Cache
  ├─ ArtifactTree / ActionResult ─→ objects in cas/
  ├─ serialized root value ───────→ dependency closure in unison-objects/
  └─ references to ActionResult / stdout / stderr, etc.

the owner of each store manages roots and reference relationships
  since the broker does not interpret all payloads,
  reference relationships are not delegated to the broker alone
```

A root is not merely a prefix in a bucket, but a design subject: from which valid management information are live objects traced. The owner is designed as the responsibility for the consistency of that management information and references, and for retention. At present, the assignment of an owner to a specific process / repository / build is not fixed.

## Issues per store

### `cas/`

- References from input sources, ArtifactTree, ActionResult, stdout / stderr, and so on are distinguished.
- Both the case where an output is referenced from an Action Cache entry and the case where it is referenced directly from the plan / build side are considered.
- The same content digest is shared by multiple referrers, so it is not assumed that deletion is allowed for the convenience of a single consumer alone.

#### In-flight use of early Artifacts

An accepted early output is referenced directly by a pending or running execution, even when it is not yet referenced by any final `ActionResult` or Action Cache entry. Every such required representation must be protected from reclamation for the whole period in which the producer still needs it for final reconciliation or a pending or running consumer might retrieve it. A producer failure, consumer cancellation, or lost final result does not permit reclamation while another such consumer still needs the object.

After those in-flight references end, early-only objects have no special permanent-retention rule. Their reclamation follows ordinary CAS ownership and GC rules; an already materialized final result and any other legitimate root keep their usual references.

See [design: early outputs](../../design/execution/early-outputs.md).

### `unison-objects/`

- The code closure can be traced from the root value published by the build tool.
- The worker's definition cache is a copy for speed, and does not replace publishing / retention on the shared object storage side.
- Even if serialized values and code are under the same prefix, their owner / retention are not necessarily the same.
- It is a regenerable cache of what the build tool publishes: a build publishes every object it needs again if it is missing. Objects may therefore be removed by elapsed time, without computing reachability, as long as an object that a running build has published stays.

### `action-cache/`

- The mapping from an Action key to an ActionResult, CAS outputs, and so on is included as a target treated as a root.
- Deleting a cache entry is distinguished from deleting the CAS / log / result objects referenced by the entry.
- Stable Action identity, retention period, and sharing scope design are tied to retention, but TTL and so on are not defined in this spec.

### `plan-cache/`

- It is a regenerable optimization and does not reference objects of other stores ([logical stores](logical-stores.md)). An entry may be deleted alone at any time. The whole store may also be removed.
- The retention policy is limited to eviction as a cache, by capacity or elapsed time. Computing reachability (roots, references) is not needed.
- Concrete capacities and periods are decided after measurement.

## Separation of worker-local cache and remote CAS

The worker-local definition cache, the disk cache on a container / host, and the remote CAS are separate layers.

- Eviction of a local cache is not an operation that deletes canonical objects of the shared CAS or `unison-objects/`.
- The loss of ephemeral disk is not confused with the loss of shared objects.
- A configuration is verified in which, even if a worker loses its cache, it fetches the necessary objects again as long as they are published.
- Conversely, execution must not succeed by chance depending on undefined items / objects present only in a local cache.
- At what unit to GC remote workers and the worker-local definition cache is designed separately for each.

## Open questions

- The owner of each store, and who is responsible for its roots and reference relationships.
- Reachability and GC of the CAS and the Action Cache.
- The deletion order of cache entries and referenced objects, protection of references during execution, and consistency after abnormal termination.
- Retention of remote / local caches, the cache unit, and update / eviction policy.

At present, TTL, number of generations, details of mark-and-sweep, survival conditions depending on whether there was a cache hit, and so on are not decided. The retention policy and measurement targets are not decided first, and no assumption is made that any group of objects is automatically kept indefinitely.

Related: [storage logical separation](spec.md), [CAS](cas.md), [definition loading](../distribution/definition-loading.md).
