# Cache usage

## Purpose and scope

This defines how to switch how the cache is used for each build run. It is a build-wide setting, not a per-Action cache policy. It does not change the meaning of the Action key ([Action Cache identity](action-cache-identity.md)).

## Options

Per run, or in the [settings file](../build-sources/settings.md), one of the following three can be chosen.

- **Read-write (default)**: reads the cache and writes results.
- **Read-only**: reads the cache but does not write. For example, it is used when developers' machines only read and only CI writes. On platforms with weak isolation (macOS), this avoids writing results that depend on undeclared host state into the shared cache.
- **Do not use**: **does not read and does not write** the cache. All Actions are re-run and the existing cache is not changed. It is used to check reproducibility or when cache pollution is suspected.

The local cache and the remote cache can each be chosen separately. For example, it is possible to specify using only the local cache and not the remote one.

## Target

This choice applies to the **Action Cache** only ("the cache" above means its entries):

- Objects that execution needs, such as outputs passed to later Actions, [materialized](../execution/build-results.md), or published early, are stored in the CAS under every option.
- The discovery, instantiation, and compile caches are not covered; their reuse is guarded by read sets and hashes. An option to disable them is added if it becomes necessary.

## Requirements

- This choice does not affect the Action key. The same Action has the same key regardless of the choice.
- When writing in "read-write", the [first write wins](action-cache-identity.md#meaning-of-an-entry) rule is followed.
- A failure to write an entry to the remote cache does not fail the build: it is reported as a warning. A failure to store the objects a build needs does fail it ([failures of the remote store](../execution/scheduling.md#failures-of-the-remote-object-store)).
- The concrete names and shape are decided in the [design](../../design/README.md).
