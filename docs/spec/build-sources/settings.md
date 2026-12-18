# Settings file

## Purpose and scope

Defines which files the "repo-wide settings" and the per-user and per-machine settings are read from, and in what order they are combined.

## Two kinds of file

- **Repo settings**: placed at the root of the repository and committed. Shared by everyone who uses the repository. The directory containing this file is the [repository root](../planning/query-resolution.md#repository-root-and-labels).
- **User and machine settings**: read if present. Not committed. They hold values specific to a user or a machine.

There are only these two kinds, and there is no distinction that divides settings into those that affect results and those that do not. Either file can hold the same kinds of settings.

## Contents of settings

Examples of settings:

- Defaults for [configuration setting values](../execution/platform.md#structure-of-the-configuration) (such as the specification of environment variables passed to Actions)
- The remote-execution broker and the object storage endpoint
- Machine-specific values such as the cache location and the degree of parallelism, including the limit on the jobs one build keeps in flight at the broker ([sharing a broker and workers](../execution/scheduling.md#sharing-a-broker-and-workers))
- [How the cache is used](../caching/cache-usage.md) (read-write / read-only / not used), the time to wait for workers, and whether to use remote execution

## Pinning the cantor-build version

The repo settings record the required version of cantor-build. If the version of the build tool that was run differs from the record, it is an error. The version of UCM used by cantor-build is pinned together with the cantor-build version, so that users need not be aware of the UCM version.

A mechanism that automatically obtains and runs the correct version (like Bazel's bazelisk) is considered in the [design](../../design/build-sources/settings.md).

## Precedence

Later entries override earlier ones.

1. Repo settings
2. User and machine settings
3. Per-run specification (command line)

## Effect on results

Settings are not distinguished in advance by whether they affect results. The result is determined by whether a setting is reflected in the content of an Action.

- If a setting value changes the command or environment of an Action through a rule, that content enters the [Action key](../caching/action-cache-identity.md) under the normal rules.
- Settings that do not enter the content of an Action, such as endpoints and the cache location, do not enter the key.

## Loading

- The build tool reads the settings files once at the start of the build. Edits to the files during the build are not reflected in that build.
- Rules cannot read the settings files themselves. Settings are passed to rules as configuration setting values.
- Which instantiation results are invalidated by a change to a setting value is an issue for dependency tracking in the [instantiation cache](../caching/instantiation-cache.md). The structure must not cause a change to part of the settings to trigger re-evaluation of all packages ([lazy evaluation](../planning/lazy-evaluation.md)).

## Open questions

- The file names, format and location. The concrete form is decided in the [design](../../design/build-sources/settings.md).
- Whether credentials (such as for a private registry) may be placed in the settings files. If they are, how they are protected (an open question in [network fetch](../hermeticity/network-fetch.md)).
