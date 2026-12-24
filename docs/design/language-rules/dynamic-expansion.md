# Dynamic graph expansion: API shape

Corresponding spec: [Dynamic graph expansion](../../spec/planning/dynamic-graph.md)

Requirement satisfied: add targets from the content of a built Artifact while keeping the invariants of the spec (additive only, deterministic, validated, one level).

## Declaration

A `BUILD.u` may define, next to `targets`, an optional

```unison
expansions : cantor.Configuration -> [cantor.Expansion]
unique type cantor.Expansion = Expansion cantor.Label Text (Text ->{cantor.Build} [cantor.TargetSpec])
--                                       anchor       output path   expand function
```

- `anchor` is a target that exists before any expansion is evaluated; `path` is one of its declared outputs.
- The function receives that output's content (UTF-8 text, at most 100 MB) and returns the targets to add.
  - Otherwise it can only read the repository through the `Build` ability (`readFile`, `listDir`, `provider`, `fail`), so which files it reads may depend on the content. It cannot read other Artifacts, host files, or storage (determinism).
  - The reads are part of the [source snapshot](../build-sources/source-snapshot.md): changing one during the build fails it.
  - A function that reads nothing is a pure function.
- Added targets must be in the package of the anchor. They are `TargetSpec` values, so they cannot carry expansion points (invariant: no chaining). Both `ActionProduction` and `AliasProduction` are permitted; an alias returns no replacement text and cannot rebind an existing output or alias.

## Evaluation

1. The build tool loads `expansions` from the same bundle as `targets` (bundle v2 stores both).
2. The command line selects what is expanded.
   - The expansions of the packages matched by a `build` / `test` pattern are evaluated (`cantor.internal.cli.buildSelected`): anchors are built (fail-fast), the functions applied to their outputs, and the results merged into the graph. A clash with an existing label is an error.
   - Patterns are then matched against the extended graph; one that matches nothing is a usage error.
   - A label given as an argument must already be defined, so added targets are selected only through patterns.
3. The closure of the requested labels is computed over the extended graph with the usual validation, and the main build runs (anchors are not reported twice).
   - Before any addition becomes visible, the whole batch is validated against itself and the frozen package index: output and alias paths and forms, subpath kinds, real paths, folded spellings, output ancestry, alias originals, early eligibility, and tree separation over every occurrence.
   - The batch is committed atomically. See [canonical graph and alias design](../artifacts/canonical-paths.md#package-local-validation-without-eager-whole-graph-evaluation).
   - Alias cells forward output readiness, but the expansion still waits for the producer's final success.

## Current limits

- Step 2 above is not yet what the spec requires: a `build` or `test` pattern includes added targets, and a label of an added target given as an argument is a usage error (cantor-tu6p).
- No statically declared target can depend on an added one. (The engine's `buildExpanding` functions, used by tests, also expand when a root label is undefined; the CLI does not.)
- Expansion results are not cached separately; the anchor is cached as an Action, and the function is evaluated again in every build that needs it, reading the sources as they are then.
- Added targets can only depend on packages that are already loaded.
- Read-only `query` does not evaluate expansions, as the spec requires.
- The `Build` ability has no operation to read Artifacts; the function receives the content of the anchor's output as its argument. A `provider` of a package that is not loaded is obtained by running its external discovery, as in `targets`.
