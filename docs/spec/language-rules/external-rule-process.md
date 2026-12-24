# External rule process and versioned JSON

## Purpose and scope

This spec defines a method that uses target discovery by an external process and versioned JSON to connect to the common representation through a language-dependent adapter. It does not bring schemas for individual kinds into the language-independent core, and it distinguishes discovery by an external process from [dynamic graph expansion](../planning/dynamic-graph.md), whose input is the output of build Actions.

## Position of external discovery

External discovery is one implementation method of [target discovery](../planning/target-discovery.md) that returns version-tagged JSON. That spec is the authoritative source for the constraints on input and execution and for the rules on freezing the dependency closure. Expansion using Action output follows the rules of dynamic graph expansion.

This spec defines how values received from external discovery are validated and connected to the common representation.

## Boundary between versioned JSON and kind schemas

In the external JSON, two kinds of version and schema are distinguished.

- `protocol_version` is the version of the protocol that decodes the envelope and the common fields of a target.
- `kind` and `kind_version` identify the language-specific schema that interprets `attributes`.

Because the core-side `TargetSpec` treats dependencies as a common representation for dependency resolution, the adapter validates, resolves, and normalizes the dependency labels in the kind-specific attributes. For concrete JSON examples, see [design: JSON examples of external rules](../../design/language-rules/external-rule-process.md).

## Adapter validation and normalization to the core

A language-dependent adapter, including a JSON decoder / validator, validates the following.

- The protocol version and the common structure of the JSON
- The required attributes corresponding to the kind / kind version and the type of each attribute
- Presence of unknown fields
- Dependency labels and duplicate labels

Only validated content is normalized into the core's `TargetSpec` / `ActionSpec` and passed on; `kind` and `attributes` are not part of them. A kind that exposes an Action platform selector validates it before normalization; the common selector and its host/target semantics follow [Host and target Actions](spec.md#host-and-target-actions). The core does not infer a language-specific `P` from the kind name and does not have validators for individual schemas. For the elements of the common representation, see [Target and its common representation](../model/target.md).

External JSON cannot supply an arbitrary per-Action input destination as an escape hatch from canonical Artifact paths. Its normalized declarations use the same source references, package-owned outputs, and explicit graph aliases as Unison-authored rules. The adapter validates the representation's path structure and alias dependencies, and core [graph validation](../planning/graph-validation.md) still checks package ownership, nested packages, existing repository paths, output uniqueness, folding, and ArtifactTree separation. External adapters cannot bypass those checks by emitting consumer-selected paths or aliases without their original-Artifact dependencies.

A target created from external JSON and a target of a Unison-based typed rule connect to the same common representation in the core. However, it is not always possible to automatically restore a `Target<P>` with an arbitrary type `P` from only the `kind` name obtained at execution time. The validated attributes of external JSON and the guarantee of Unison's typed public information are not treated as identical.

## Providers and dependencies of targets from external JSON

A target returned by external discovery or external JSON can also have a [Provider](../model/provider-and-action.md). This is so that a Unison-based typed rule can depend on an externally derived target and read its public information in a typed way.

- The JSON declares the **type** of the Provider the target exposes. Only known types that typed rules understand (for example `PythonLibraryInfo`) can be declared. How to write type names is decided in the [design](../../design/language-rules/external-rule-process.md).
- The language-dependent adapter validates the JSON content against the declared type and converts it to a typed Provider value. If conversion is not possible, or an unknown type is declared, it is an error.
- The Provider type is determined statically. This is the same as the rules of [dynamic graph expansion](../planning/dynamic-graph.md).
- A target that was converted successfully can be used from other typed rules as a `Target<P>`, the same as a typed rule's target.
- A target that does not declare a Provider can be used only as the engine core's `TargetSpec`. A typed rule cannot read its Provider. Use that merely establishes a dependency relation is not prevented.

## Open questions

- Which functions to give to Unison-based typed rules and to the external JSON adapter, respectively, is undecided. The logical boundary between core and rule is maintained, but making it a separate process is not required.
- Provider type compatibility between independent rule libraries or external adapters, the required conversions, and the error display are undecided and will be confirmed by experiment.
