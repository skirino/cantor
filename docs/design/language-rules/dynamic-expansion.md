# Dynamic graph expansion: API shape

Corresponding spec: [Dynamic graph expansion](../../spec/planning/dynamic-graph.md)

Requirement satisfied: add targets from the content of a built Artifact while keeping the invariants of the spec (additive only, deterministic, validated, one level).

## Declaration

A `BUILD.u` may define, next to `targets`, an optional

```unison
expansions : cantor.Configuration -> [cantor.Expansion]
unique type cantor.Expansion = Expansion cantor.Label Text (Text -> [cantor.TargetSpec])
--                                       anchor       output path   expand function
```

- `anchor` is a target that exists before any expansion is evaluated; `path` is one of its declared outputs.
- The function receives the content of that output (UTF-8 text, at most 100 MB) and returns the targets to add. It is a pure function: it cannot read other files or storage, which keeps the result a function of the input digest (invariant: determinism).
- Added targets must be in the package of the anchor. They are `TargetSpec` values, so they cannot carry expansion points (invariant: no chaining).

## Evaluation

1. The build tool loads `expansions` from the same bundle as `targets` (bundle v2 stores both).
2. If every requested label is already defined, nothing is expanded. Otherwise the anchors of all loaded expansions are built (fail-fast), the functions are applied to the outputs, and the results are merged into the graph. A clash with an existing label is an error.
3. The closure of the requested labels is then computed over the extended graph, which performs the usual validation (undefined dependencies, cycles). The main build runs; anchors are not reported twice.

## Current limits

- Only the requested labels may be defined by an expansion; no statically declared target can depend on an added one.
- Expansion results are not cached separately; the anchor is cached as an Action, and the (cheap) function is re-applied.
- Added targets can only depend on packages that are already loaded.
- Read-only `query` does not evaluate expansions, as the spec requires.
- The `Build` ability has no operation to read Artifacts; the function receives the content as its argument.
