# Input and output via ArtifactTree

## Purpose and scope

This spec defines Artifact / ArtifactTree, which represent the inputs and outputs of an Action, and the handling of outputs whose file names are not known before execution.

## ArtifactTree

An Artifact is a reference to a file or a group of files that serve as the input or output of an Action. A whole directory can be treated as a single ArtifactTree, so that generators and package extraction whose output file names are not known before execution can be declared without enumerating every individual file path in advance.

It is not a problem in itself that the output content or content digest is unknown before execution. The output path / ArtifactTree, and the expansion point when the graph is expanded using its content, are declared in advance. The procedure for obtaining targets, graph edges, and Providers from the content of generated products follows [dynamic graph expansion](../planning/dynamic-graph.md).

Language-specific source types are not necessarily limited to a static file list either. By giving a meaning such as "treat this ArtifactTree as Python source", hand-written sources, generators, and products of external packages can be used from language rules.

## Canonical tree paths and overlays

A generated ArtifactTree is rooted at `<declaring package>/<declared output path>`, just like any other generated Artifact. Its root is declared before execution even though its contents are not. The root and its declaring target therefore follow [output identity and path validation](../planning/graph-validation.md#output-identity-and-path-validation): it cannot replace an existing repository file or directory, enter a nested package, or conflict by equality or ancestry with another output in its package. New directories leading to the root may be below existing real directories.

When the tree is input to an Action, the sparse sandbox contains the tree at that same canonical root. In the initial model, every input tree root must be disjoint by equality and ancestry from every other declared input path and from every output path declared by that Action. There are no layering, merging, or file-into-tree exceptions, including for repeated references to the same tree. This is an Action-local input restriction; the same tree can be used by other Actions without making their sandboxes identical.

An alias can rebind a complete ArtifactTree at another package-owned generated path without executing a copy Action. It preserves the tree's root digest and remains a single tree Artifact. An aliased tree is subject to the same input-separation rule and may not be overlaid with the original tree or any other input or own output in the consuming Action. Tree aliases do not imply support for copying, mounting, or importing another source repository.

Path equality and ancestry for all these checks follow [case and Unicode folding](paths.md), including collisions with the real repository directory hierarchy and implicit parent directories.

## Subpaths of an ArtifactTree

A specific path inside an ArtifactTree (a file or a partial directory) can be referenced as an Artifact.

- A subpath is represented as a pair of the Artifact of the whole tree and a path inside the tree. It can be used both as an Action input and as a reference to an Artifact included in a Provider.
- In an Action sandbox, a subpath appears at the whole tree's canonical root followed by the subpath. A file remains a file; a directory subpath is an ArtifactTree rooted at that combined path and follows the separation rule above. Neither form relocates the content to a caller-chosen path. A different canonical path requires an alias to that subpath Artifact.
- When the Action is executed, only the content of the subpath is resolved to a digest. The [Action key](../caching/action-cache-identity.md) contains the digest of the subpath, not the digest of the whole tree. Even if an unrelated file in the tree changes, the key of an Action that takes the subpath as input does not change.
- At the time the subpath is referenced, its existence may not be verifiable (the Action that creates the tree has not completed, or the content of the tree is not known in advance). If the referenced path does not exist after the tree is frozen, the Action that takes that subpath as input fails and is not cached.
- A reference to a subpath has an execution-time dependency on the Action that generates the whole tree. This is the same as when the whole tree is the input.

## Reading conventions for sources and Artifacts

[Target discovery](../planning/target-discovery.md), whose input is source / config, is distinguished from the generated Artifacts of Actions. A generated Artifact can be passed as an input to a subsequent Action. Its content (the list of generated files, the content of a manifest, the content of a product) can also be used as input to [dynamic graph expansion](../planning/dynamic-graph.md) to build targets and Providers. Content is not fed back into the graph without going through expansion. The difference between referencing metadata and the execution dependency of an Artifact follows [Generic Actions and Providers](../model/provider-and-action.md).

The result of validating and analyzing an ArtifactTree as language-specific source is also reflected in the graph according to the rules of dynamic graph expansion.

## Application examples

An application example for an external Python environment is described in [ArtifactTree of an external Python environment](external-dependencies.md).

## Open questions

The validation conventions for interpreting language-specific source from an ArtifactTree (including import analysis) are undecided. Even when support for concrete source types and validation methods is defined, reflection into the graph follows the invariants of dynamic graph expansion.
