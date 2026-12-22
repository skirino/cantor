# ArtifactTree of an external Python environment

## Purpose and scope

This spec shows the basic form of building an external Python environment as a single ArtifactTree and using it from subsequent Actions. It requires keeping the basic form of treating the whole environment as a single ArtifactTree, and following the rules of dynamic graph expansion when the build graph is expanded from files or manifests in the environment.

## Model

The basic form is an example in which an external Python environment is built in one go from `pyproject.toml + uv.lock + pinned toolchain`.

```text
Environment generation Action
  ↓
PythonEnvironment ArtifactTree
  ↓
Validation / manifest generation Action
  ↓
Input to subsequent build / test Actions
```

`pyproject.toml`, `uv.lock`, and the pinned toolchain are inputs to the environment generation Action, and the whole environment is declared as a `PythonEnvironment ArtifactTree`. The individual file names and contents after retrieval do not need to be determined in advance. This external environment is a caller-owned generated tree at `<declaring package>/<declared output path>`, not an imported external source-repository tree or a per-Action remapped input.

## Requirements and constraints

A build / test that needs the whole environment treats that ArtifactTree as an ordinary Action input. A manifest obtained at execution time can be used as an input to subsequent Actions.

Adding package targets or dependencies from the contents of individual files or manifests after retrieval is done as [dynamic graph expansion](../planning/dynamic-graph.md). Without going through expansion, Providers are not recomputed from the result of the environment generation Action, and targets or dependencies are not added.

This structure is an application example of the Artifact model in which the ArtifactTree and graph edges can be declared in advance even when the output file names are unknown. When expansion is used, the expansion point is also declared in advance.
