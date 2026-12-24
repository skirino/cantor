# discovery cache

## Purpose and scope

This spec defines the cache inputs for reusing the results of target discovery performed before graph freezing, and the boundary with normal Actions. It does not cover how cache objects themselves are stored.

## Model

The discovery cache is built from the tool digest, arguments, target platform, protocol version, [cantor-build version](spec.md#plan-side-caches-and-the-cantor-build-version), and so on. Source / config are handled by [the read set of discovery](../planning/target-discovery.md), not by a snapshot of the whole repository. The set of targets and dependencies is obtained as the execution result of an external discovery tool, and is used as configuration / discovery processing before graph freezing.

When the same target is referenced from multiple dependencies, memoizing package discovery by target ID / discovery key and so on is also part of the boundary for avoiding duplication of this processing.

## Reuse judgment

A cache entry holds the result of discovery and the read set at that time.

- An entry with the same tool digest, arguments, target platform, protocol version, and cantor-build version is looked up, and its read set is checked against the current snapshot. The result is reused only if all of the content digests of the files read, the results of the directories listed, and the paths that did not exist match. If even one differs, discovery is run again.
- A change to a file not included in the read set does not prevent reuse. A change to an unrelated file or package does not invalidate the discovery cache.
- The re-run result is stored together with the new read set.
- Checking the read set covers only the files necessary for discovery of the requested target, and does not require scanning the whole repository.

## Requirements and constraints

An external discovery tool is not a build Action, but is pinned and follows the same [input isolation](../hermeticity/input-isolation.md). Discovery depends only on inputs other than Action outputs (sources, lockfiles, settings), and which discovery to run is determined by the query and package rules. Using Action outputs is [dynamic graph expansion](../planning/dynamic-graph.md), not discovery.

Targets that discovery adds are frozen and validated before any Action that depends on them starts. Discovery is structured so that duplicate labels, undefined dependencies, cycles, and attribute errors can be found before freezing where possible, and later import analysis does not change the frozen graph. The cache of expansion results is covered by the [instantiation cache](instantiation-cache.md), and freezing by [graph freezing](../planning/graph-freezing.md).

The keys and invalidation of the normal Action Cache and the discovery cache are not shared. A cache based on the Action's command / input root and so on and a cache based on the source / config snapshot and the identity of the discovery tool have different purposes.

The storage location of cache objects is [`plan-cache/`](../storage/logical-stores.md). Placement, GC, and retention policy are outside the scope of this spec ([retention and GC](../storage/retention-and-gc.md)).

## Open questions

The iteration range of dynamic target discovery and how far import analysis is allowed are undecided. However, it is maintained that discovery itself terminates in finite time and does not depend on build Action outputs.
