# Implementation of the settings file

Corresponding spec: [Settings file](../../spec/build-sources/settings.md).

## Repo settings

The name of the repo settings file is `cantor.toml` (decided). The format is TOML. It is placed at the root of the repository and committed. The directory containing this file is the root of the repository ([repository root and label](../../spec/planning/query-resolution.md#repository-root-and-labels)).

## User / machine settings

The file is `cantor.user.toml` at the repository root; it is not committed. The format and precedence are in [commands](../execution/cli.md#settings-files-and-the-repository-root). A location outside the repository for per-user values is undecided.

## Pinning and launching the cantor-build version

Decided and implemented: `version = "..."` in `cantor.toml`, checked at start; the archive, the launcher and the UCM version check are in [packaging](packaging.md). The launcher obtains the pinned version by itself; `[closure]` additionally pins its content ([packaging](packaging.md#closure-pin-closure-cantor-m5ds)).

The version and dependency pins are identity-bearing and are not overridable by user settings; see [settings precedence](managed-dependencies.md#settings-precedence).
