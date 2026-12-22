# Obtaining rule libraries

## Purpose and scope

Defines where and how the Unison rule libraries that BUILD.u depends on are obtained and pinned. Obtaining the toolchains and external dependencies that Actions use follows [network fetch and obtaining toolchains](../hermeticity/network-fetch.md).

## Policy

Rule libraries are obtained from **Unison Share** as the standard. Fetching, pinning of versions and resolution of dependencies are left to Unison (UCM) mechanisms. cantor-build has no package manager of its own, and no separate version management mechanism such as `rules_*`.

- The identity of Unison code is determined by the hash of its content. Therefore a difference in library versions can be handled by the hash of the definitions rather than by resolving names or version numbers.
- The versions of the libraries used are **recorded inside the repository**. The UCM codebase is a derived artifact outside the repository and can be rebuilt from the record. A build uses only the libraries of the recorded versions.
- The record contains the library version (a Share release) and the hash determined from its content, and the build tool checks that the library in the codebase matches the hash before using it. UCM does not detect this mismatch, so the build tool checks it. If they do not match, it is an error, and the build is not started.
- Operations by which a user obtains or updates a rule library go through UCM mechanisms. As with [UCM](ucm.md), it is preferable that users need not be aware of the existence of UCM, but using UCM directly is not prevented.

## Position of fetching

Fetching a rule library is processing on the plan side and is not an Action. A fetched library must be verifiable by the hash of the pinned version. Content that differs from the pinned version is not used. If an already-fetched library is available locally, the build can proceed even if the source is lost (the same policy as [network fetch](../hermeticity/network-fetch.md)).

The fetched code is not an additional source repository and does not obtain a package or output namespace of its own. It is a set of ordinary functions invoked by the caller; the resulting targets, source references, and generated output paths belong to the caller's repository as specified in [Caller-owned targets and external Artifacts](../language-rules/spec.md#caller-owned-targets-and-external-artifacts). The same pinned function can be invoked in multiple packages without sharing their target or output identities.

## Open questions

- How to handle locations other than Unison Share (an in-house registry, another repository). Deferred until needed.
- The policy for network access on the plan side, and the handling of libraries that require authentication.
