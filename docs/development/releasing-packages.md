# Releasing packages to Unison Share

Each directory of `packages/` except `cantor-internal` (the engine, shipped in cantor's own release) can be released as a Share project of the same name. Publishing is outward-facing and cannot be taken back: it is done by the owner of the Share account, not by an agent or CI. 0.1.0 of the seven packages is released as `@skirino/<name>`.

## Order

A package is released after the packages its `package.toml` names:

1. `cantor-types`
2. `cantor-api`, `cantor-python-types`, `cantor-rust-types`
3. `cantor-python-rules`, `cantor-rust-rules`, `cantor-cc-rules`

## Before releasing

`tools/ci.sh` passes on the commit that is released. It includes `tools/dev.sh check-packages` (each package compiles with only its dependencies, and its own tests pass), the public type hashes (`tools/test/public_types_test.py`) and the API report (`tools/api/check.py`, [public API compatibility](../design/distribution/public-api-compatibility.md)).

## One package

In an authenticated UCM (`auth.login`) on a codebase that is kept for releases (a released `cantor-types` is the source of truth for its hashes), for `<name>` with version `<version>`:

```ucm
scratch/main> project.create-empty <name>
<name>/main> lib.install @unison/base/releases/<BASE_RELEASE of tools/dev.sh>
<name>/main> move.namespace lib.unison_base_<its version, with underscores> lib.base
<name>/main> lib.install @unison/json/releases/<the version of tools/dev.sh>   -- only if package.toml names @unison/json
<name>/main> lib.install @<user>/<dependency>/releases/<version>   -- each package of package.toml, direct ones only
<name>/main> load packages/<name>/<file>.u                        -- every *.u of the package, in name order,
<name>/main> update                                               -- with an update after each; not test/
<name>/main> push @<user>/<name>
<name>/main> release.draft <version>
```

`create-empty`, because `project.create` installs whatever release of the base library is the latest. The sources use `lib.base`, and it is the only base of a package: the hash that `history lib.base` shows starts the `managed lib.base` line of the release's `.closure` file.

`push` creates a private project: make it public in the project's settings on Share, or nobody else can install it. `release.draft` creates a draft; it is published from the project's page on Share. For a later release, start from the project's `main` and use `lib.upgrade` for the dependencies.

## After releasing

- A repository takes a release with a `[libs]` entry, `"@<user>/<name>/releases/<version>" = "<namespace hash>"`, for the rules and for each package of this list that they need beyond `cantor-types` and `cantor-api` ([rule libraries](../design/build-sources/rule-libraries.md)).
- The identities of the released types stay as recorded in `api/cantor-type-hashes.txt`, which `tools/test/public_types_test.py` checks. The rules themselves carry no stability commitment, so `api/stable.txt` does not list them.
- Put the releases and their hashes into the [guide](../guide/build-files.md#the-python-rust-and-c-rules).
- Check that a repository pinned to the releases builds `test/e2e/rust-hello`, `test/e2e/cc-make` and the Python application of `tools/test/python_app_test.sh`.
