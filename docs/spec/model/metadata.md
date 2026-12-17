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

A query does not change the graph and does not run Actions. Since it does not run the generator Actions of dynamic expansion either, expansion points are handled as unexpanded, and when the result may be partial this is stated explicitly ([Graph validation and read-only queries](../planning/graph-validation.md)). The results are not fed back into target discovery, dynamic expansion, or Provider construction. When aggregation over the whole repository is requested, the target scope of that query is loaded / evaluated. This does not mean that evaluating the whole repository is made mandatory for a normal target build.

## C. Information that cannot be known without running an Action

This is obtainable only as the result of running an Action, and is passed to subsequent Actions as an Artifact or an execution result.

Conceptual examples:

- The list of generated files
- The content of manifests
- The content of the products themselves
- Test results

Among information of this stage, the content of an Artifact can be an input of [dynamic graph expansion](../planning/dynamic-graph.md) and, through an expansion, can be used to add targets, graph edges, and Providers. Without going through an expansion, these are not used for adding targets, changing graph edges, or recomputing Providers. It is not a problem in itself that the output content and content digest are not known before execution, but the output paths / ArtifactTrees and the dependencies that become expansion points are declared in advance. The exit status, stdout / stderr, and test results are not inputs of expansion.

## Boundary with other information

The difference between referencing metadata only for plan construction and adding an Artifact to the command input to make it an execution dependency is defined authoritatively by [generic Action and Provider](provider-and-action.md).
