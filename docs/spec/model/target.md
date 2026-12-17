# Target and its common representation

## Purpose and scope

This spec defines the relationship between `Target<P>`, handled by typed rules, and `TargetSpec`, handled by the engine core. It also clarifies what label, attributes, dependencies, and target identity each represent. The meaning of attributes of individual languages and the execution method of Actions are not defined here.

## `Target<P>` of typed rules

In the Unison typed rule layer, a target is handled not just as a label and a set of declaration-time attributes, but as a value `Target<P>` that has a `TargetId` and typed public information `P`. For an example of the shape of the type, see [design: representation of Target](../../design/model/target.md).

`P` represents the meaningful interface that consumers need. For example, it can include an Artifact representing a source, import paths, dependencies, compile / package artifacts, and entry points. Since this is information corresponding to how a target is used, not how it is generated, a target generated from handwritten sources, a generator, or an external package can all provide public information of the same type.

The consumer uses the `Target<P>` value returned by the rule function, instead of searching the repository by label and reading a dictionary of public information. The composition of Providers and attaching them to generic Actions are defined in [generic Action and Provider](provider-and-action.md).

## `TargetSpec` of the core

The common representation the engine core uses for dependency resolution and building the execution plan has label, kind / kind version, attributes, dependencies, declared artifacts, and actions. The responsibility of each element is as follows.

- `label` is the name for specifying a target and resolving dependencies.
- `kind` and `kind version` indicate the kind and version used when the language-dependent adapter interprets and validates attributes.
- `attributes` hold the declared content of the target. The required attributes and types of an individual kind are validated by the language-dependent adapter, not by the core.
- `dependencies` represent explicit dependencies on other targets and are the input for resolving the necessary dependency closure.
- The standard public information (the default output and test information) is public information interpreted by the core ([standard public information](#standard-public-information)).
- `declared artifacts` and `actions` hold the declaration of products and the description of processing associated with the target.

The core does not interpret `P` of `Target<P>` or language-specific attributes such as `python.library`. The typed rule and the external rule adapter normalize into this `TargetSpec` / `ActionSpec`.

## Standard public information

The engine core does not interpret `P`. On the other hand, for language-independent operations such as `build` / `test`, it holds **standard public information** interpreted by the core, separately from `P`. The standard public information is part of `TargetSpec`.

- **Default output**: the output that `build <target>` creates ([default output](../execution/build-results.md)).
- **Test information**: that the target is a test, and the information needed to run the test ([declaring a test](../execution/build-results.md#test-declaration)).

A rule returns both the language-specific `P` and the standard public information. A target without standard public information can also be created. Increasing the kinds of standard public information involves a change to the engine core, so it is added after confirming the need.

## Restricting dependencies (visibility)

Initially there is no restriction on dependencies (a mechanism like Bazel's `visibility` that restricts which packages' targets may depend on a target). Any target can depend on any other target.

So that it can be added later, it is an open question. If added, it is added as validation of target declarations and dependency resolution, and the rules of Action execution and caching are not changed.

## Target identity and dependency resolution

`TargetId` is the name that indicates "which target" in instantiation and dependency resolution, and is identified by the pair of label and configuration. Initially a build is limited to a single configuration (the user's specification, or the default if none), so in effect it is identified by label. The target of build / test is resolved from the label, and `TargetId` is identified by following the declared dependencies. A shared dependency is treated as the same target, and evaluation is done only once in the same build (it can be memoized per `TargetId`).

`TargetId` is not the identity of an evaluation result or of an Action. The identity of an Action (the Action Cache key) follows [identity of the Action Cache](../caching/action-cache-identity.md) and is determined from the content of inputs and the command. A target added by dynamic graph expansion is also identified by label and does not depend on the digest of the input Artifact.

Duplicate labels and undefined dependencies are validated before starting a normal build Action. This spec does not add a new label grammar or package structure. In external JSON, a dependency is expressed as a dependency label, and the adapter validates it and resolves it to a dependency of the common representation.

## Boundary of representations

`Target<P>` and `TargetSpec` play different aspects of the same target, but they cannot necessarily be converted into each other automatically. In particular, a mechanism that restores a `Target<P>` with an arbitrary type `P` from only a `kind` name obtained at execution time is not assumed.

For the JSON representation and validation when adding targets from an external rule, see [external rule process and versioned JSON](../language-rules/external-rule-process.md). For the range of metadata that can be exposed at plan construction time, see [the three stages of metadata](metadata.md).
