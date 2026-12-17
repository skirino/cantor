# Implementation of the settings file

Corresponding spec: [Settings file](../../spec/build-sources/settings.md).

## Repo settings

The name of the repo settings file is `cantor.toml` (decided). The format is TOML. It is placed at the root of the repository and committed. The directory containing this file is the root of the repository ([repository root and label](../../spec/planning/query-resolution.md#repository-root-and-labels)).

## User / machine settings (undecided)

The name and location of the user / machine settings file are undecided. Take a form like Bazel's user rcfile (read if it exists) as a reference. Place it outside the repository, or at a location that is ignored, so that it is not committed.

## Pinning and launching the cantor-build version (undecided)

The implementation of [pinning the cantor-build version](../../spec/build-sources/settings.md#pinning-the-cantor-build-version) is undecided. Consider writing the version in `cantor.toml`, and a launch mechanism that automatically obtains and runs the correct version when the version differs (equivalent to Bazel's bazelisk). How to distribute the UCM version tied to the cantor-build version is also decided here.
