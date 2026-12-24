# Pinning and obtaining rule libraries: design

Corresponding spec: [Obtaining rule libraries](../../spec/build-sources/rule-libraries.md)

Requirement satisfied: rule libraries are obtained from Unison Share, and only pinned versions are used. Anything that differs from the pinned content is not used.
The result of the investigation is in the [spike](../../development/spikes/rule-library-pinning.md).

The pin is today UCM's abbreviated hash and every repository shares `cantor/main`; [managed dependencies](managed-dependencies.md) replaces both.

## Decisions

- The **unit of pinning** is a Share release (`@unison/base/releases/3.0.0`). Pinning is not done by `latest` or a branch name.
- The **place of the record** is the `[libs]` table of the repository's settings file `cantor.toml`. The UCM codebase (SQLite outside the repository) is treated as a derived artifact and can be recreated from the record at any time.
- A record is a pair (release path, namespace hash). The hash is the hash of the library's namespace, printed by `history lib.<name>`, and is determined by the content.

```toml
[libs]
"@unison/base/releases/3.0.0" = "#ugkffbq8v0"
```

## Behavior (in the frontend, before compiling `BUILD.u`)

1. For each entry of `[libs]`, read the hash of `lib.<user>_<project>_<version>` with `history`. If it equals the recorded hash, the library is ready and nothing else is run. Otherwise run `lib.install <release>` (obtaining is plan-side processing, not an Action). `lib.install` leaves an installed library as it is but contacts Share even then, which is why it is not run first. `history` succeeds for an absent library too, showing the hash of the empty namespace.
2. After `lib.install`, read the complete namespace hash of the installed library with `history` and compare it for exact equality with the complete recorded hash. Prefix matching in either direction is forbidden: an abbreviated or otherwise different value is a usage error (`library <release> in the codebase has hash X, cantor.toml pins Y`).
3. Do not compile unless the comparison passes. UCM does not detect a mismatch (spike), so this is the only check.
4. To update a version, the user rewrites the entry in `cantor.toml` (the new hash is shown by the error message after the first `lib.install`).

## Implementation (`src/45_settings.u`, `src/85_frontend.u`)

- Read `[libs]` of `cantor.toml` (and `cantor.user.toml`). The user's entries override the repo's entries key by key. Only releases of the form `@user/project/releases/version` are accepted (a branch or `latest` is a usage error).
- Immediately before compiling `BUILD.u` (only when there is no bundle cache), run `history lib.<name>` (and, if the hash differs, `lib.install` as well) in a UCM transcript and compare the hash (`cantor.frontend.ensureLib`). The name for `@unison/base/releases/3.0.0` is `lib.unison_base_3_0_0`.
- The pinned entries go into the bundle cache key (the library fingerprint). Changing an entry causes the bundle to be rebuilt, and the comparison is done then. When a bundle cache exists, the library in the codebase is not compared again.
- Assumption: the library goes into `cantor/main` of the frontend's codebase (reusing the current development codebase).
- This UCM namespace is exclusively a code-loading mechanism. A library rule receives its caller's `Pkg`/label and constructs ordinary Action or alias targets in that package. It cannot emit a second source root or an input remap based on its Share/library namespace. The typed constructors and caller-owned path behavior are defined in [Canonical Artifact paths and pure graph aliases](../artifacts/canonical-paths.md).

## Open questions and future work

- An operation (such as `cantor lib add <release>`) that saves the user from looking up the recorded hash by hand.
- How to decide the frontend's codebase and project/branch (currently the `cantor/main` of the development codebase is reused).
- Locations other than Share, and authentication.
