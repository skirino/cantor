# Definition loading and the `unison-objects/` store

Corresponding spec: [definition loading](../../spec/distribution/definition-loading.md). Findings: [spike: definition completion](../../development/spikes/definition-completion.md).

Implementation: `packages/cantor-internal/51_uo.u`, tests `test/unit/78_uo_tests.u`.

## What needs filling in

Nothing for data. A serialized Unison data value has no dependencies, and loads in a process that lacks its types. What a process can lack is the **code** that a value refers to (a value that contains a function). Ordinary Action objects are data and are read by the worker's own code. Function Action values carry code; their isolated loader child fills in that code before the isolated runner child applies the function.

## The store

`unison-objects/<hex[0:2]>/<hex>` uses the same layout, local directory, and remote store as `cas/` (`cantor.internal.uo.put` / `get`: local first, then the bucket, create-only, an optional read-through copy). Readers accept two object forms:

- **Legacy v1 envelope**, under the digest of `text "cantor-unison-object-v1"`, `bytes tag`, `bytes value` (the value serialized with `Value.serialize_v4`). Missing definitions are fetched separately under `SHA256("code:" ++ link text)`. Existing v1 objects remain readable; new Function Actions are not published in this form.
- **V2 closure pack**, one self-contained object under the SHA-256 digest of its complete encoding: `text "cantor-unison-object-v2"`, `bytes tag`, `bytes value`, then a canonical list of `(definitionRef, codeDigest, serializedCode)`. `definitionRef` is `SHA256("code:" ++ link text)`, `codeDigest` is the SHA-256 of `Code.serialize 4` bytes, and entries have strictly increasing `definitionRef` hex order. Both inner digests are exactly 32 bytes.

The v2 reader verifies the requested outer digest, magic and expected tag, canonical entry order, each inner code digest, complete decoding, and absence of trailing bytes. It resolves missing links from the in-memory table, including recursive `Code.dependencies`, and checks that nothing is absent before `Code.cache_`. No per-definition object request or v1 fallback is made for a v2 pack.

## Publishing and loading

- `cantor.internal.uo.publishClosure store tag x` serializes `x`, collects its complete code closure (`cantor.internal.uo.closure`, through `Code.lookup` and `Code.dependencies`), canonically encodes one pack, and creates it if absent. The pack itself is the durable completion record. `cantor.internal.uo.publish` retains the legacy v1 writer for generic values and compatibility fixtures.
- `cantor.internal.uo.load store tag digest` fetches one object and verifies its outer content digest before loading the value. V1 loading can gather separately stored definitions; v2 loading uses only the pack. A wrong tag fails because `Value.load` does not check types and a wrong type can crash or misread.
- A pure BUILD declaration precomputes only the v1-style **declaration ID** of its function value. It cannot predict the v2 pack digest without an effectful closure walk. `cantor.internal.fn.publishAction` maps that internal ID to the published pack digest and puts the latter in executable argv; query display labels the former as a declaration rather than an executable object reference.
- The isolated Function Action loader obtains exactly one v2 object without writing to its source store, installs and validates the closure, and copies the verified bytes unchanged into its Action-local store. The sealed runner reads only that packed object. Legacy v1 Function Actions still require their separately stored definitions and are not mixed with v2 publication during an upgrade.
- The frontend bundle of `BUILD.u` remains an independent self-contained format. The plan cache must not refer to other stores ([logical stores](../../spec/storage/logical-stores.md)).

## Trust

`Code.cache_` installs whatever it is given under a link. The outer and inner digests detect modification of an existing object reference, but `definitionRef` does not prove that arbitrary serialized code implements a particular link. Write access to the store must therefore be authorised; how is an open question of the spec. Function Action code runs only in the two isolated children required by the Action semantics; publication or digest validation never makes repository code trusted for in-worker execution.

## Resident worker caches

The [retained local pool design](../planning/resident-engine.md#capacity-worker-caches-and-revalidation)
may keep process-local definition/JIT entries keyed by object/definition and runtime compatibility. They
are optional warm copies only. Every cold worker still obtains the same verified values through these
ordinary stores and closure formats; dropping local state never deletes canonical objects or changes an
Action key. Runtime-record quarantine likewise never deletes these stores. A replacement engine is admitted
only under the resident single-owner retirement/death-proof rule and reconstructs fresh workers/caches; a
stalled incumbent's workers are neither adopted nor duplicated.

## Not done

- No garbage collection of the store: its roots are not defined ([retention and GC](../../spec/storage/retention-and-gc.md)).
- Large packs are held in memory like the existing whole-object transport, and are **not chunked** (decided with the measurement below, cantor-gzjs): even a closure that reaches the whole of cantor is about 1 MB, and what grows with it is the time to decode the code, which chunking would not change.

  Measured on 2026-12-28 with `tools/spikes/fn_action.sh` (macOS arm64, self-built UCM, local store, load average 8 to 20). "Run" is a fresh `cantor-worker` that loads the pack and applies the function, starting the process included.

  | Function | Pack | Publish (UCM, its start included) | Run | Peak RSS of the run |
  | --- | --- | --- | --- | --- |
  | small (`spike.upper`) | 19 KB | 16 to 19 s | 0.13 to 0.34 s | 163 MiB |
  | names the build tool, broker and worker (`spike.large`) | 1.0 MB | 14 to 19 s | 5.4 to 14 s | 328 MiB |

  So a function with a large closure costs seconds in every process that loads it. Not measured: transfer through a remote store (one object of this size), a large captured value (it is part of the pack and held in memory like a [large file](../storage/local-store.md#large-files)).
