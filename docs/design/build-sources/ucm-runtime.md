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
- The bundle is cached under the cantor-build version and the content it is compiled from (see [the implementation](#implementation-packagescantor-internal85_frontendu)).
- Measurement (289 definitions, a closure including parts of json and http): the bundle is about 140KB. Loading plus one evaluation takes 0.11 seconds. 1000 evaluations take 0.15 seconds.

## Implementation (`packages/cantor-internal/85_frontend.u`)

Provisional (not final).

- `BUILD.u` defines `targets : cantor.Configuration -> [cantor.TargetSpec]` (under the `Build` ability when it reads the repository), and optionally `expansions`. Rules can write `TargetSpec`s directly or use the [helpers](../language-rules/build-helpers.md).
- UCM compiles `BUILD.u` with a small driver appended at the end (`cantor.frontend.driver`), which writes the bundle to a file. If the type of `targets` is wrong, UCM's typecheck fails (`UCM failed to compile BUILD.u`). The branch compiled in is the repository's [environment](managed-dependencies.md#codebase-layout-and-source-environments).
- **Bundle**: the format marker, type marker, values, and code entries in length-prefixed fields. The **type marker** is the bytes of the serialized link to the type of `TargetSpec`; it is compared with the build tool's before loading, because `Value.load` does not check the type.
- **Cache key**: the content of `BUILD.u` (assembled with its imported `EXPORTS.u`) and the library fingerprint (library sources, cantor version, pins). It covers more than the definition closure; why the closure's hash is not used is in [compile cache notes](../caching/compile-cache-jit.md#measured-cold-start-and-what-was-done-cantor-9ts).
- **Frontend codebase**: the archive carries it and the launcher prepares a writable copy ([packaging](packaging.md)).
- **Mapping between label and package**: label `//a/b:x` is defined in `<root>/a/b/BUILD.u`; `//:x` in `<root>/BUILD.u`. A target whose label names another package than its `BUILD.u` is an error. Outputs are placed in `<root>/cantor-out/<package>/<name>/`. The grammar is in [query resolution](../../spec/planning/query-resolution.md).

## Resident evaluation (not implemented)

The [resident engine design](../planning/resident-engine.md#retained-value-forms-and-identities) retains
compatible loaded bundles/definitions and evaluated values in the build engine, not a resident UCM frontend.
A `RuntimeImageKey` adds runtime, codec, core type and JIT compatibility without replacing the bundle's
compile identity or source/read-set validation. Every discarded image can be reconstructed through the same
bundle/UCM path above. These identities do not authenticate an engine endpoint or permit its replacement:
an unresponsive incarnation retains ownership, and a post-retirement/proven-dead replacement starts with a
new instance and completes fresh mutual authentication rather than receiving the old runtime image.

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
