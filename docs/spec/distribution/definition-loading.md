# definition loading: synchronizing data type definitions

## Purpose and scope

This defines the model for fetching from object storage and filling in the **data type definitions** needed to deserialize the serialized Unison values (Action objects, etc.) that a worker receives.

What the worker process itself runs is the worker's own code (the bootstrap and the Action execution foundation). The build tool does not distribute terms for the worker process to apply. A Function Action is the explicit exception for isolated child processes: its declared code closure is distributed and run only under [Function Action isolation](../execution/action-semantics.md#function-actions).

## Action objects are data only

An Action object is data representing an [ActionSpec](../execution/action-semantics.md) and contains no functions or code. The information needed to run the Action is all present as data, and its interpretation and execution are handled by the code the worker already has, except for the function of a Function Action, which the Action object names by the digest of its code closure.

Therefore, what the worker fills in to deserialize an Action object is type definitions, not terms. Being able to fill in type definitions does not make it possible to run an Action with a new meaning that the worker cannot interpret. Other than a new function, which is distributed as the code closure of a Function Action, such an Action requires updating the worker's implementation, and is distinguished by the Action protocol version and the executor / tool identity.

## Filling in type definitions

The Unison runtime does not need the type definitions of a data value to deserialize it: a value of plain data refers to no definitions and loads in a process that lacks its types. What can be missing is the **code** (definitions of terms) that a value refers to, which only values that contain functions have. The loader must also be told the type it expects, because the runtime does not check it (a value of another type with the same shape is read as that type, and a different shape fails inside the runtime). The rest of this section describes the filling in in general, for values that have dependencies.

In Unison's official model, the receiving side checks for missing hashes, requests them, synchronizes the dependencies, and caches them. Here, we try a configuration that moves the source of this filling in to the shared object storage.

When the build tool publishes a serialized root value, it publishes the type definitions and dependencies referenced from it in a form that can be fetched by hash. The worker refers to the root, fetches the definition every time it detects the hash of an unknown type, and fills in the dependencies recursively.

Reference: [The big idea: distributed programming and typed durable storage](https://unison-lang.org/docs/the-big-idea).

```text
build tool
  publish serialized root value
  + publish type definitions and dependencies referenced from the root, by hash
                              │
                              ▼
                     unison-objects/

fresh worker
  starts with the bootstrap only
    ↓
  fetches the root object and detects unknown type hashes
    ↓
  fetches type definitions from object storage
    ↓
  fills in their dependency hashes recursively too
    ↓
  deserialize
    ↓
  saves to the worker-local definition cache
```

It is not assumed that the root serialized object alone automatically creates an environment for deserialization. The unit of enumerating, publishing, and caching the dependent types is an implementation matter.

## Handling of the bootstrap and existing caches

The worker's bootstrap consists of the common foundation needed for the common protocol, the broker / storage client, deserialization, filling in type definitions, and process execution, plus the Action execution foundation.

In the PoC, the following two states are distinguished and checked.

- **fresh worker**: a worker without a type definition cache, which can deserialize an Action object containing a data type newly defined on the build tool side.
- **cached worker**: from the second time on, definition transfer decreases and it can be served from the worker-local cache.

It must be confirmed that deserialization also works with the existing cache dropped. The worker-local definition cache is a storage area for speed, and it is not assumed to work when there are definitions not yet published to the shared `unison-objects/`.

## Requirements and constraints

- The worker starts without UCM / codebase and does not implicitly access the build tool's memory.
- The content of definitions is placed in object storage, and the broker only relays references and does not interpret the payload.
- The worker does not run code from the definitions it filled in, except as part of loading a value that carries functions; an Action object carries none.
- Completion of deserializing the root value is not assumed until the types and their dependencies can be filled in recursively.
- The storage protocol and adapter needed for filling in are implemented. There is no existing feature that automatically connects to object storage just by calling `Value.load` and the like.
- The range of dependencies that can be filled in by runtime version, serialize format, and hash is confirmed, and compatibility is handled in [runtime compatibility](runtime-compatibility.md).
- The worker-local definition cache and the identity of the long-term Action Cache are not confused.
- Write access to `unison-objects/` amounts to the ability to run code on workers, and is granted only to those trusted to supply code. A worker only reads it: its access to the shared store is read-only.

## Unverified assumptions and open questions

- How write access to `unison-objects/` is authorised. The runtime installs whatever code it is given.
- Time and size of filling in for large closures.
- Codec compatibility between a cached worker and an updated tool / runtime.
- The number and time of definition transfers, improvement on cache hits, and differences between local / remote.
- The owner / root of objects and GC are open questions of [retention and GC](../storage/retention-and-gc.md).

Related: [distribution overall](spec.md), [object references](object-references.md), [local execution](../execution/local-execution.md).
