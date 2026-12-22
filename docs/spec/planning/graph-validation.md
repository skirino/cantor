# Graph validation and read-only queries

## Purpose and scope

This document defines how validation of a frozen graph and queries that use graph information are handled.

Discovery that adds new targets and [dynamic graph expansion](dynamic-graph.md) are each frozen only after their additions pass validation. The checks handled here are not processing that rewrites an already frozen build graph.

## What is validated

The frozen part needed for the Actions about to start, and the parts added by discovery / dynamic expansion, are validated. In an implementation that freezes the whole dependency closure before running, the whole closure is validated. As needed, the following are checked.

- There is no undefined dependency target.
- Each label is occupied by multiple targets without conflict.
- There is no cycle in the dependencies.
- Every declared output satisfies [output identity and path validation](#output-identity-and-path-validation).
- Each Action satisfies the [ArtifactTree input-separation rule](../execution/action-semantics.md#artifacttree-input-separation).
- The common representation has passed the validation of the language-dependent adapter.

Unused targets, cycles, and graph-wide aggregation over the whole repository are handled as explicit whole-scope queries. They are not evaluated implicitly for a normal single target build. Output validation compares only outputs and source paths in the declaring package, not a repository-wide registry of every target. Content addressing does not establish the uniqueness of either target labels or output paths.

## Output identity and path validation

A generated Artifact's path is its identity within the virtual repository tree: `<declaring package>/<declared output path>`. This applies to ordinary Action outputs and pure graph-level [alias Artifacts](../execution/action-semantics.md#canonical-repository-relative-paths). The declaring package is an actual package containing the target declaration in the user's repository; it is not inferred from where the Artifact is consumed.

The declared output path is a non-empty package-relative path. Absolute paths, empty segments, `.` and `..` segments, and paths escaping the repository are invalid. The resulting path:

- remains strictly below its declaring package directory, and neither equals nor enters any nested package directory;
- does not equal any file or directory that actually exists in the repository source snapshot, whether or not that source has been declared as an Action input;
- may be located below an existing real directory in its package, creating new intermediate directories when needed, and may sit beside ordinary source files and other generated files in that directory; and
- differs from every other declared output path in the same package and has no ancestor/descendant relationship with any of them. This includes outputs of the same Action and pure graph aliases, regardless of whether their content could be identical.

There is no reserved generated-output namespace. The prohibition is on claiming an existing file or directory, not on placing outputs inside existing parent directories. Because an output cannot leave its package or enter a nested package, source/output and output/output path validation is package-local. Ordinary source and generated files can share directories without introducing an input/output overlay. A declared output directory or ArtifactTree cannot root itself at an existing real directory; merely placing its prospective children below that directory does not make the root valid. This does not prohibit regular-file outputs or new output directories below existing real parent directories.

All equality, ancestry, and path-uniqueness checks use the [case and Unicode folding rules](../artifacts/paths.md). A case- or normalization-only variant is not a way to avoid an output/source or output/output collision, and sibling directory names introduced by outputs must likewise be unambiguous under those rules.

No additional input-path remapping is permitted during this validation. An alias retains its dependency on the original Artifact, owns its new path through its declaring target, and is subject to these same checks as a generated path; it cannot expose an original Artifact at a caller-selected path in an individual Action or bypass ownership by naming another package.

## Read-only queries

Inspection and aggregation after the graph is frozen are, in principle, read-only.

Examples:

- Showing dependencies
- Graph-wide statistics
- Checking for duplicate outputs
- Detecting cycles
- Checking for unused targets

These queries do not add new Actions to the graph and do not recompute Providers. They also do not run build Actions. However, [obtaining](target-discovery.md#obtaining-and-execution-environment-of-discovery-tools) the tools needed for discovery does not change the graph, so it may be done. To widen the scope, the sources / definitions / discovery of that scope are explicitly evaluated to obtain a separate graph.

### Dynamic expansion and queries

A read-only query does not run Actions. Therefore it does not run the generator Actions of [dynamic graph expansion](dynamic-graph.md) either, and does not evaluate expansions.

- A target that has an expansion point is handled in its pre-expansion state. The targets / edges / Providers added by the expansion are not included in the query result.
- When the result may be partial because expansions are unevaluated, the query output states this explicitly. For example, it shows which targets have unexpanded expansion points. A result that shows the absence of something, such as cycles or unused targets, concerns the pre-expansion graph.
- Whether to reflect an expansion that is already frozen (its result is available) in the query is decided by the design. Even when it is reflected, no generator Action is newly run for the query.

To inspect the graph after expansion, freeze the expansion with a normal build.

## Failure semantics

A normal Action must not be started in a state where validation of the required graph has failed. The error includes the target concerned and, where possible, the package / definition / discovery recipe it was generated from.

How far this query result can be reused when the definition of an unrelated target changes in a later build is an issue for the [instantiation cache](../caching/instantiation-cache.md).
