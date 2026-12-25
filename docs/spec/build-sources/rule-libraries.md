# Obtaining rule libraries

## Purpose and scope

Defines where and how the Unison rule libraries that BUILD.u depends on are obtained and pinned. Obtaining the toolchains and external dependencies that Actions use follows [network fetch and obtaining toolchains](../hermeticity/network-fetch.md).

## Policy

Additional user-declared rule libraries are obtained from **Unison Share** as the standard. Fetching, pinning of versions and resolution of dependencies are left to Unison (UCM) mechanisms. cantor-build has no user library package manager of its own, and no separate version declaration mechanism such as `rules_*`. The Base and JSON managed dependencies and internal dependencies bundled with the selected cantor release follow [managed dependencies](managed-dependencies.md), rather than requiring duplicate user declarations or exposing every transitive library.

- The identity of Unison code is determined by the hash of its content. Therefore a difference in library versions can be handled by the hash of the definitions rather than by resolving names or version numbers.
- The versions of the libraries used are **recorded inside the repository**. The UCM codebase is a derived artifact outside the repository and can be rebuilt from the record. A build uses only the libraries of the recorded versions selected for that repository, not whatever names were installed for another project.
- The record contains the library version (a concrete Share release) and the complete namespace root hash determined from its content. The build tool checks that the library in this repository's logical source-resolution environment matches the complete hash before using it; an abbreviated prefix is not a pin. UCM does not detect this mismatch, so the build tool checks it. If they do not match, it is an error, and the build is not started.
- A user-declared release can coexist with the managed version of the same project. Unison definition hashes distinguish them, and the `BUILD.u` author resolves ambiguous source names explicitly. A user declaration does not automatically replace or re-export the managed Base or JSON API.
- Operations by which a user obtains or updates a rule library go through UCM mechanisms. As with [UCM](ucm.md), it is preferable that users need not be aware of the existence of UCM, but using UCM directly is not prevented.

## Packages of language rules

Rules of each language or ecosystem are published as their own package, separately from cantor-build and from one another, so that a repository takes only those it uses. cantor-build itself contains no language-specific rule.

- Types that pass between packages, or between a package and build sources, come only from the [shared vocabulary and interface definitions](../distribution/public-api-compatibility.md#shared-vocabulary-and-coexisting-versions).
- A rule lets its caller supply the toolchain it uses. It may offer a default, but not one the caller cannot replace. Coexisting versions of a rule agree on types, but Artifacts built with different toolchains need not be usable together, so the choice belongs to the repository.

## Libraries of the repository

A repository can also use a rule library kept in a directory of its own tree, for example while developing it. It is named in the settings by that directory instead of a release and hash.

- The directory is inside the repository. Its content is part of the [source snapshot](../artifacts/source-artifacts.md#source-snapshot) and of the identity of the source environment, so an edit takes effect and no pin is needed: the repository's revision determines the content.
- A library that needs another such library names it, and the settings must list both. It may use the [shared vocabulary](../distribution/public-api-compatibility.md#shared-vocabulary-and-coexisting-versions) and its functions without listing them.

## Position of fetching

Fetching a rule library is processing on the plan side and is not an Action. A fetched library must be verifiable by the hash of the pinned version. Content that differs from the pinned version is not used. If an already-fetched library is available locally and its identity is verified, the build can proceed even if the source is lost (the same policy as [network fetch](../hermeticity/network-fetch.md)). Physical codebase sharing and cross-project name-resolution isolation follow [managed dependencies](managed-dependencies.md#isolation-of-source-resolution).

The fetched code is not an additional source repository and does not obtain a package or output namespace of its own. It is a set of ordinary functions invoked by the caller; the resulting targets, source references, and generated output paths belong to the caller's repository as specified in [Caller-owned targets and external Artifacts](../language-rules/spec.md#caller-owned-targets-and-external-artifacts). The same pinned function can be invoked in multiple packages without sharing their target or output identities.

## Open questions

- How to handle locations other than Unison Share (an in-house registry, another repository). Deferred until needed.
- The policy for network access on the plan side, and the handling of libraries that require authentication.
