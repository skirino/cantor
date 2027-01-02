# Installing cantor

Releases are on [GitHub](https://github.com/skirino/cantor/releases): an archive per platform, `cantor-<version>-<os>-<arch>.tar.gz`. An archive runs only on the platform it was built on.

## What you need

- UCM (the Unison codebase manager), the exact version that the archive was built with (`share/VERSION` says which). `cantor` uses `ucm` on the `PATH`, or `CANTOR_UCM`.
- `bash`, `git`, `curl`, `openssl`, `shasum`; `ssh-keygen` (OpenSSH) to verify a downloaded release.
- On Linux, bubblewrap (`/usr/bin/bwrap`). Without it (and without `sandbox-exec` on macOS) builds, tests and discovery **fail**. `sandbox = "optional"` in `cantor.user.toml` ([settings](settings.md)) runs them without isolation: commands then see any file of the machine.

Supported platforms: `macos-arm64`, `linux-arm64`, `linux-x86_64`.

## Install

Download the archive of your platform (`darwin-arm64`, `linux-aarch64` or `linux-x86_64` in its name) and:

```sh
tar -C "$HOME/.local" -xzf cantor-<version>-<os>-<arch>.tar.gz
export PATH="$HOME/.local/cantor-<version>/bin:$PATH"
cantor version
```

For other versions and for [pinning](#pinning-the-version-of-a-repository), tell the launcher where releases are:

```sh
export CANTOR_DIST_URL='https://github.com/skirino/cantor/releases/download/v{version}'
```

From a checkout of this repository, `tools/package.sh` builds the archive of the machine's platform into `dist/`.

The first run copies the library codebase into `~/.cache/cantor/<version>/` (`XDG_CACHE_HOME` is honoured).

## Pinning the version of a repository

`version = "0.1.0"` in `cantor.toml` makes every other version refuse the repository. If `CANTOR_DIST_URL` names a place that serves the archives and their `.sha256` files, the launcher downloads the required version and runs it instead.

To pin the exact bytes, serve what `tools/package.sh` wrote to `dist/` and run `cantor pin <version>` in the repository. It writes `version` and a `[closure]` table with a digest per platform; the launcher then fetches that release and its own UCM, and verifies them on every start. Commit `cantor.toml`. Design: [packaging](../design/build-sources/packaging.md), [managed dependencies](../design/build-sources/managed-dependencies.md).

## Next

[Writing a BUILD.u](build-files.md), [commands](commands.md), [settings](settings.md), [remote cache and broker](remote.md).
