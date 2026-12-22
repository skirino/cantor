# Graph freezing

## Purpose and scope

This document defines the requirements for freezing, before each Action runs, the graph that the Action needs. Freezing is not necessarily done all at once; additions are made incrementally by [dynamic graph expansion](dynamic-graph.md).

Being frozen does not mean materializing the whole repository at once, nor writing targets only in static declaration files. It means that **the Action and its transitive dependencies are frozen and validated, and are not changed afterwards**.

## Repository graph and build graph

```text
The whole repository
  A virtual graph that can be evaluated and discovered as needed

This build
  The set of partial graphs evaluated, discovered and frozen according to the query
```

The scope to freeze is the dependency closure obtained by following the explicit dependencies from the requested targets and applying the necessary discovery. An explicit query over the whole graph evaluates the whole scope of sources / definitions / discovery. However, since a query does not run Actions, it does not evaluate dynamic expansion ([read-only query](graph-validation.md)). In a build, when there is dynamic expansion, the closure grows through the evaluation of expansions.

One build uses a single configuration. The graph is frozen for that configuration ([choosing the configuration](../execution/platform.md#selecting-the-configuration)).

## Unit of freezing and execution order

A normal Action can start once the Action and its transitive dependencies are frozen and validated.

```text
Evaluation / discovery of the dependency closure needed for the query
  ↓
Freeze / validate the partial graph
  ↓
Run the Actions that are ready
  ↓
(When the input Artifact of an expansion point is frozen)
Evaluate the dynamic expansion → validate the addition → add to the partial graph
  ↓
Run the added Actions ...
```

For a build that does not use dynamic expansion, an implementation may freeze and validate the whole dependency closure before starting any Action. This is an optimization choice, and even when evaluation / discovery outside the frozen part overlaps with Action execution, the following invariants apply. The implementation order and parallelization also follow [execution scheduling](../execution/scheduling.md).

### Ready Artifacts without completing the graph

[Early output publication](../execution/action-semantics.md#early-output-publication) changes when an already declared Artifact can be consumed, not what the graph contains. A frozen input Artifact can become ready while its producing Action is still running; its immutable digest then permits resolution of an actual dependent Action input. That readiness does not change frozen target definitions, dependencies, Providers, or declared outputs.

A dependency that is not an actual Artifact input still requires final success of its prerequisite. Final failure is part of the target outcome even when another Action has consumed the early Artifact. Graph additions and Provider values that depend on generated content follow [dynamic expansion](dynamic-graph.md) and wait for final producer success, not merely early Artifact readiness. See [design: early outputs](../../design/execution/early-outputs.md).

## Information that is frozen

The following information needed for the Action to start and for its dependencies must be available.

- The set of necessary targets and their labels
- The dependency edges between targets
- Providers (if some parts await expansion, that fact)
- The input Artifacts / input roots of the necessary Actions
- The canonical package-qualified declared output paths and ArtifactTree roots
- Every pure graph alias's original Artifact, declaring target, canonical alias path, and dependency on the original
- The ActionSpec including command, environment, platform, and execution policy (inputs are Artifact references and carry no content digest)
- Among the ingredients of the Action key, those determined at plan time, such as the target configuration and toolchain

The content digest of a generated Artifact (and therefore the Action key), the list of generated files, the content of manifests, and test results may be unknown until the generating Action completes. These are information passed to subsequent Actions and are also inputs to expansion.

## Invariants after freezing

For the frozen part, none of the following may be changed or deleted by the normal or abnormal termination of an Action, by its output contents, or by dynamic expansion.

- The definition of a target and the Provider associated with it
- Frozen dependency edges
- The inputs and declared outputs of an Action
- Frozen dependencies between Actions
- Frozen alias bindings, including their package ownership, canonical paths, and original-Artifact dependencies

Only **addition** under the rules of [dynamic graph expansion](dynamic-graph.md) is permitted. Adding and freezing, through discovery derived from source / config, targets unrelated to the frozen part is also permitted.

## Relationship with Providers

A Provider is constructed from declared targets, inputs and outputs, static values, and information obtained by dynamic expansion. Without going through an expansion, Providers and target dependencies must not be recomputed by reading file contents after an Action.

The staged distinction of metadata is defined in [metadata](../model/metadata.md).

## Open questions

- The concrete granularity for freezing and validating a partial graph, and how to start execution early safely for a huge graph
- The boundary for reusing a partially frozen graph as a persistent instantiation cache
