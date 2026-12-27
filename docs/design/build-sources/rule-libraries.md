# Pinning and obtaining rule libraries: design

Corresponding spec: [Obtaining rule libraries](../../spec/build-sources/rule-libraries.md)

Requirement satisfied: rule libraries are obtained from Unison Share, and only pinned versions are used. Anything that differs from the pinned content is not used.
The result of the investigation is in the [spike](../../development/spikes/rule-library-pinning.md).

Which branch a library is installed in, and what `BUILD.u` can name, are in [managed dependencies](managed-dependencies.md).

## Decisions

- The **unit of pinning** is a Share release (`@unison/base/releases/3.0.0`). Pinning is not done by `latest` or a branch name.
- The **place of the record** is the `[libs]` table of the repository's settings file `cantor.toml`. The UCM codebase (SQLite outside the repository) is treated as a derived artifact and can be recreated from the record at any time.
- A record is a pair (release path, namespace hash). The hash is the complete hash of the library's namespace (103 characters; what `history` prints is an abbreviation and is not accepted), and is determined by the content.

```toml
[libs]
"@unison/json/releases/1.3.0" = "#ismsd94j6556560fikepa5g4osc0addvsavkb1mvr4l86te4efks9ou4kat2pvktcbvh8bp18rpnsuneb2cmpibj16pgao2qv3h5tvo"
```

## Behavior (in the frontend, before compiling `BUILD.u`)

1. For each pin without a branch yet, run `lib.install <release>` in a branch of its own (obtaining is plan-side processing, not an Action). This is the only step that uses the network.
2. Read the complete hash from `debug.dump-namespace` and compare it for exact equality with the pin. Prefix matching in either direction is forbidden: an abbreviated or otherwise different value is a usage error, which prints the line to write under `[libs]`. The branch is recorded as usable only when the comparison passes.
3. Do not compile unless the comparison passes. UCM does not detect a mismatch (spike), so this is the only check.
4. To add or update a version, the user writes the entry with any value and copies the line that the error prints.

## Implementation (`packages/cantor-internal/45_settings.u`, `packages/cantor-internal/85_frontend.u`)

- Read `[libs]` of `cantor.toml`. `cantor.user.toml` may only repeat its entries; `--experimental-lib RELEASE=#HASH` changes them for one run, and the build says so. Only releases of the form `@user/project/releases/version` are accepted (a branch or `latest` is a usage error).
- Before the first compile of an environment, `cantor.internal.frontend.ensureStore` installs and checks each pin (`cantor.internal.frontend.ensureLib`). The name for `@unison/base/releases/3.0.0` is `lib.unison_base_3_0_0`.
- The pinned entries go into the bundle cache key (the library fingerprint). Changing an entry causes the bundle to be rebuilt, and the comparison is done then. When a bundle cache exists, the library in the codebase is not compared again.
- This UCM namespace is exclusively a code-loading mechanism. A library rule receives its caller's `Pkg`/label and constructs ordinary Action or alias targets in that package. It cannot emit a second source root or an input remap based on its Share/library namespace. The typed constructors and caller-owned path behavior are defined in [Canonical Artifact paths and pure graph aliases](../artifacts/canonical-paths.md).

## Libraries of the repository

```toml
[libs]
"cantor-python-types" = "path:rules/cantor-python-types"
"cantor-python-rules" = "path:rules/cantor-python-rules"
```

- The directory holds `*.u` files (loaded in name order; `_tests.u` and subdirectories are not) and, when it needs other libraries of the repository, a `package.toml` with `deps`. `cantor-types`, `cantor-api` and `@unison/*` entries of `deps` are provided by the environment.
- The CLI reads the files once, records them as reads of the plan, and puts their content into the library fingerprint. The environment branch is built from `cantor/main` by loading the libraries, dependencies first, before `cantor.internal` is removed; the names are the ones the sources define (`cantor.python.*`, `cantor.rust.*`).
- A library is compiled against the whole environment, not against its `deps` only. For the packages of this repository, `tools/dev.sh check-packages` checks that.

## Open questions and future work

- An operation (such as `cantor lib add <release>`) that saves the user from looking up the recorded hash by hand.
- Locations other than Share, and authentication.
