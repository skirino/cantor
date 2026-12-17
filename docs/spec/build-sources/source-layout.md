# Source layout and discovery resolution

## Purpose and scope

This spec defines the requirements for identifying, from a query label, the necessary Unison source or external discovery recipe and associating it with package metadata. It does not decide between per-package `BUILD.u` and a centralized approach, and it makes clear the constraints on lazy loading, including the cold case.

## Model

There are two candidates under consideration.

In the per-package approach, a `BUILD.u` equivalent is placed in each directory, and the corresponding source is loaded from the package label. For a package that uses discovery by an external process, the discovery recipe is identified from the same resolution location.

In the centralized approach, an arbitrary set of `.u` files is imported into a UCM project in advance, and the target definitions are selectively evaluated based on the correspondence between queries and definitions. This approach is easy to handle in a small PoC, but selection by definition name alone does not narrow the scope of source loading.

In either approach, the loader must manage the correspondence among the source tree, the package metadata and the labels. The Unison definition / hash model is not regarded as an ordinary file import model, and it is not assumed that package dependencies are determined automatically until the source is imported.

## Requirements and constraints

The appropriate `.u` / external discovery recipe must be uniquely identifiable from a package label. In lazy loading of a `BUILD.u` equivalent, the source file and the package dependencies needed for its typecheck are uniquely determined from the query label. If a dependency lies in a different subtree, that package definition is also included in the dependency closure of the requested target.

A configuration that loads / parses / typechecks all build sources in the repository when cold must not be a required path of a normal build. The same applies to a structure in which the root imports all packages, a required input of a global registry that collects all targets, and a repository-wide search from a normal build.

The canonical direction of dependency is the reference from each target definition to the rule libraries and dependencies it needs. Even if the necessary definitions are evaluated selectively, the lazy-load requirement is not met if prior centralized loading covers the whole scope. On the other hand, a query that explicitly targets the whole scope, such as `build //...` or a repository-wide check, requires evaluation of the whole scope.

The input and execution rules and the iteration scope of external discovery based on source / config are defined by [target discovery](../planning/target-discovery.md), which is the authoritative source. When Action output is used for label resolution or for building package metadata, the rules of [dynamic graph expansion](../planning/dynamic-graph.md) apply.

## Open questions

Whether to adopt the `BUILD.u` approach or the centralized approach, or to use both with the query and the definition mapping aligned, is undecided. The concrete correspondence table among package labels, source files, package metadata and discovery recipes has not been determined either.

It must be checked whether the cache keys and update scopes of rule libraries, repo-wide settings, and package / discovery definitions satisfy both the chosen layout and lazy loading.
