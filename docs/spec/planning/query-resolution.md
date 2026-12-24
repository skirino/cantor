# Query resolution

## Purpose and scope

This document defines the procedure for resolving a query or target pattern into the targets to be evaluated and the packages needed.

It deals with external labels such as `//app:test`. Which `.u` file, Unison definition, or external discovery recipe each label maps to is defined in [source layout](../build-sources/source-layout.md).

## Repository root and labels

- The repository root is the nearest ancestor directory that has the [repo settings](../build-sources/settings.md) file. Commands can be run from any directory inside the root. If the root is not found, it is an error.
- A label that starts with `//` is relative to the root. A label that starts with `:` is relative to the package of the place where the command is run.
- The label grammar is as follows.

```text
label   = "//" package ":" name
package = ""  |  segment ("/" segment)*       "" is the repository root (`//:name`)
segment = starts with an alphanumeric or `_`, continues with alphanumerics, `_`, `.`, `-`. However `cantor-out` is not allowed
name    = starts with an alphanumeric or `_`, continues with alphanumerics, `_`, `.`, `+`, `-`
```

  An empty segment, `.`, `..`, a segment starting with `.`, an empty name, whitespace, and `*` are errors. A relative label starting with `:` is relative to the package where the command is run (`//:name` when run at the root).
- A package is identified by its path relative to the repository root. Packages can be nested (`//a` and `//a/b` are different packages). A nested package does not prevent sources belonging to the outer package. A target in `//a` may consume Artifacts from `//a/b`, but its own declared output path remains within `//a` and cannot enter the nested package `//a/b`.
- The repository root is the only source-repository boundary in a build. `//` never selects a different repository, a Unison Share library, or an external checkout. There is no external-repository label or source-Artifact namespace: source paths and canonical generated paths resolve in this same repository tree. External tools and data enter through [explicit local Artifacts](../language-rules/spec.md#caller-owned-targets-and-external-artifacts), not by adding another source repository to the query.
- A **target pattern** can be written in the arguments of build / test.
  - `//...` is the targets of all packages. `//a/b/...` is the targets of package `a/b` and all packages below it. `//a/b:all` is all targets of package `a/b` (`:all` is the `:all` of the current package).
  - `build` builds all targets matching the pattern. `test` runs only those that have a test. If no target matches the pattern, it is a usage error; where `build` or `test` matches packages that have expansion points, this is judged on the targets after evaluating their expansions.
  - For `build` and `test`, a pattern includes the targets that [dynamic graph expansion](dynamic-graph.md) adds to the matched packages, so their expansions are evaluated. `query` does not evaluate expansions ([read-only queries](graph-validation.md#read-only-queries)).
  - A target added by an expansion can be selected only through a pattern. Giving its label as an argument is a usage error.
  - `all` is a name reserved for patterns and cannot be a target name.
  - A pattern is a query that explicitly targets the whole scope (or a subtree), and may load all the target packages.
- A label that violates the grammar is a usage error, before build / test / query starts.

## Requirements

Normal query resolution must not depend on first building a repository-wide target registry. Repo-wide settings ([settings file](../build-sources/settings.md)) can be read to the extent necessary, but a structure in which the root settings file imports all packages is not made a required path of a normal build.

After identifying the target specified by the query, the explicit dependencies obtained from its evaluation or discovery are followed recursively. When a dependency is in a different subtree, that package is also needed; lazy evaluation does not mean reading only one physical directory.

```text
query //app:test
  ↓
Resolve repo-wide settings and the external label
  ↓
Identify the target package / build definition / discovery recipe
  ↓
Instantiate the necessary targets
  ↓
Discover the next necessary dependencies from the evaluation result
```

A query that explicitly targets the whole scope, such as `build //...` or an inspection of the whole repository, may load / discover / evaluate the whole target scope. This is not a reason to change the behavior of a normal single target build.

## Implementation choices

In a small PoC, the central Unison sources can be loaded into one UCM project in advance, and labels can be converted into definition names for selective evaluation. This approach can verify lazy evaluation of the graph, but it is distinct from a mechanism that limits even the initial source loading to the necessary packages.

## Open questions

- The mapping from external labels to Unison definitions (the `BUILD.u` approach defined by the design is in [ucm-runtime](../../design/build-sources/ucm-runtime.md)). Target patterns in `query`
- The search order when multiple sources / discovery recipes per package are allowed
- An API that defers enumerating all targets in a query that includes explicit discovery
- Where to express `select`, cross compilation, and the configuration in the query and target instantiation. Initially this is limited to a single configuration that the user specified explicitly or that is determined by default ([choosing the configuration](../execution/platform.md)). A `select` that branches target definitions per platform is not provided initially. The configuration includes the target platform, and cross compilation is not handled ([supported platforms](../execution/platform.md)).
