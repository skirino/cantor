# storage: logical separation of CAS, Unison objects, and Action Cache

## Purpose and scope

Even when the same object storage foundation is used, objects with different purposes, identities, and reference relationships are logically separated. This defines the relationship between the content that the build tool / worker stores and the references that the broker passes.

## Common principles

`cas/`, `unison-objects/`, `action-cache/`, and `plan-cache/` are distinguished. Logical separation does not mean always using separate buckets / separate accounts, but being able to place them in the same bucket is not a reason to merge the four identities or retentions into one.

The build tool / worker store content in storage, and the broker handles only job state and references. Since the broker does not interpret opaque payloads or the whole reference graph, the owner / root of each store is designed on the storage side.

The identity of Unison object transport and the long-term Action identity are separate. Bulking for many small files is treated as an optimization that reduces the number of operations without changing the identity or content verification of each store.

## Child specs

- [Logical stores and storage responsibilities](logical-stores.md): the purposes and storage paths of `cas/` / `unison-objects/` / `action-cache/` / `plan-cache/`.
- [CAS](cas.md): content digest, immutable content, create-only / conditional write, and bulking of small files.
- [retention and GC](retention-and-gc.md): the owner / root of each store, and GC of definitions, CAS, and caches.

The details of object references and Action keys have [object references](../distribution/object-references.md) and [Action Cache identity](../caching/action-cache-identity.md) as their respective authoritative sources.
