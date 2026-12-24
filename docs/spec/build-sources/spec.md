# Build sources, UCM and the execution runtime

## Purpose and scope

This area defines the division of roles among the source layout of build definitions, the frontend that handles Unison source, and the runtime that executes compiled programs.

## Common principles

Parsing / typechecking / compiling Unison source, target discovery from source, and target instantiation are separate processes. UCM is the compiler (source frontend) that compiles Unison build definitions into a code bundle, and it is not needed for executing compiled programs, such as in an execution worker. For details, [UCM and the execution runtime](ucm.md) is the authoritative source.

The definition transport that distributes Action objects (data) and Function Action code to workers is separate from the path that loads source and evaluates build definitions. The former concerns retrieval and caching of serialized values and code; the latter concerns source files, package dependencies and invocation of the frontend.

Both the importing of source and target instantiation are limited to the necessary scope according to [query-driven lazy evaluation](../planning/lazy-evaluation.md). Even if only the evaluation of definitions can be selective, an approach that loads / typechecks all build sources in advance does not satisfy this requirement.

## Child specs

- [UCM and the execution runtime](ucm.md): the scope where UCM is required, execution without UCM, the boundary with the definition transport, and open questions on the frontend adapter.
- [Settings file](settings.md): the two kinds of file (repo settings and user and machine settings), precedence, and loading.
- [Obtaining rule libraries](rule-libraries.md): the policy of obtaining additional user libraries from Unison Share and leaving version pinning and fetching to Unison's mechanisms.
- [Managed Unison dependencies and release closure](managed-dependencies.md): the repository-selected managed closure, launcher acquisition and verification, managed versus internal dependencies, and project-local name resolution.
- [Source layout and discovery resolution](source-layout.md): per-package `BUILD.u`, the centralized approach, and resolution from a label to source / a discovery recipe.

This entrypoint does not choose the source layout or the frontend adapter. For each approach and its open questions, the child specs are the authoritative source.
