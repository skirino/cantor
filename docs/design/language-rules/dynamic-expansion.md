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

## Targets that depend on added ones

A target of a `BUILD.u` may name an added target in its dependencies, or take an output of one as an input. It has to **depend on the anchor too**:

```unison
-- //gen:list is the anchor; its expansion adds //gen:item-one
report = ... [Label "//gen:list", Label "//gen:item-one"] ...
```

- The graph thus says before the evaluation which targets wait for an expansion, and a misspelled label does not build anything it should not.
- The anchor must be a direct dependency. A label that is added by the expansion of another anchor than the ones listed is an error, however the expansion came to be evaluated.
- An alias made with `cantor.dsl.alias` depends only on its original, so it cannot name an added target.

**Provider values** (cantor-zk88). Added targets are `TargetSpec` values and carry none. A target whose definition depends on a value computed from the anchor's output is defined inside the expansion function, where the value is an ordinary Unison value and is type checked. Declared targets depend on it by label or output. It is an added target: it is selected through patterns only and `query` does not show it. A declared target whose definition is filled in later would need a new kind of `TargetSpec`, and is not planned.

## Evaluation

1. The build tool loads `expansions` from the same bundle as `targets` (bundle v2 stores both).
2. The command line selects what is expanded.
   - The expansions of the packages matched by a `build` / `test` pattern are evaluated, and those of the anchors that a target in the closure of the selection waits for (`cantor.internal.expansion.needed`): anchors are built (fail-fast), the functions applied to their outputs, and the results merged into the graph. A clash with an existing label is an error.
   - Patterns are then matched against the extended graph; one that matches nothing is a usage error.
   - A label given as an argument must already be defined, so added targets are selected only through patterns. A declared target that depends on added ones is selected like any other.
3. The closure of the requested labels is computed over the extended graph with the usual validation, and the main build runs (anchors are not reported twice).
   - Before any addition becomes visible, the whole batch is validated against itself and the frozen package index: output and alias paths and forms, subpath kinds, real paths, folded spellings, output ancestry, alias originals, early eligibility, and tree separation over every occurrence.
   - The batch is committed atomically. See [canonical graph and alias design](../artifacts/canonical-paths.md#package-local-validation-without-eager-whole-graph-evaluation).
   - Alias cells forward output readiness, but the expansion still waits for the producer's final success.

## Current limits

- Step 2 above is not yet what the spec requires: a `build` or `test` pattern includes added targets, and a label of an added target given as an argument is a usage error (cantor-tu6p).
- Expansion is one level for declared targets too: an anchor, and what it depends on, cannot depend on an added target.
- Which expansions to evaluate is decided from the declared targets alone. If only an added target leads to a declared one that waits for a further anchor, that dependency is reported as undefined; a pattern that covers both packages builds it.
- The engine's `buildExpanding` functions, used by tests, evaluate all the expansions they are given when a root label is undefined.
- Expansion results are not cached separately; the anchor is cached as an Action, and the function is evaluated again in every build that needs it, reading the sources as they are then.
- Added targets can only depend on packages that are already loaded.
- Read-only `query` does not evaluate expansions, as the spec requires. A dependency that waits for one is not reported as undefined; `show`, `deps`, `rdeps`, `targets` and `validate` note which anchors are unexpanded.
- The `Build` ability has no operation to read Artifacts; the function receives the content of the anchor's output as its argument. A `provider` of a package that is not loaded is obtained by running its external discovery, as in `targets`.
