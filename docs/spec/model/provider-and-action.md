# Generic Action and Provider

## Purpose and scope

This spec defines the principle of associating typed public information with the products of a generic Action, and of composing language rules and build definitions with ordinary functions. A wrapper dedicated to a specific language is not made a special feature of the core. The lifecycle of Actions and the implementation of executors are not covered.

## Composition with ordinary functions

No constraint is imposed that a generic Action can return only a file list. A generic Action can be given typed public information (a Provider) composed from declared inputs, outputs, static values (and information obtained by dynamic expansion), and the result becomes the public information of `Target<P>`.

Language rules are likewise expressed as ordinary functions, and the consumer directly combines the public information of the returned values. Even when a language-specific wrapper becomes necessary, it is defined as an ordinary library function, not as a special feature of the engine.

For an example of the shape of the API, see [design: API shape of generic Action and Provider](../../design/model/provider-and-action.md).

## Information a Provider can be composed from

A Provider is made from information frozen at plan construction time (declared Artifacts and static values) and the content of Artifacts obtained by [dynamic graph expansion](../planning/dynamic-graph.md). Without going through an expansion, a Provider cannot be determined by reading file contents or the list of generated files obtained after an Action runs. The value of a Provider that needs the result of an expansion is not frozen until the expansion is evaluated.

This allows targets from different generation paths to expose the same `PythonLibraryInfo` and so on. The consumer depends on the exposed interface, not on the generation path. The distinction between information at plan construction time and information at Action execution time follows [the three stages of metadata](metadata.md).

## Difference between referencing metadata and an execution dependency

Referencing the public information of `Target<P>` for plan construction is different from making all Artifacts of that target an Action input. The former alone does not imply an execution-time dependency on all products of the public target. An execution-time dependency on the Action that generates an Artifact arises at the point where that Artifact is actually added to the command input.

Therefore, including a reference to an Artifact in public information is not confused with declaring the processing that uses that Artifact.

## Open questions

- Unison type compatibility, conversion, and error display when passing `Target<P>` / Providers between separate rule libraries are checked by experiment. Even types that look like the same name and shape are not necessarily compatible automatically because of differences in definition hash.
- How far to narrow the exposure scope of a Provider according to the needs of the consumer is undecided.
