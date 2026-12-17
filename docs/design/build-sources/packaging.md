# Packaging and the version pin: design

Corresponding spec: [Pinning the cantor-build version](../../spec/build-sources/settings.md#pinning-the-cantor-build-version)

Requirement satisfied: a user can use cantor without the development scripts; a repository can require the cantor-build version it needs; the UCM version follows the cantor-build version.

## Archive (`scripts/package.sh`)

`dist/cantor-<version>-<os>-<arch>.tar.gz`:

```text
cantor-<version>/bin/cantor          the launcher (scripts/cantor-launcher.sh)
cantor-<version>/libexec/            cantor-bin, cantor-broker, cantor-worker (Unison bundles)
cantor-<version>/lib/*.u             the library sources (their content is part of the BUILD.u bundle cache key)
cantor-<version>/share/codebase/     the UCM codebase with the cantor definitions (the frontend codebase)
cantor-<version>/share/VERSION       "cantor <version>" and "ucm <version>"
```

The version is `cantor.version` in `src/00_smoke.u`. Only the platform it was built on is included (a macOS arm64 archive does not run on Linux).

## Launcher in the installed layout

When `bin/cantor` finds `../libexec/cantor-bin`, it:

1. finds UCM (`CANTOR_UCM` or the `ucm` on the PATH) and checks that its version is the one in `share/VERSION`; otherwise it exits with status 2 ("cantor X needs UCM Y"). The user does not choose the UCM version: it follows the cantor-build version;
2. on first use copies `share/codebase` to `${XDG_CACHE_HOME:-~/.cache}/cantor/<version>/codebase`, a writable codebase for the frontend (library installs go there; see [rule-libraries](rule-libraries.md));
3. sets `CANTOR_WORKER_BIN`, `CANTOR_LIB_DIR` and `CANTOR_FRONTEND_CODEBASE` unless the caller set them.

The development layout (binaries side by side, variables set by `scripts/e2e.sh`) is unchanged.

## The pin

`version = "<cantor-build version>"` in `cantor.toml` (or `cantor.user.toml`; the user file wins). A different running version is a usage error (status 2) before anything is loaded: `this repository requires cantor-build X (cantor.toml), but this is cantor-build Y`.

## Checks

`scripts/package_test.sh` (part of `scripts/ci.sh`): packages, unpacks into an empty place, runs the e2e cases `hello-basic`, `hello-test` and `hello-config` with the packaged `cantor` (`CANTOR_E2E_BIN`), checks that the frontend codebase was prepared in an empty cache, a wrong version pin, and a wrong UCM version.

## Not done

- A launcher that obtains the pinned version by itself (like Bazel's bazelisk) and a place to publish archives (cantor-gja).
- Archives for other platforms; signing.
- The frontend codebase is the full development codebase (about 20 MB). A smaller one with only what `BUILD.u` needs is possible.
