# object references: location of content and transport identity

## Purpose and scope

This defines the requirements for placing the content of opaque Unison objects, Action objects, Artifacts, ActionResult, and so on in object storage and passing their references in the broker protocol. Object identity for internal transport is not confused with the stable Action identity for long-term storage.

## Model

An object reference holds at least the information needed to identify and verify the referent and to judge whether it can be decoded.

```text
ObjectReference
  digest
  size
  codec
  runtime compatibility information (as needed)
```

What the broker interprets is this reference and the control information, not the serialized payload of the referent. Fetching the content and the necessary digest verification are done on the build tool / worker and storage adapter side.

```text
Action object / serialized value / Artifact bytes
  ↓ store in object storage
object reference
  ↓ pass through the broker
worker fetches the content
  ↓ check codec / runtime compatibility
load the code it refers to (if any), deserialize / run
```

## Requirements and constraints

- The digest is used to identify and verify the content, and the size is kept to handle the size of the content.
- The codec holds the identification information needed to decode the serialized bytes. The concrete schema, which is not yet designed, is not fixed.
- For Unison values, compatibility information of the runtime / serialize format is associated with the reference as needed.
- Huge payloads are not embedded in JSON / broker messages by base64 or the like. Direct download from object storage, streaming, and bulk processing are used.
- Passing a reference is not proof that the referent or its dependency closure already exists. Publishing and loading are implemented as separate responsibilities.
- The CAS content digest and the ETag are not treated as identical. The authoritative source for CAS-specific verification is [CAS](../storage/cas.md).

## Separation of transport identity and Action identity

Object references and definition hashes are useful for transporting values / definitions and for the definition cache here. Stable Action identity, on the other hand, is a separate convention for comparing and caching execution content over the long term.

Even if Unison's serialize format, codec, runtime, or distribution method changes, that alone must not cause unrelated Action Cache invalidation. Conversely, having the same stable ActionSpec does not mean that serialized bytes of a different codec / runtime can always be decoded.

```text
Internal opaque transport
  object reference / definition hash / codec / runtime compatibility

Action Cache
  Action identity based on a stable canonical ActionSpec
```

The definition of the Action Cache key has [Action Cache identity](../caching/action-cache-identity.md) as its authoritative source, and no new key structure is defined here.

## Unverified assumptions and open questions

- The concrete reference schema expressing digest, size, codec, and runtime compatibility.
- How to map serialized bytes, definition hashes, and dependency closures on the storage.
- The codecs usable across runtimes and the implementation that judges compatibility.
- The number of object operations for many small files is measured, and the targets and effects of bulking are decided.

Related: [broker protocol](broker-protocol.md), [runtime compatibility](runtime-compatibility.md), [definition loading](definition-loading.md).
