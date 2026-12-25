# Managed Unison dependencies and release closure

## Purpose and scope

This defines the dependency environment in which `BUILD.u` and its rule libraries are resolved, and how the launcher selects the cantor-build release required by a repository. It distinguishes dependencies deliberately provided to build authors from libraries used internally to implement cantor-build. Public source/API compatibility across releases is defined separately in [public API compatibility](../distribution/public-api-compatibility.md).

The ordinary fetching, serialization, and execution requirements of Unison values are unchanged. In particular, obtaining a compiler or dependency for the plan side is not an Action and does not replace [definition loading](../distribution/definition-loading.md) or the explicit toolchain inputs required by [network fetch](../hermeticity/network-fetch.md).

## Repository-selected release and locked closure

The checked-in repository settings select one cantor-build version through the [version pin](settings.md#pinning-the-cantor-build-version). Selecting that version selects a complete managed closure rather than merely an engine executable. An ambient `PATH`, a codebase prepared for another repository, an installation of another cantor version, or an uncommitted settings file cannot silently substitute a different managed closure.

The identity of the selected closure is recorded or reproducibly derivable from that release selection. It separately covers all inputs needed to prepare the plan-side environment and run the selected components, including:

- the managed library root namespace hashes, including the exact Base and JSON roots and cantor's own source definitions;
- internal library roots needed by those definitions;
- the UCM frontend and Unison runtime identities;
- platform-specific native executables and other native artifacts; and
- the versions or identities of serialization formats, wire protocols, and native interfaces needed to determine compatibility.

These are different identities, not attributes that can all be inferred from a Unison definition hash or a cantor version's display name. A platform selects only its own native artifact identity; it cannot substitute an executable from another platform or an available host tool. The concrete distribution record, source locations, and verification encodings are determined in design.

A version and platform identify one immutable managed closure:

- The launcher obtains an authenticated binding from them to the expected closure record or its digest. Mirrors and caches can supply content, but cannot establish or change that binding.
- Republishing a version label cannot substitute another closure or advance its dependency roots. A different root or native identity is a different release.

The trust root, signing, and credentials are design matters.

The source-resolution record also binds each selected managed or user dependency to a deterministic dependency-local qualification root. A namespace root hash identifies content but does not name that root in source. These bindings are either reproducibly derived from the selected managed / release identities or explicitly recorded; they cannot depend on the mutable installation or another repository.

**Exact-closure reproducibility**: with the same cantor version, user library pins and name bindings, and platform identities, acquisition reconstructs the same definitions, source-visible names, and frontend, runtime, native, and protocol identities, whenever and from wherever it is done. It does not claim that checkouts, configurations, toolchain fetches, or Action results are identical, or that another cantor version is compatible.

## Launching, verification, and caching

The launcher identifies the repository-selected release before invoking cantor-build. It obtains any missing members of the required release and dependency closure, verifies them against their expected content identities, caches them under those identities, and starts the selected release. A direct engine run cannot bypass the repository's required-version and dependency checks.

Verification applies to downloaded content and to retained content before its identity is relied on. The launcher must not execute an incompletely acquired or differently identified artifact, treat a failed verification as a cache miss that permits arbitrary replacement, or fall back to another installed version. Acquisition and verification failures are reported as such, with the selected version and the missing component distinguishable from an ordinary build error.

Versions and platforms can coexist. A cache is derived state: it can be removed and rebuilt from the same identities, and verified cached content can serve a build when its source is gone. A version label, branch, or `latest` does not identify content. A checksum identifies bytes, but does not show that they belong to the release without an authenticated association; how publication, transport, and signing are trusted is a design matter.

Starting the selected release does not give its dependency caches authority to resolve user source by whatever mutable declarations happen to be present. Cache layout, installation atomicity, retention, and sharing mechanisms are design subjects under the identity constraints here.

## Managed, internal, and user-declared dependencies

There are three distinct roles:

- **Managed public dependencies** are deliberate parts of the environment offered to every `BUILD.u` using the selected cantor version. Base and JSON have this role. They are available without each repository or package repeating a user dependency declaration.
- **Internal dependencies** support the implementation of cantor-build or its managed rule definitions. For example, an HTTP library can have this role. Being present in the managed code closure does not expose it as a supported dependency or source name in `BUILD.u`.
- **User-declared dependencies** are additional libraries selected by the repository. Each is pinned by a concrete Share release and its complete expected namespace root hash, under [obtaining rule libraries](rule-libraries.md), except a [library of the repository](rule-libraries.md#libraries-of-the-repository), whose content the repository itself holds. An abbreviated hash display, floating release, installation name, or the contents of a mutable codebase cannot replace this identity; equality is checked against the complete selected hash, not a prefix.

Managed availability describes the explicitly supported public names and types, not every transitive definition reachable from an implementation closure. An internal dependency is not implicitly re-exported because a managed component uses it, and no permission to access a private source or service follows from its code being installed. Any deliberately supported type crossing a public managed boundary is part of that managed API rather than an accidental transitive import.

A user-declared library can coexist with the managed version of the same project, including another Base or JSON version, without replacing it. Each selected dependency has its own reproducible qualification root, so that two versions with identical internal paths still have distinct fully qualified names; a root is never shared without also sharing the selected definition identity. When a short name or `use` is ambiguous, the `BUILD.u` author qualifies it; installation order or earlier projects never decide.

Changing a managed Base or JSON version follows the release-selection and [public API compatibility](../distribution/public-api-compatibility.md) rules. It does not silently select all definitions in the newer library for existing user code, and it does not require every user-declared version to be replaced. Incompatible definitions coexist only through explicit names, adapters, or version boundaries; they are not made type-compatible by having similar names or shapes.

## Isolation of source resolution

Each user repository has its own logical source-resolution dependency environment, consisting of the selected managed public surface and the repository's declared user libraries. Different repositories cannot add, remove, rename, shadow, or otherwise influence one another's visible declarations merely by using the same frontend process, codebase installation, or persistent cache.

Sharing a UCM codebase, definition storage, or installation is only an optimization. A repository sees only its selected dependencies and names, whatever else is stored there (other repositories' entries share a store only where identities and security boundaries permit), and changes to a shared installation cannot affect a running build or make undeclared definitions visible.

The [compile cache](../caching/compile-cache.md) identity includes the dependency roots and names consulted for the requested definitions, their definition closure, and the frontend identity. A dependency that was not consulted does not invalidate an entry. The selected environment is established and checked in both resident and non-resident builds, also on a cache hit, so a hit never exposes definitions outside it. This needs no global package-manager state or whole-repository evaluation.

The concrete namespace layout, isolated project representation, codebase sharing, and dependency-staging procedures are determined in design.

## Open questions

- The release-authentication policy and the handling of credentials. The content-verification and no-substitution requirements above apply whatever is decided.
