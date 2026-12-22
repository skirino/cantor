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

A given version and platform identify one immutable managed closure. The launcher obtains an immutable, authenticated binding from the selected version and applicable platform identity to an expected closure record or record digest. Mirrors and caches can supply addressed content but cannot establish, replace, or reinterpret that binding. Republishing the same version label must not substitute a different closure or advance its dependency roots. A different expected root or native identity is already a different managed release rather than another interpretation of an existing pin. The concrete trust root, signing, and credential mechanisms are design subjects.

The source-resolution record also binds each selected managed or user dependency to a deterministic dependency-local qualification root. A namespace root hash identifies content but does not name that root in source. These bindings are either reproducibly derived from the selected managed / release identities or explicitly recorded; they cannot depend on the mutable installation or another repository.

For a fixed repository-selected cantor version, a fixed set of user-declared library pins and their name bindings, and the same applicable host / execution platform identities, acquisition reconstructs the same exact managed and user source-resolution closure: the same definition and namespace identities, source-visible dependency-local name bindings, and selected frontend, runtime, native, and protocol identities. It does not depend on the time of resolution or which mirror or cache supplied the content. This **exact-closure reproducibility** does not claim that independent source checkouts, configurations, external toolchain fetches, or Action results are identical. It is also not a promise of source or protocol compatibility with another cantor version.

## Launching, verification, and caching

The launcher identifies the repository-selected release before invoking cantor-build. It obtains any missing members of the required release and dependency closure, verifies them against their expected content identities, caches them under those identities, and starts the selected release. A direct engine run cannot bypass the repository's required-version and dependency checks.

Verification applies to downloaded content and to retained content before its identity is relied on. The launcher must not execute an incompletely acquired or differently identified artifact, treat a failed verification as a cache miss that permits arbitrary replacement, or fall back to another installed version. Acquisition and verification failures are reported as such, with the selected version and the missing component distinguishable from an ordinary build error.

Versions and their native platform artifacts can coexist. A cache is derived state: removing it permits reconstruction from the same selected identities, while cached validated content can satisfy a build when a distribution source is no longer available. A version label, a mutable branch, or a `latest` label is not an immutable content identity. A bare checksum can identify content, but without an authenticated association with the selected release it does not establish that the content is an expected release member. Authenticity and trust in release publication, transport, mirrors, credentials, and signing are distinct from matching bytes to an expected digest and are addressed by the distribution design.

Starting the selected release does not give its dependency caches authority to resolve user source by whatever mutable declarations happen to be present. Cache layout, installation atomicity, retention, and sharing mechanisms are design subjects under the identity constraints here.

## Managed, internal, and user-declared dependencies

There are three distinct roles:

- **Managed public dependencies** are deliberate parts of the environment offered to every `BUILD.u` using the selected cantor version. Base and JSON have this role. They are available without each repository or package repeating a user dependency declaration.
- **Internal dependencies** support the implementation of cantor-build or its managed rule definitions. For example, an HTTP library can have this role. Being present in the managed code closure does not expose it as a supported dependency or source name in `BUILD.u`.
- **User-declared dependencies** are additional libraries selected by the repository. Each is pinned by a concrete Share release and its complete expected namespace root hash, under [obtaining rule libraries](rule-libraries.md). An abbreviated hash display, floating release, installation name, or the contents of a mutable codebase cannot replace this identity; equality is checked against the complete selected hash, not a prefix.

Managed availability describes the explicitly supported public names and types, not every transitive definition reachable from an implementation closure. An internal dependency is not implicitly re-exported because a managed component uses it, and no permission to access a private source or service follows from its code being installed. Any deliberately supported type crossing a public managed boundary is part of that managed API rather than an accidental transitive import.

A user-declared library can coexist with a managed version of the same project, including a different Base or JSON version, without replacing the managed one. Unison's content hashes retain their distinct definitions. Each selected dependency's reproducible qualification root gives its declarations distinct fully qualified source spellings even when different selected versions publish identical paths within their own namespaces; sharing a root without also sharing the selected definition identity is not permitted. When short names or `use` directives are ambiguous, the `BUILD.u` author explicitly qualifies the intended dependency. Installation order, codebase enumeration order, or a previous project's choices cannot resolve that ambiguity implicitly.

Changing a managed Base or JSON version follows the release-selection and [public API compatibility](../distribution/public-api-compatibility.md) rules. It does not silently select all definitions in the newer library for existing user code, and it does not require every user-declared version to be replaced. Incompatible definitions coexist only through explicit names, adapters, or version boundaries; they are not made type-compatible by having similar names or shapes.

## Isolation of source resolution

Each user repository has its own logical source-resolution dependency environment, consisting of the selected managed public surface and the repository's declared user libraries. Different repositories cannot add, remove, rename, shadow, or otherwise influence one another's visible declarations merely by using the same frontend process, codebase installation, or persistent cache.

Sharing a UCM codebase, content-addressed definition storage, or installation process is an optimization, not a shared mutable dependency environment. A repository observes only its selected dependency identities and its explicitly assigned names. Entries from another repository's project may occupy the same physical store only where their identities and security boundaries permit it, and remain irrelevant to this repository's name resolution unless selected by its own record. Mutating a shared installation cannot alter the dependency decisions of an already running build or make an undeclared definition available to its source.

[Compile-cache](../caching/compile-cache.md) identity includes the selected dependency roots and name bindings consulted while resolving the requested definitions, the resulting definition closure, and the frontend identity required by that cache. An unconsulted user dependency does not invalidate an unrelated code-bundle entry. Establishing and validating the selected dependency environment is required in both resident and non-resident operation; a compile-cache hit cannot bypass those inputs or expose definitions outside the selected environment. No separate global package-manager state or whole-repository eager evaluation is introduced by this dependency model.

The concrete namespace layout, isolated project representation, codebase sharing, and dependency-staging procedures are determined in design.

## Open questions

- The distribution locations, release-authentication policy, and credential handling are design and operational questions; the content-verification and no-substitution requirements above still apply.
- The concrete generated manifest that records a release's complete dependency, native, and runtime/protocol identities is a design subject.
- The scope of managed APIs that receive a compatibility commitment beyond detecting public changes is explicit in [public API compatibility](../distribution/public-api-compatibility.md); it is not inferred from making Base or JSON available.
