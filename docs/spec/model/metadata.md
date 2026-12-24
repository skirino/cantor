# The three stages of metadata

## Purpose and scope

This spec classifies the metadata involved in a build into three stages according to when it is frozen and where it can be used. In particular, it does not confuse information usable for plan construction and graph queries with information obtainable only as the execution result of an Action.

## A. Public information frozen at plan construction time

It is frozen in the course of target instantiation and dependency resolution, and can be referenced when needed as the public information of `Target<P>`.

Conceptual examples:

- The Artifact representing a source
- Public headers
- Import paths
- Declared output paths
- Dependencies

These are declarations and references determined without reading the content of Action execution. The [standard public information](target.md#standard-public-information) interpreted by the engine core (the default output and test information) is also frozen at this stage. How to construct public information is described in [generic Action and Provider](provider-and-action.md).

## B. Information obtained by inspecting and aggregating the graph

This is handled as a **read-only query** after the graph IR needed this time has been frozen.

Conceptual examples:

- Graph-wide dependencies
- Unused targets
- Duplicate outputs
- Cycles
- Statistics

A query does not change the graph or run Actions. Expansion points therefore stay unexpanded, and the output says when a result may be partial ([read-only queries](../planning/graph-validation.md)). Results are not fed back into discovery, expansion, or Providers. A query over the whole repository evaluates that scope; a normal target build never has to.

## C. Information that cannot be known without running an Action

This is obtainable only as the result of running an Action, and is passed to subsequent Actions as an Artifact or an execution result.

Conceptual examples:

- The list of generated files
- The content of manifests
- The content of the products themselves
- Test results

The content of such an Artifact can be the input of [dynamic graph expansion](../planning/dynamic-graph.md), which is the only way it adds targets, edges, or Providers. Content and digests may be unknown before execution, but output paths / ArtifactTrees and expansion points are declared in advance. Exit status, stdout / stderr, and test results are not expansion inputs.

## Boundary with other information

The difference between referencing metadata only for plan construction and adding an Artifact to the command input to make it an execution dependency is defined authoritatively by [generic Action and Provider](provider-and-action.md).
