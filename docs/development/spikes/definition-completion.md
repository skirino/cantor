# Spike: definition completion on a fresh worker

Issue: cantor-5yi. UCM release/2.0.2, macOS arm64, 2026-12-18. Experiments in scratch codebases (a producer codebase that defines the types and functions, a consumer codebase that does not).

Question (docs/spec/distribution/definition-loading.md): can a process without UCM and without a value's type definitions deserialize the value by fetching the definitions from object storage?

## What was checked

| Experiment | Result |
| --- | --- |
| A value of plain data (`Wrap [Rect 3 "four", Circle 5] (Some "x")`, of two `unique` types) serialized with `Value.serialize_v4`. `Value.dependencies` of it? | **Empty.** A data value refers to no definitions. |
| The same value loaded in a codebase that has neither type (`Value.load` as some type, then serialized again) | **Loads, and the bytes are identical.** Nothing is missing, nothing needs to be fetched. |
| The value read as another `unique` type of the same shape (`Shape2`) | **Loads and is read by constructor number**: `Rect 3 "four"` became `Rect2 3 "four"`. The type is not checked. |
| The value read as a type with the constructors in another order (different field counts) | **Crashes inside the runtime** (`dataBranch: a value with the wrong number of fields`), not a catchable error. With the same field counts it would misread silently. |
| A function value (`Nat -> Text`, which matches on a data type of its own); the consumer has neither | `Value.dependencies` lists **one term** (the function); `Value.load` returns `Left [that link]`. Its code closure is **5 definitions** (the function, `describe`, `Nat.toText`, `Text.++`, `Nat.<`). The data type itself is not among them. |
| `Code.cache_` with only the function's code, as soon as it is fetched | **Does not install it**: `Code.cache_` installs code together with the definitions it depends on, and returns the ones it could not install. The whole closure has to be fetched first, then installed in one call. |
| The closure fetched definition by definition from a store, then `Code.cache_`, then `Value.load` | **Works**; the function runs (`fmt 3 = "circle 3"`, `fmt 12 = "rect 12 big"`). Covered by `cantor.tests.unisonObjects`, whose fixture was made in a scratch codebase and which has none of those definitions. The same mechanism (the closure shipped inside the bundle) already runs in the real `cantor` binary for `BUILD.u` (`src/85_frontend.u`, e2e). |

## Consequences

1. **Data type definitions are never needed to deserialize.** The spec's "filling in type definitions" is empty for data. What can be missing is **code** (terms), and only for values that contain functions. An Action object is data (the worker has its own interpreter), so a worker reads Action objects without any filling in. `cantor`'s Action objects are not even Unison values: they use a canonical byte codec with explicit versions (`cantor.codec`).
2. **Type identity is not part of a value.** `Value.load` takes the type from the caller, and a wrong type reads wrongly or crashes. A published value needs an explicit **tag** that the loader compares (the frontend bundle already has `targetTypeTag`); `cantor.uo` makes the tag mandatory.
3. **Fetching code needs the closure**, not the single missing link (see the `Code.cache_` row).
4. **Trust**: the code under a key (the digest of the definition's link text) is not verifiable against the link by anything cheap, and `Code.cache_` installs what it is given. Whoever can write `unison-objects/` can make workers run code. Write access to the store must be authorised like the broker (cantor-06y).

## Result

The mechanism exists and works for code, the unison-objects store is defined and implemented (`src/51_uo.u`, design in `docs/design/distribution/definition-loading.md`), and the data-type part of the spec's idea turned out to be unnecessary.

Not checked: the time and size of fetching a large closure (thousands of definitions; the bundle measurements in `ucm-integration.md` suggest about 0.5 KB per definition), compatibility of `Code.serialize 4` across major UCM versions, and the store over the remote (S3) path (the code is the same as for the cas, `cantor.s3`).
