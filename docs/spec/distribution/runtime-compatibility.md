# runtime compatibility: compile / runtime / Provider types

## Purpose and scope

This distinguishes the compile environment of Unison source from the execution environment of workers that run without UCM, and organizes the compatibility information needed for transporting values / definitions. It also collects here the Provider type compatibility between independent rule libraries and the verification items for runtime performance.

The authoritative source for the details of `BUILD.u`-equivalent lazy loading, the UCM frontend, and the compile cache is [build sources / UCM](../build-sources/ucm.md).

## Separation of compile and runtime

Parse / typecheck / compile of Unison source needs a UCM-equivalent frontend, but running a compiled program does not need UCM (a build definition written in Unison is compiled by UCM into a code bundle, which the build tool loads and evaluates. UCM is not needed for evaluation. See [build sources / UCM](../build-sources/ucm.md)). For the execution form, there are the approach of running `.uc` with `unisonrt` and the approach of using a self-contained bundle. Bundles are currently experimental, so their operation is checked before use.

From this separation, it does not follow that all build sources must be fed into UCM at every query. The requirements for the source frontend and lazy loading are left to [build sources / UCM](../build-sources/ucm.md).

## Compatibility needed for transport

To distribute definitions and serialized values to workers, at least the following are distinguished.

- The runtime version / execution form (`unisonrt`, bundle)
- The serialize format / codec version
- The definition hash, and the range in which it can be fetched, stored, and decoded
- Compatibility when the build tool / worker is updated

A content-addressed definition hash is useful for the identity of definitions, but does not fully replace runtime / codec compatibility, the broker protocol version, authentication, and permissions. The runtime compatibility needed for an object reference is associated with it, while it is kept separate from the long-term Action identity.

The repository-selected [managed release closure](../build-sources/managed-dependencies.md) locks the UCM / runtime, platform-native artifacts, serialization formats, wire protocols, and native protocols separately. A release that retains a compatible source API is not thereby entitled to exchange serialized values or native-protocol messages across these versions. The relevant identity and handshake requirements remain in force when the launcher acquires an artifact or a resident engine, build tool, worker, or native helper is replaced.

Public Unison declaration and function-signature compatibility across managed releases follows [public API compatibility](public-api-compatibility.md). Implementation term hashes are not API signature hashes, and compatible public types do not relax any runtime, codec, wire, native, cache-identity, or authorization boundary.

The [resident engine](../planning/resident-engine.md) uses these compatibility requirements to decide whether it can accept a CLI or reuse retained code. Compatible definitions alone do not establish that runtime state, a protocol, or a local worker can be reused. Any retained runtime or JIT state can be discarded without changing evaluation or Action results.

## Provider type compatibility

Unison bases identity on definition hashes rather than names, so even if different libraries have `Target<P>` or Provider types that look identical in name and shape, they are not necessarily type-compatible by that alone. The language-independent core does not interpret `P`, and it is not assumed that `Target<P>` with an arbitrary `P` can be automatically restored by passing only a type name to the runtime.

Types that must agree between independent rule libraries come from the [shared vocabulary and interface definitions](public-api-compatibility.md#shared-vocabulary-and-coexisting-versions).

## Open questions

- How far components of different versions may interoperate after an update, and how the runtime / codec version is shown to the user.

Related: [definition loading](definition-loading.md), [object references](object-references.md), [build sources / UCM](../build-sources/ucm.md).
