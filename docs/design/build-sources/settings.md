# Implementation of the settings file

Corresponding spec: [Settings file](../../spec/build-sources/settings.md).

## Repo settings

The name of the repo settings file is `cantor.toml` (decided). The format is TOML. It is placed at the root of the repository and committed. The directory containing this file is the root of the repository ([repository root and label](../../spec/planning/query-resolution.md#repository-root-and-labels)).

## User / machine settings (undecided)

The name and location of the user / machine settings file are undecided. Take a form like Bazel's user rcfile (read if it exists) as a reference. Place it outside the repository, or at a location that is ignored, so that it is not committed.

## Pinning and launching the cantor-build version

Decided and implemented: `version = "..."` in `cantor.toml`, checked at start; the archive, the launcher and the UCM version check are in [packaging](packaging.md). A launcher that obtains the right version by itself (bazelisk-like) is not done (cantor-gja).

The version and dependency pins are identity-bearing and will not be overridable by user settings; see [settings precedence](managed-dependencies.md#settings-precedence).
