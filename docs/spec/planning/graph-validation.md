# Graph validation and read-only queries

## Purpose and scope

This document defines how validation of a frozen graph and queries that use graph information are handled.

Discovery that adds new targets and [dynamic graph expansion](dynamic-graph.md) are each frozen only after their additions pass validation. The checks handled here are not processing that rewrites an already frozen build graph.

## What is validated

The frozen part needed for the Actions about to start, and the parts added by discovery / dynamic expansion, are validated. In an implementation that freezes the whole dependency closure before running, the whole closure is validated. As needed, the following are checked.

- There is no undefined dependency target.
- Each label is occupied by multiple targets without conflict.
- There is no cycle in the dependencies.
- No multiple Actions declare conflicting outputs (including the case of placing different Artifacts at the same path; [paths inside the sandbox](../execution/action-semantics.md#input-and-output-paths-inside-the-sandbox)).
- The common representation has passed the validation of the language-dependent adapter.

Unused targets, cycles, and graph-wide aggregation over the whole repository are handled as explicit whole-scope queries. They are not evaluated implicitly for a normal single target build.

To manage output conflicts without enumerating all targets every time, output namespaces derived from labels / packages and content-addressed artifacts are used. However, the property of content addressing alone is not regarded as guaranteeing the uniqueness of target labels.

## Read-only queries

Inspection and aggregation after the graph is frozen are, in principle, read-only.

Examples:

- Showing dependencies
- Graph-wide statistics
- Checking for duplicate outputs
- Detecting cycles
- Checking for unused targets

These queries do not add new Actions to the graph and do not recompute Providers. They also do not run build Actions. However, [obtaining](target-discovery.md#obtaining-and-execution-environment-of-discovery-tools) the tools needed for discovery does not change the graph, so it may be done. To widen the scope, the sources / definitions / discovery of that scope are explicitly evaluated to obtain a separate graph.

### Dynamic expansion and queries

A read-only query does not run Actions. Therefore it does not run the generator Actions of [dynamic graph expansion](dynamic-graph.md) either, and does not evaluate expansions.

- A target that has an expansion point is handled in its pre-expansion state. The targets / edges / Providers added by the expansion are not included in the query result.
- When the result may be partial because expansions are unevaluated, the query output states this explicitly. For example, it shows which targets have unexpanded expansion points. A result that shows the absence of something, such as cycles or unused targets, concerns the pre-expansion graph.
- Whether to reflect an expansion that is already frozen (its result is available) in the query is decided by the design. Even when it is reflected, no generator Action is newly run for the query.

To inspect the graph after expansion, freeze the expansion with a normal build.

## Failure semantics

A normal Action must not be started in a state where validation of the required graph has failed. The error includes the target concerned and, where possible, the package / definition / discovery recipe it was generated from.

How far this query result can be reused when the definition of an unrelated target changes in a later build is an issue for the [instantiation cache](../caching/instantiation-cache.md).
