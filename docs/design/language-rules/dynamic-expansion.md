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
- The function receives the content of that output (UTF-8 text, at most 100 MB) and returns the targets to add. Besides that content it can only read the repository through the `Build` ability (`readFile`, `listDir`, `provider`, `fail`), so which files are read may depend on the content, and it cannot read other Artifacts, host files or storage (invariant: determinism). The reads are part of the [source snapshot](../build-sources/source-snapshot.md): a change to any of them during the build fails it. A function that reads nothing is written as a pure function.
- Added targets must be in the package of the anchor. They are `TargetSpec` values, so they cannot carry expansion points (invariant: no chaining). Both `ActionProduction` and `AliasProduction` are permitted; an alias returns no replacement text and cannot rebind an existing output or alias.

## Evaluation

1. The build tool loads `expansions` from the same bundle as `targets` (bundle v2 stores both).
2. The command line selects what is expanded: the expansions of the packages that a `build` / `test` pattern matched are evaluated (`cantor.internal.cli.buildSelected`). Their anchors are built (fail-fast), the functions are applied to the outputs, and the results are merged into the graph; a clash with an existing label is an error. The patterns are then matched against the extended graph, and a pattern that matches nothing is a usage error. A label given as an argument must already be defined: a target that an expansion adds is selected through patterns only.
3. The closure of the requested labels is then computed over the extended graph, which performs the usual validation (undefined dependencies, cycles). The main build runs; anchors are not reported twice. Before any addition becomes visible, validate all ordinary `OutputDecl` paths/forms, static subpath kinds, and alias output paths/forms in the batch against one another and the frozen package-local trie, including real paths, folded directory spellings, output ancestry, alias original references, regular-file early eligibility, and Action-local tree separation over every occurrence (including repeated trees). Commit the batch atomically; failure does not partially alter the graph. Alias cells then forward ordinary output readiness, but the expansion itself still waits for final producer success rather than early publication. See [canonical graph and alias design](../artifacts/canonical-paths.md#package-local-validation-without-eager-whole-graph-evaluation).

## Current limits

- Step 2 above is not yet what the spec requires: a `build` or `test` pattern includes added targets, and a label of an added target given as an argument is a usage error (cantor-tu6p).
- No statically declared target can depend on an added one. (The engine's `buildExpanding` functions, used by tests, also expand when a root label is undefined; the CLI does not.)
- Expansion results are not cached separately; the anchor is cached as an Action, and the function is evaluated again in every build that needs it, reading the sources as they are then.
- Added targets can only depend on packages that are already loaded.
- Read-only `query` does not evaluate expansions, as the spec requires.
- The `Build` ability has no operation to read Artifacts; the function receives the content of the anchor's output as its argument. A `provider` of a package that is not loaded is obtained by running its external discovery, as in `targets`.
