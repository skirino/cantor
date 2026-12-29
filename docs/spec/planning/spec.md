# Planning

## Purpose and scope

This area defines everything from evaluating and discovering, from a query, the build definitions and targets needed, to obtaining the graph needed for this build (including dynamic expansion).

The concrete rules for identifying the build source from an external label belong to [build sources](../build-sources/spec.md), and execution after an Action is assigned to a worker belongs to [execution](../execution/spec.md).

## Basic principles

There is no need to materialize in advance a virtual graph obtained by evaluating the whole repository. The graph grows as additions to the frozen part, through lazy evaluation and discovery according to the query and through [dynamic graph expansion](dynamic-graph.md), which takes Action outputs as input. The frozen part is not changed.

```text
Query resolution
  ↓
Load the necessary definitions / target instantiation / discovery
  ↓
Freeze / validate the partial graph
  ↓
Run Actions ⇄ dynamic graph expansion (validate and freeze the additions)
```

Details follow [graph freezing](graph-freezing.md) and [dynamic graph expansion](dynamic-graph.md).

## Division of roles between discovery and dynamic graph expansion

There are two paths for adding targets and edges to the graph. Both are kept, and they are used according to the input.

- **Discovery**: obtains, before running Actions, information determined only by source / config.
- **Dynamic graph expansion**: obtains, after an Action completes, information that depends on the output of that Action.

| | Discovery | Dynamic graph expansion |
| --- | --- | --- |
| Input | source / config (Action outputs are not used) | The content of frozen Artifacts (basically JSON), and source / config |
| When evaluated | Before the Action runs | After the Action that produces the input Artifact completes |
| Form of execution | Plan-side processing. A Unison rule or an external process | Plan-side processing (within the scope of the Build ability). Not an Action |
| Reflected in read-only queries | Yes | No (treated as the pre-expansion graph) |
| Files that can be read | The scope of the source snapshot. What was read is recorded as the read set | Declared Artifacts, and the source snapshot. What was read from the snapshot is recorded as the read set |
| Chaining | The scope of iteration and termination detection are undecided | No (attached only to existing targets) |
| Cache | [discovery cache](../caching/discovery-cache.md) | [instantiation cache](../caching/instantiation-cache.md) |

Rules for choosing:

- Information whose result is determined only by source / config and which should also be visible from queries (dependencies from import analysis, targets from lockfiles, targets from package rules) is obtained by discovery. The graph can be frozen and validated before Actions run.
- Information whose result depends on Action outputs (targets created by a generator, dependencies depending on the content of generated products) is obtained by dynamic graph expansion.
- It is not prevented to obtain information determined only by source / config through an analysis Action and dynamic graph expansion. However, the result is not reflected in read-only queries and is not frozen until the analysis Action completes.
- Discovery does not take Action outputs as input. Processing that uses Action outputs is not treated as discovery.

Details follow [Target discovery](target-discovery.md) and [dynamic graph expansion](dynamic-graph.md).

## Spec list

- [Query resolution](query-resolution.md)
- [Lazy evaluation](lazy-evaluation.md)
- [Resident engine daemon](resident-engine.md)
- [Target discovery](target-discovery.md)
- [Graph freezing](graph-freezing.md)
- [Dynamic graph expansion](dynamic-graph.md)
- [Graph validation and read-only queries](graph-validation.md)
- [Target fingerprints](target-fingerprint.md)
