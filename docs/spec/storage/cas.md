# CAS: content digest and immutable object

## Purpose and scope

This defines the principles of the CAS that refers to ordinary files, ArtifactTree manifests, and Action outputs by content. It distinguishes the content digest from the storage backend's ETag, how to realize content addressing and create-only writes, and verification for many small files.

## Model

```text
file / manifest / output bytes
  ↓ compute content digest on the client side
store the object corresponding to the content in cas/
  ↓
referenced by digest from Artifact / ArtifactTree / ActionResult
  ↓ verify the content after fetching
input of subsequent Actions
```

A CAS object is treated as immutable content. The same content is not arbitrarily mapped to a different digest, and the content that an existing reference points to is not mutably replaced. Input roots and ActionResult hold references to these immutable objects.

## Requirements and constraints

- The content digest is computed on the client side, so that the content can be verified at each boundary of fetching and storing.
- An object reference holds the digest / size needed to verify the content. For common matters such as Codec, see [object references](../distribution/object-references.md).
- The ETag is metadata whose meaning differs by backend / operation, and is not treated as identical to the generic CAS digest.
- A serialized Unison object or an Action key is not confused with the CAS identity of an ordinary file. The logical separation of each store follows [storage overall](spec.md).
- The concrete specification of the digest computation method and canonical representation is not newly fixed, and is not treated as identical to the Action Cache key. The authoritative source for Action Cache identity is [another spec](../caching/action-cache-identity.md).

## create-only / conditional write

If a create-only put is available in the CAS, implementations that suppress conflicts and unnecessary overwrites of objects with the same content can be considered. However, create-only / conditional write is a backend capability, and it is not assumed that all backends have the same API and consistency.

For each backend adopted, support for conditional write in the API actually used is confirmed by a contract test. Implementation details for backends without conditional write, or with a different meaning, are not uniformly defined here.

The design principle of immutable content is distinguished from the implementation means of conditional write. The description does not make the CAS depend on a specific conditional write API for it to hold.

### Readiness of an early output

A declared [early output](../execution/action-semantics.md#early-output-publication) must be published as complete immutable CAS content before it is reported ready. It has an ordinary digest, size, and representation: consumers verify and retrieve it like final Action output content. Readiness is not exposed until the complete representation is retrievable from the configured store by any worker that may execute a dependent Action; accessibility only through the producer's workspace or worker-local cache does not qualify.

The digest is bound once to that declared output for that execution. The early content remains immutable even if the producer later fails or its workspace changes; no replacement or rollback changes the meaning of inputs already resolved from it. A final `ActionResult` referring to that output must confirm exactly the same digest. An early Artifact not referenced by a final result or cache entry is still an actual CAS reference while executions depend on it ([retention](retention-and-gc.md#in-flight-use-of-early-artifacts)). The requirement to make the representation available is independent of whether Action Cache writes are permitted.

See [design: early outputs](../../design/execution/early-outputs.md).

## Many small files and measurement

To reduce the number of object fetches / uploads per small file, ArtifactTree manifests, archives, and bulk upload are verified. The evaluation measures at least the following.

- The number of object operations for input fetching and output storing
- Latency / throughput for groups of small files
- The improvement and additional cost when using a manifest / archive
- The difference between a local disk store and remote object storage

Bulking is an optimization of content placement and operation count, and does not change the content verification of files or the meaning of the ArtifactTree at the interface. At present, no single archive method is made mandatory.

For a large ArtifactTree, its transfer representation must not require memory proportional to the total bytes of that tree. A bounded-size streaming or chunked representation must preserve per-file digest verification and keep remote operation counts proportional to its transfer units rather than to the number of files. Selection of a file or directory subpath retains the identity and availability rules of the original tree. Missing representations may use a compatible per-file fallback, while malformed or corrupt data is an error rather than a cache miss.

Compatibility covers both trees written before bulk transfer and a rollout in which clients and workers are upgraded at different times. Verification must include these representation transitions and measure a real large-toolchain tree, including an incremental change, with entry count, bytes, time, request count, and peak memory recorded.

## Unverified assumptions and open questions

- The concrete implementation boundary responsible for digest computation and verification, and the handling of missing / mismatched objects.
- The detailed capabilities of create-only / conditional write provided by the backends used.
- The unit of applying manifest / archive / bulk processing, and the actual I/O improvement.
- The owner / root of CAS objects and GC are open questions of [retention and GC](retention-and-gc.md).

Related: [local execution](../execution/local-execution.md).
