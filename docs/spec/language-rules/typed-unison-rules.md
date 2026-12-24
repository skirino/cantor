# Unison-based typed rule

## Purpose and scope

This spec defines a method in which a Unison-based language rule is structured as ordinary library functions and handles typed public information. It also states the principle of limiting the operations permitted in plan construction to a `Build`-equivalent ability, and the scope of application of that restriction.

## Ordinary libraries that return `Target<P>`

A typed rule is an ordinary function that builds a `Target<P>` from language-specific inputs. A consumer does not look up a target in the repository by label but directly uses the `Target<P>` value returned by the function. For an example of the shape of the API, see [design: API shape of typed rules](../../design/language-rules/typed-unison-rules.md).

`P`, such as `PythonLibraryInfo`, is an internal representation of the language-dependent rule and is not brought into the core as it is. The rule builds `TargetSpec` / `ActionSpec` for the core. For the responsibilities of `Target<P>` and `TargetSpec`, see [Target and its common representation](../model/target.md).

Both language-specific rules and the processing that attaches a Provider to a generic Action are defined as ordinary library functions, not as special features of the engine. The information usable for building a Provider follows [Generic Actions and Providers](../model/provider-and-action.md).

A function obtained from Share is invoked by, and constructs targets for, the caller in the user's repository. Its caller selects an actual package of that repository for the declarations; the library's Share identity supplies no target labels, source root, generated-output namespace, or alternative repository. The resulting caller-owned targets follow the same [canonical paths and package ownership](spec.md#caller-owned-targets-and-external-artifacts) regardless of which library supplied the function.

## `Build`-equivalent ability that restricts plan construction

Plan construction is restricted to a `Build`-equivalent ability. Its handler handles the reading of source / config. Additions to the graph and memoization are done by the engine, on the values that plan construction returns; the content of Artifacts for dynamic expansion is given to the expansion (the choice between an ability operation and an argument is a [design](../../design/language-rules/dynamic-expansion.md) matter). The handler is held by the build tool. The rule's code is loaded into the build tool's process as a [code bundle](../build-sources/ucm.md#loading-rule-code-code-bundle) and is limited by types to `Build` operations. For the structure of the handler, see the [design](../../design/language-rules/typed-unison-rules.md).

Build definitions and typed rules are required to do the following.

- Declare the necessary targets and dependencies and build the common representation.
- Not expose `IO` or raw subprocesses directly to plan authors.
- Not directly start ordinary build Actions from build definitions or language rules.
- Declare processing that requires external execution as an Action and leave its execution to the engine.
- Reading the JSON content of a frozen Artifact and building targets from it is permitted in plan construction ([dynamic graph expansion](../planning/dynamic-graph.md)). Of Artifacts, only those declared as input of an expansion point can be read; source / config is read within the source snapshot as below, also during an expansion. No operation for reading arbitrary files or storage is exposed.
- The operation of reading source / config (lockfiles, package metadata, and so on) within the scope of the [source snapshot](../artifacts/source-artifacts.md) is included in the operations permitted by `Build`. [Target discovery](../planning/target-discovery.md) by Unison-based rules reads source through this operation.
  - The handler automatically records the files read and their content digests, the directories enumerated and their results, and the paths that did not exist, as the [read set](../planning/target-discovery.md). It does not rely on declarations by the plan author.
  - Directory enumeration is returned sorted in UTF-8 byte order ([glob and directory enumeration](../artifacts/source-artifacts.md#glob-and-directory-enumeration)).
  - Access to files outside the snapshot or to an arbitrary file system is not exposed.
  - Source that was read is an input to plan construction and does not become an input (Artifact) of an Action.
- An external process for target discovery is handled separately from ordinary build Actions.

This does not change the iteration of external discovery or the handling of Action output; it is a constraint for separating pure plan construction from external execution by the engine.

## Difference between in-language restriction and an OS sandbox

The restriction by the `Build` ability is for structuring plan construction within Unison code and is **not an OS security sandbox**. Do not confuse using an ability for designing the exposed scope with protecting a process's filesystem, network, and execution privileges. Runtime hermeticity and the trust boundary of workers are not guaranteed by this ability alone.
