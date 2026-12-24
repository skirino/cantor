# Implementation of UCM and the execution runtime

Corresponding spec: [UCM and the execution runtime](../../spec/build-sources/ucm.md). Requirement satisfied: UCM is used as the compiler, and the code bundle is evaluated in the build tool's process.

Investigation records: [Approach to integrating the UCM frontend](../../development/spikes/ucm-integration.md), [Investigation of Unison capabilities](../../development/spikes/unison-capabilities.md).

Which codebase and branch the frontend compiles in, and what `BUILD.u` can name there, are designed in [managed dependencies](managed-dependencies.md#codebase-layout-and-source-environments).

## Approach

```text
source (BUILD.u, rule library)
  ↓ typecheck in UCM (separate process), serialize the code of the definitions' closure
code bundle (code serialized with Code.serialize 4, and values)
  ↓ the build tool's process loads it with Code.cache_ (no UCM)
evaluate in-process (Provider values are passed along while typed)
```

- UCM runs the program that creates the bundle, using `ucm run.file` or similar (about 3 seconds; only when the source has changed).
- The build tool loads the bundle with `Value.deserialize`, `Code.deserialize`, `Code.cache_`, and `Value.load`.
- The bundle is cached by the hash of the definitions' closure and the UCM version.
- Measurement (289 definitions, a closure including parts of json and http): the bundle is about 140KB. Loading plus one evaluation takes 0.11 seconds. 1000 evaluations take 0.15 seconds.

## Implementation in the first vertical slice (`src/85_frontend.u`)

Provisional (not final).

- `BUILD.u` directly assembles `TargetSpec` values and defines `targets : [cantor.TargetSpec]`. No rule API (such as genrule) is provided. This is because it tends to become an API centered on side effects, and would also carry over the restriction of not touching the world of Providers.
- With UCM, `BUILD.u` and a small driver appended at the end (`cantor.frontend.driver`) are run by `ucm run.file`. The driver writes `targets`, as a bundle, to the specified file. If the type of `targets` is wrong, UCM's typecheck fails with an error (`UCM failed to compile BUILD.u`).
- **Bundle**: the format marker, type marker, values, and code entries are laid out in length-prefixed fields. The **type marker** is the bytes of the serialized link to the type of `TargetSpec`, and is compared with the type marker the build tool holds before loading. If they do not match, the bundle is not loaded (tested).
- The current `BUILD.u` returns only data, so the code entries are empty. The `Code.cache_` path, which is needed when function values are included, is not used yet.
- **Cache key**: made from the content of `BUILD.u` and the library fingerprint (the content of the library sources and the cantor version). It substitutes the source content for the "hash of the definitions' closure" that the spec specifies.
- **Frontend codebase**: the UCM codebase holding cantor's definitions (reusing the development codebase) is passed through an environment variable. How to prepare this codebase in a user's environment (distributing the library sources, or publishing on Share) is undecided.
- **Mapping between label and package**: label `//a/b:x` is defined in `<root>/a/b/BUILD.u` of package `a/b`. `//:x` is `<root>/BUILD.u`. If the package of a target's label differs from the package of the `BUILD.u` that defined it, it is an error. Outputs are placed in `<root>/cantor-out/<package>/<name>/`. The grammar is in [query resolution](../../spec/planning/query-resolution.md).
- For a dependency across packages (`BUILD.u`), the `BUILD.u` of the dependency's package is also loaded in turn.

## Resident evaluation (not implemented)

The [resident engine design](../planning/resident-engine.md#retained-value-forms-and-identities) retains
compatible loaded bundles/definitions and evaluated values in the build engine, not a resident UCM frontend.
A `RuntimeImageKey` adds runtime, codec, core type and JIT compatibility without replacing the bundle's
compile identity or source/read-set validation. Every discarded image can be reconstructed through the same
bundle/UCM path above. These identities do not authenticate an engine endpoint or permit its replacement:
an unresponsive incarnation retains ownership, and a post-retirement/proven-dead replacement starts with a
new instance and completes fresh mutual authentication rather than receiving the old runtime image.

## Type check (undecided)

`Value.load` has the caller declare the type to load, and does not check it at run time (if the type is mistaken, a wrong value is returned). Decide how to include in the bundle a marker of the expected type (the type's hash or version) and compare it before loading.

## Alternative approaches

- **Compile `.uc` and launch it with `unisonrt`**: compiling takes about 1.6 seconds, and startup is about 0.13 seconds per process. Multiple targets need to be evaluated together. A `.uc` works only with the UCM version that compiled it. This is the alternative if a problem is found in D.
- **Launch UCM for each evaluation, or keep reusing `ucm mcp`**: about 1 second, or about 0.6 seconds. Slow.

## Execution form

As the worker's execution form, there are running a `.uc` with `unisonrt`, and a self-contained executable made with `ucm bundle` (about 24MB, startup about 20ms). The bundle is currently considered experimental, so its behavior must be checked before use.

## Open questions

- The granularity of the bundle's entry point (per target, or per package).
- The size of the bundle, and the time and memory of `Code.cache_`, with thousands of definitions.
- The shape of the program that creates the bundle (which UCM command, and which definitions are the entry points).

## References

The reference version at the time of investigation is Unison 2.0.2.

- [`unisonrt` README](https://github.com/unisonweb/unison/blob/release/2.0.2/unison-runtime/unisonrt/README.md)
- [Unison projects](https://www.unison-lang.org/docs/projects/)
- [UCM commands](https://www.unison-lang.org/docs/ucm-commands/)
