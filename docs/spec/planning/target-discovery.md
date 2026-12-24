# Target discovery

## Purpose and scope

This document defines the common contract for discovering new targets from sources and settings, without being limited to statically written target declarations.

The word discovery refers to processing that obtains the necessary group of targets from source / config before Actions run. Expansion that takes the products of Actions as input is distinguished as [dynamic graph expansion](dynamic-graph.md). The division of roles between the two follows [planning](spec.md#division-of-roles-between-discovery-and-dynamic-graph-expansion). The results of discovery are also reflected in read-only queries.

## Permitted inputs

The discovery result must be determinable from information other than the outputs of build Actions (when Action outputs are used, dynamic graph expansion applies).

- The current source tree
- Lockfiles and language-specific package metadata
- Explicit build settings and repo-wide settings
- The target configuration

Which discovery to run must be determinable from the query and the package rules. A search of the whole repository for unknown things that becomes necessary only after evaluating some target is not made a normal path.

Even when source / import analysis is used instead of writing dependencies on each individual target, it can be structured as finite discovery before graph freezing. The scope of the analysis and its termination condition must be made clear.

## Files discovery reads and the read set

Discovery reads files within the scope of the [source snapshot](../artifacts/source-artifacts.md). It may read files not declared in BUILD.u, for example for import analysis. These are inputs to plan construction and do not become inputs (Artifacts) of Actions.

Discovery records what it actually read as a **read set**.

- The files read, and their content digests
- The directories enumerated, and the enumeration results
- The paths whose existence was checked and which did not exist

The read set is kept paired with the discovery result. Discovery does not read outside the snapshot (such as arbitrary files on the host). This follows the convention of [input isolation](../hermeticity/input-isolation.md). How the recording is realized (whether the engine mediates reads or the discovery process reports them) is decided in the [design](../../design/README.md).

## Implementation

Language-dependent discovery processing can be realized in either of the following ways.

```text
Unison rule
  Construct targets from the evaluation of the current source / build definitions

External discovery process
  Read source / config and return a versioned TargetSpec such as JSON
```

Validation of the JSON returned by an external process is defined in [external rule process](../language-rules/external-rule-process.md). The meaning of language-specific target kinds is not brought into the engine core.

With either approach, the graph freezing procedure and execution rules after reaching the core are common. When a Unison rule is chosen, an external JSON protocol is not required.

## Obtaining and execution environment of discovery tools

External discovery tools are obtained under the rules of [obtaining toolchains](../hermeticity/network-fetch.md#obtaining-toolchains) (pinning versions, verifying checksums). They must be obtained before discovery.

- Obtaining a tool does not change the graph and only places the tool in the cache. Therefore it may also be done in a [read-only query](graph-validation.md). What a read-only query does not do is run build Actions.
- The discovery process **runs locally on the same machine as the build tool**. It is not delegated to a remote worker. Discovery reads arbitrary files in the snapshot without declaring the files to be read in advance (recording them as the read set), so unlike an Action it cannot declare inputs and send them.
- The repository snapshot is provided to the execution environment read-only. It follows the same isolation convention as normal Actions.
- The discovery process runs on the platform of the build tool, also when the target platform of the [configuration](../execution/platform.md) differs, and the tool is obtained for the platform it runs on. The target platform is passed to it as an input. No execution environment of the target platform is needed. The result must be determined by the [permitted inputs](#permitted-inputs) and not by the platform that discovery runs on; this is the responsibility of the rule author.
- It is not treated as an Action that enters the graph.

## Execution and the distinction from normal Actions

An external discovery process is also external execution, but it is handled separately from normal build Actions by compilers or generators. However, the [input isolation conventions](../hermeticity/input-isolation.md), such as toolchain pinning, environment allowlists, declaring inputs, and prohibiting network fetches, apply as for normal build Actions.

```text
Confirmation in the initial implementation:

Discovery needed for the query
  ↓
Obtain TargetSpec / dependencies
  ↓
Recursive discovery of missing packages
  ↓
Freeze the necessary dependency closure
  ↓
Run normal Actions
```

The freezing conditions, including future execution per partial graph, follow [graph freezing](graph-freezing.md).

Discovery results can be cached. The cache inputs include the discovery tool digest, arguments, target platform, protocol version, [cantor-build version](../caching/spec.md#plan-side-caches-and-the-cantor-build-version), and so on. The sources / config that were read are checked against the read set above. Details are defined in the [discovery cache](../caching/discovery-cache.md).

## Use of Action outputs

Processing that runs generator / compiler Actions, reads the generated files and manifests, and adds targets / graph edges / Providers is permitted as [dynamic graph expansion](dynamic-graph.md). It is a separate path from discovery and follows the invariants such as addition only, determinism, and validation. It is not a problem that the content digest of an output Artifact is not known before execution.

## Handling failure

When discovery cannot interpret its input, returns an undefined target, or duplicates a label, that result must not be included in the frozen graph. When the necessary dependency closure cannot be determined in the initial implementation, normal Actions are not started. When multiple discoveries return the same label, one is not implicitly chosen by search order. Graph validation also follows [graph validation](graph-validation.md).

## Open questions

- How far import analysis is made the standard path of discovery
- The limit on iteration and termination detection when new targets in turn produce discovery
- The order and duplicate handling of multiple discovery recipes per package
- How to build the local execution environment and how to provide the snapshot (decided by the design; it satisfies the input isolation convention)
