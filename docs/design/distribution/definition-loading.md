# Definition loading and the `unison-objects/` store

Corresponding spec: [definition loading](../../spec/distribution/definition-loading.md). Findings: [spike: definition completion](../../development/spikes/definition-completion.md).

Implementation: `src/51_uo.u`, tests `test/78_uo_tests.u`.

## What needs filling in

Nothing for data. A serialized Unison data value has no dependencies, and loads in a process that lacks its types. What a process can lack is the **code** that a value refers to (a value that contains a function). Action objects are data and are read by the worker's own code, so a worker needs no filling in to run an Action; the store and the loader below are for values that carry functions (for example rule values passed between processes) and for what is shared through the remote store later.

## The store

`unison-objects/<hex[0:2]>/<hex>`: the same layout, the same local directory and the same remote store as `cas/` (`cantor.uo.put` / `get`: local first, then the bucket, create-only, a read-through copy). Two kinds of entry:

- **Envelope** (the root of a published value), under the digest of the envelope: `text "cantor-unison-object-v1"`, `bytes tag`, `bytes value` (the value serialized with `Value.serialize_v4`). Verified against its digest when read.
- **Code**, under the digest of `"code:" ++ <the definition's link text>`: the definition serialized with `Code.serialize 4`. The key does not let the reader verify the content; see the trust note below.

## Publishing and loading

- `cantor.uo.publish store tag x`: serialize `x`, collect the closure of the code it depends on (`cantor.uo.closure`, through `Code.lookup` and `Code.dependencies`), put every definition, put the envelope; returns the digest.
- `cantor.uo.load store tag digest`: fetch the envelope, verify digest, magic and **tag** (the loader states the type it expects: `Value.load` does not check types, and a wrong type crashes or misreads), then `Value.load`; on `Left missing`, `cantor.uo.gather` fetches the closure of what is missing (a definition that this process has is not fetched; one that the store lacks is reported by name and count), installs it with a single `Code.cache_` and loads again.
- The frontend bundle of `BUILD.u` stays self-contained (the closure is in the bundle): the plan cache must not refer to other stores ([logical stores](../../spec/storage/logical-stores.md)). It uses `cantor.uo.closure` for the collection.

## Trust

`Code.cache_` installs whatever it is given under a link. The code in `unison-objects/` is therefore as trusted as whoever can write there: write access to the store must be authorised (cantor-06y, with the broker). A worker runs only code that the Action object cannot name; this store is not used for Actions today.

## Not done

- The loader is not used by the worker (no value that carries code reaches a worker today).
- No measurement of large closures, no garbage collection of the store ([retention and GC](../../spec/storage/retention-and-gc.md), cantor-g7u).
