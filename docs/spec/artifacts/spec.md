# Artifact and ArtifactTree

## Purpose and scope

This area defines the rules for representing sources, generated files, directories, and external environments as the inputs and outputs of the build plan and of Actions.

## Common principles

Artifact / ArtifactTree is a unit of input and output that can be referenced in the build plan even when the content or the names of individual generated files are unknown before execution. A declared Artifact can be passed to subsequent Actions. In addition, the content of a generated Artifact can be used, via [dynamic graph expansion](../planning/dynamic-graph.md), to add targets / graph edges / Providers (see also [classification of metadata](../model/metadata.md)).

Interpretation as language-specific source is kept separate from storing and computing digests of Artifacts. The latter is the responsibility of [storage](../storage/spec.md).

## Child specs

- [Input and output via ArtifactTree](artifact-tree.md): declaring generated products and directories whose file names are not fixed, and the boundary with language-specific source.
- [ArtifactTree of an external Python environment](external-dependencies.md): a concrete example of building an environment from a lockfile and a pinned toolchain.
- [Rules for paths and labels](paths.md): handling of case and Unicode.
- [Source Artifacts and the source snapshot](source-artifacts.md): which source files become Artifacts, and consistency during a build.
- [Action granularity](action-granularity.md): the tradeoff between cache / re-run and remote overhead.
