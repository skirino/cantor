# Source layout and discovery resolution

## Purpose and scope

This spec defines the requirements for identifying, from a query label, the necessary Unison source or external discovery recipe and associating it with package metadata. Build definitions are placed **per package**, and it makes clear the constraints on lazy loading, including the cold case.

## Model

Each package keeps its build definitions in its own directory (a `BUILD.u`), and the corresponding source is loaded from the package label. For a package that uses discovery by an external process, the discovery recipe is identified from the same location. The names of the files are a matter of [design](../../design/build-sources/ucm-runtime.md).

The loader must manage the correspondence among the source tree, the package metadata and the labels. The Unison definition / hash model is not regarded as an ordinary file import model, and it is not assumed that package dependencies are determined automatically until the source is imported.

## Requirements and constraints

The appropriate `.u` / external discovery recipe must be uniquely identifiable from a package label. In lazy loading of a `BUILD.u` equivalent, the source file and the package dependencies needed for its typecheck are uniquely determined from the query label. If a dependency lies in a different subtree, that package definition is also included in the dependency closure of the requested target.

A configuration that loads / parses / typechecks all build sources in the repository when cold must not be a required path of a normal build. The same applies to a structure in which the root imports all packages, a required input of a global registry that collects all targets, and a repository-wide search from a normal build.

The canonical direction of dependency is the reference from each target definition to the rule libraries and dependencies it needs. Even if the necessary definitions are evaluated selectively, the lazy-load requirement is not met if prior centralized loading covers the whole scope. On the other hand, a query that explicitly targets the whole scope, such as `build //...` or a repository-wide check, requires evaluation of the whole scope.

The input and execution rules and the iteration scope of external discovery based on source / config are defined by [target discovery](../planning/target-discovery.md), which is the authoritative source. When Action output is used for label resolution or for building package metadata, the rules of [dynamic graph expansion](../planning/dynamic-graph.md) apply.

## Open questions

It must be checked whether the cache keys and update scopes of rule libraries, repo-wide settings, and package / discovery definitions satisfy both this layout and lazy loading.
