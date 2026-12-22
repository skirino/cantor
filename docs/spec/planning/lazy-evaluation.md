# Lazy evaluation

## Purpose and scope

This document defines the requirements for making the initialization cost of build / test proportional to the dependency closure of the requested targets and the settings and rule libraries they need, rather than to the whole repository.

Lazy evaluation means deferring the work that is needed; it does not mean running all unrelated work in some special order.

## Principle of evaluation cost

Conceptually, the aim is the following shape.

```text
Cost(build target)
  = the necessary processing of repo-wide settings
  + the necessary package discovery
  + compiling the uncached modules in the dependency closure
  + the necessary target instantiation in the dependency closure
  + running the necessary Actions
```

The following shape must not be the normal build condition.

```text
Cost(build target)
  = compiling / linking / evaluating every BUILD in the repository
  + running the necessary Actions
```

Because of the cost of caching and process startup, this is not a strict equation of wall-clock time. It expresses the scope of the necessary work.

## Selective instantiation of targets

The central API must not be one that strictly builds the list of all targets, including unrelated ones, and selects at the end. A structure that generates and collects all targets before evaluating cannot satisfy this requirement, so the central API is query-driven target instantiation.

Unison is strictly evaluated by default and defers with explicit thunks. Therefore, the path that evaluates a target function / definition only when needed and stores the result must be made explicit. Lazy evaluation of the whole language is not assumed.

A distinction is made between the target itself and how far other targets in the same package are parsed / typechecked / evaluated. For build definitions written in Unison, the granularity of source file loading and the granularity of definition evaluation are not the same.

## Memoization

The instantiation of the same target ID is not repeated within the same build / configuration. Even when the same target is referenced from multiple dependencies, the logical instantiation happens once.

Discovery is also memoized, with the target package and the discovery key etc. as the unit. When multiple query targets need the same discovery result, the same process is not simply repeated. However, the design does not share a persistent cache by target ID alone. The inputs of the long-lived cache are defined in the [instantiation cache](../caching/instantiation-cache.md).

## Reuse across invocations

Interactive local use normally runs the query through a [resident engine daemon](resident-engine.md), rather than treating a short-lived CLI and a retained evaluator as mutually exclusive execution models. The engine can carry compiled definitions, loaded code, evaluation results, partial graphs, and their dependency indexes over to a later query. The user need not manage the engine separately.

Reusing those entries does not replace the memoization or cache identity for the current invocation. Every build or query has its own source snapshot and configuration, and a retained value is used only when its definitions, discovery dependencies, configuration, and read set match that invocation. An unused entry does not justify eager registration or evaluation of unrelated targets.

A selectable non-resident path remains available for CI, diagnosis, recovery, and performance measurements. The loss or bypass of the resident engine cannot alter the expected graph or build results. Watch-based maintenance and the lifecycle of retained local execution state follow the resident-engine spec.

## Limitations

- A global registry that collects all targets is not a required input.
- A normal build does not perform free search of the whole repository.
- No macro is provided that can read the results of other targets in the middle of evaluation without limit.
- The design does not rely on a structure in which every change to repo-wide settings causes unconditional recompilation of all packages.
- Compiling / linking a single huge build executable each time is not a precondition of execution.

## Open questions

- The granularity of the starting point of a code bundle (per target or per package) ([UCM](../build-sources/ucm.md))
- The cache keys and update scope of repo-wide settings, rule libraries, and package definitions
