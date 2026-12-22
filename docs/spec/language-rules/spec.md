# Boundary between language rules and the core

## Purpose and scope

This area separates the responsibilities of the language-independent engine core from those of language-dependent rules / adapters, and defines how two rule implementation methods connect to the common representation. The logical boundary of responsibilities and the physical boundary of whether to use a separate process are treated separately.

## Logical boundary and process boundary

Separating the language-independent core from language-dependent rules is mandatory, but language-dependent processing is not required to be a separate process.

Responsibilities of the language-independent core:

- label / DAG / dependency resolution
- Common representation of Artifacts / Actions
- graph evaluation / cache / scheduling
- Evaluation of [dynamic graph expansion](../planning/dynamic-graph.md), whose input is Action output (the core validates the input and result of an expansion, and the rule supplies the function that creates targets in an expansion)
- Interpretation of standard public information (default outputs, test information) ([standard public information](../model/target.md#standard-public-information))
- object storage / broker protocol
- local / remote execution

Responsibilities of language-dependent rules / adapters:

- Specific types such as `PythonLibraryInfo`
- Meaning and validation of specific attributes
- Analysis of source / import / package metadata
- Rules of target discovery
- Conversion to language-specific Actions
- Construction of standard public information (default outputs, test information)
- Interpretation of compiler output and generated products

The core avoids directly interpreting specific attributes such as `python.library`. For the vocabulary of Target and the common representation, see the [build model](../model/spec.md).

## Caller-owned targets and external Artifacts

A build has one source repository: the repository containing the caller's packages. It does not import external source repositories or expose their trees through additional roots or labels.

A reusable rule library obtained from Unison Share supplies ordinary functions, not a source repository of targets. When the caller invokes such a function, it constructs targets and outputs in the package selected by the caller in the user's repository, normally the package containing the call. The function definition's origin on Share does not relocate its target declarations, sources, or generated paths into a library namespace. Multiple callers can therefore obtain distinct caller-owned targets and output paths from the same pinned library code.

A rule cannot make an Action read an undeclared library checkout or remap an input into an arbitrary per-Action path. Its source inputs resolve within the caller's repository, and every generated output follows the caller-owned `<declaring package>/<declared output path>` rules in [graph validation](../planning/graph-validation.md#output-identity-and-path-validation). Exceptional path rebinding is expressed by graph aliases in the same repository, not by a library-provided filesystem mapping.

When external tools, downloaded data, or dependencies are consumed by ordinary build Actions, they are made explicit Artifacts in a target in the user's repository. Their fetch or production and every consumer dependency are represented in that graph; their origin outside the repository does not introduce a second source tree or exempt them from canonical paths and input isolation. This repository boundary does not prevent [fetching pinned rule code](../build-sources/rule-libraries.md) for plan evaluation or fetching tool/data Artifacts under their existing rules. Tools used for plan-side target discovery retain their [existing acquisition and discovery-cache rules](../planning/target-discovery.md#obtaining-and-execution-environment-of-discovery-tools) and do not become Action-graph inputs merely because discovery used them.

## Connection to the common IR

```text
Unison-based typed rule ──┐
                          ├─→ common TargetSpec / ActionSpec ─→ engine core
external process + JSON ──┘
```

A Unison-based typed rule builds the common representation for the core while keeping typed APIs such as `Target<PythonLibraryInfo>`. In an external process + JSON, a language-dependent adapter decodes and validates the JSON and normalizes it into validated `TargetSpec` / `ActionSpec`.

An external process + JSON needs runtime schema validation and a versioned protocol. This protocol is needed for the boundary of an external plugin and is not required when rules are implemented in Unison alone. Whichever is chosen, the common representation and responsibilities of the core do not change.

## Host and target Actions

The build configuration selects the default target platform of its Actions. A rule may additionally set an Action's platform selector to `host` to pin that Action to the platform and base environment of the machine running the build tool. This supports tools that execute while producing the target, such as compiler plugins, proc-macros, and build scripts. An Action without that explicit selector uses the configuration's target platform.

- Host and target Actions may belong to one dependency graph, and an Action on either platform may consume Artifacts produced on the other.
- The engine resolves the full platform and base-environment identifier separately for each Action. This identifier enters the Action key and is the requirement used for worker dispatch; the build-wide target is not substituted for a host-pinned Action.
- Selecting `host` does not select an arbitrary worker or disable isolation. It requires a worker for the build-tool host platform and base environment, reached through the same broker and execution rules as a target Action.
- Deciding which language-specific units are host or target units is a rule responsibility. The core interprets only the common Action platform selector.

## Small specs

- [Unison-based typed rule](typed-unison-rules.md): the responsibilities of ordinary library functions that return `Target<P>` and of a `Build`-equivalent ability that restricts plan construction.
- [External rule process and versioned JSON](external-rule-process.md): the JSON boundary of external discovery, validation of kind-specific schemas, and normalization to the core.
