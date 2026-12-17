# Action granularity

## Purpose and scope

This spec defines the criteria a rule author uses when splitting Actions. The scheduler and execution protocol of individual Actions are left to [execution](../execution/spec.md).

## Deciding the split

The rule author chooses how to split Actions. Consider both the overhead of remotely executing many small Actions and the cost of re-running a large Action as a whole. Do not force small, pure computations that complete within the build plan to become remote Actions.

Splitting changes the unit of reuse, cache, and parallel execution, but it also changes the number of object transfers and worker startups, so compare on real workloads.

Adding targets or graph edges according to output content follows the rules of [dynamic graph expansion](../planning/dynamic-graph.md) and is independent of Action granularity. Splitting is an adjustment of the granularity of the executor and the cache. However, splitting an Action that has an output serving as an expansion point changes the time at which the expansion is evaluated.
