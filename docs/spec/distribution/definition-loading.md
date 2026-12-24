# definition loading: supplying the code that a value refers to

## Purpose and scope

This defines what a worker needs, besides its own code, to deserialize and use the values it receives, and how that is supplied from object storage.

What the worker process itself runs is the worker's own code (the bootstrap and the Action execution foundation). The build tool does not distribute terms for the worker process to apply. A Function Action is the explicit exception for isolated child processes: its declared code closure is distributed and run only under [Function Action isolation](../execution/action-semantics.md#function-actions).

## What has to be supplied

Deserializing a data value needs no type definitions, neither in advance nor on demand. What can be missing is code: a value that contains a function refers to term definitions, which must be installed before it is loaded. Action objects contain no functions, so nothing is filled in for them. Only a [Function Action](../execution/action-semantics.md#function-actions) carries code, and its whole closure is published as one object.

The runtime does not check the type of a loaded value, so the loader must know which type it expects. A value of another type with the same shape is read as the expected type, and a value of a different shape fails inside the runtime.

## Action objects are data only

An Action object is data representing an [ActionSpec](../execution/action-semantics.md) and contains no functions or code. The information needed to run the Action is all present as data, and its interpretation and execution are handled by the code the worker already has, except for the function of a Function Action, which the Action object names by the digest of its code closure.

A worker therefore cannot run an Action with a new meaning that it cannot interpret. Other than a new function, which is distributed as the code closure of a Function Action, such an Action requires updating the worker's implementation, and is distinguished by the Action protocol version and the executor / tool identity.

## Publishing and loading a code closure

```text
build tool
  publish the function and its complete code closure as one object
                              │
                              ▼
                     unison-objects/

fresh worker
  starts with the bootstrap only
    ↓
  reads the Action object, which names the closure object by digest
    ↓
  fetches the closure object and verifies its digest
    ↓
  installs the code and deserializes the function in an isolated child process
```

## Handling of the bootstrap and existing caches

The worker's bootstrap consists of the common foundation needed for the common protocol, the broker / storage client, deserialization, installing code, and process execution, plus the Action execution foundation.

The following are checked.

- A **fresh worker**, without any local cache, can run an Action, and a Function Action whose code it does not have.
- A worker may keep a local cache of what it has fetched. It is a storage area for speed: deserialization must also work with the cache dropped, and execution must not depend on code that is not published to the shared `unison-objects/`.

## Requirements and constraints

- The worker starts without UCM / codebase and does not implicitly access the build tool's memory.
- Code closures are placed in object storage, and the broker only relays references and does not interpret the payload.
- The worker process does not run the code it fetched. The code closure of a Function Action is loaded and run only in its child processes.
- A closure that is missing from object storage, or does not contain every definition it refers to, is an error.
- The compatibility of code closures across runtime versions and serialize formats is confirmed, and is handled in [runtime compatibility](runtime-compatibility.md).
- The worker-local definition cache and the identity of the long-term Action Cache are not confused.
- Write access to `unison-objects/` amounts to the ability to run code on workers, and is granted only to those trusted to supply code. A worker only reads it: its access to the shared store is read-only.

## Unverified assumptions and open questions

- How write access to `unison-objects/` is authorised. The runtime installs whatever code it is given.
- Time and size of loading for large closures.
- Codec compatibility between a cached worker and an updated tool / runtime.
- The owner / root of objects and GC are open questions of [retention and GC](../storage/retention-and-gc.md).

Related: [distribution overall](spec.md), [object references](object-references.md), [local execution](../execution/local-execution.md).
