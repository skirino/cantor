# Packaging and the version pin: design

Corresponding spec: [Pinning the cantor-build version](../../spec/build-sources/settings.md#pinning-the-cantor-build-version)

Requirement satisfied: a user can use cantor without the development scripts; a repository can require the cantor-build version it needs; the UCM version follows the cantor-build version.

The planned replacement of the host UCM, the same-origin checksum and the shared frontend codebase is in [managed dependencies](managed-dependencies.md). This document describes what is implemented.

## Archive (`tools/package.sh`)

`dist/cantor-<version>-<os>-<arch>.tar.gz`:

```text
cantor-<version>/bin/cantor          the launcher (tools/cantor-launcher.sh)
cantor-<version>/libexec/            cantor-bin, cantor-client, cantor-engine, cantor-broker, cantor-worker (Unison bundles)
                                     (cantor-client: what a command that uses the resident engine runs; cantor-bin.sha256 beside cantor-bin)
cantor-<version>/lib/<package>/*.u   the library sources (their content is part of the BUILD.u bundle cache key)
cantor-<version>/share/codebase/     the UCM codebase with the cantor definitions (the frontend codebase)
cantor-<version>/share/VERSION       "cantor <version>" and "ucm <version>"
```

The version is `cantor.internal.version` in `packages/cantor-internal/00_smoke.u`. Only the platform it was built on is included (a macOS arm64 archive does not run on Linux).

### Resident engine entry point (not implemented)

`cantor-engine` is the internal resident evaluator/service selected by
[the resident engine design](../planning/resident-engine.md#routing-packaging-and-current-gaps). The CLI
launcher resolves that sibling from the same verified installation, never from an unrelated executable on
`PATH`, and it supplies the selected UCM/runtime and frontend identities explicitly. No system-wide daemon,
root service or install-time repository registration is introduced. Development and packaged layouts use
the same side-by-side executables. Startup/connection timeout does not authorize the launcher to unlink an
incumbent socket or launch a second owner for the same key; it reports the
[ownership/quarantine failure](../planning/resident-engine.md#runtime-records-startup-and-discovery), and
explicit non-resident operation remains available. Package tests also exercise the credential-free
first exchange and pre-request mutual authentication using the packaged CLI/engine pair. The current
package scripts and archive tests still have to gain this entry point and its startup/non-resident
coverage.

## Launcher in the installed layout

When `bin/cantor` finds `../libexec/cantor-bin`, it:

1. finds UCM (`CANTOR_UCM` or the `ucm` on the PATH) and checks that its release token (`release/2.0.2` in `ucm version: release/2.0.2 (...)`) is the non-empty, comma-and-whitespace-free one in `share/VERSION`; otherwise it exits with status 2 ("cantor X needs UCM Y"). The user does not choose the UCM version: it follows the cantor-build version;
2. exports that validated token as `CANTOR_UCM_RELEASE`, replacing any inherited value. Function publication and execution consume this build metadata and do not probe for UCM on `PATH` to reconstruct it;
3. on first use copies `share/codebase` to `${XDG_CACHE_HOME:-~/.cache}/cantor/<version>/codebase`, a writable codebase for the frontend (library installs go there; see [rule-libraries](rule-libraries.md));
4. sets `CANTOR_WORKER_BIN`, `CANTOR_LIB_DIR` and `CANTOR_FRONTEND_CODEBASE` unless the caller set them.

`tools/package.sh` takes the release from `tools/dev.sh`'s `.ucm-release` sidecar for the exact bundles being packaged. `tools/dev.sh` validates and captures the token during `build`, includes it in the build stamp so a UCM change rebuilds the bundles, exports it to unit tests, and writes it to `<dev>/bin/.ucm-release`. The development launcher and integration scripts read this file; no execution-time UCM discovery supplies runtime identity. A missing sidecar or variable does not prevent non-Function builds and tests.

## The pin

`version = "<cantor-build version>"` in `cantor.toml` (`cantor.user.toml` may only repeat it). A different running version is a usage error (status 2) before anything is loaded: `this repository requires cantor-build X (cantor.toml), but this is cantor-build Y`.

## Checks

`tools/test/package_test.sh` (part of `tools/ci.sh`): packages, unpacks into an empty place, runs the e2e case `hello-basic` with the packaged `cantor` (`CANTOR_E2E_BIN`), checks that the frontend codebase was prepared in an empty cache, a wrong version pin, and a wrong UCM version.

## Not done

- Creating the GitHub repository of the releases; no release has been published.
- Archives for other platforms.
- The frontend codebase is the full development codebase (about 20 MB). A smaller one with only what `BUILD.u` needs is possible.

## Closure pin (`[closure]`, cantor-m5ds)

A repository that commits the digest of a release's closure record runs exactly that release ([managed dependencies](managed-dependencies.md#selection-and-verification)).

- `tools/package.sh` writes `cantor-<version>-<platform>.closure` (platform as `cantor` names it, e.g. `macos-arm64`) next to the archive: the archive's name and SHA-256, the UCM release, the action / broker / discovery format versions, and the SHA-256 of every file of the archive. It is published with the archive under `CANTOR_DIST_URL`.
- `cantor pin <version>` fetches the records and writes `version` and `[closure]` into `cantor.toml`.
- With a `[closure]` table, the launcher installs the release into `~/.cache/cantor/closures/<digest>/`, checking the record against the pin, then the archive and files against the record, and renaming once.
  - `bin/`, `libexec/`, and `lib/` are checked on every start, and `share/` when the codebase is copied into `work/`; anything that does not match is moved aside.
  - The environment cannot replace the executables, library sources, or codebase.
  - A missing platform entry, a mismatched record or archive, or no source for a missing release is an error.
- The engine refuses a repository with `[closure]` unless the launcher says it runs the pinned release (`CANTOR_CLOSURE_DIGEST`). This stops mistakes, not someone who sets the variable.
- UCM is a member (cantor-21yw): `package.sh` packs the installation of the UCM that compiled the bundles as `ucm-<release>-<platform>-<digest>.tar.gz`, published under `CANTOR_DIST_URL` like the release; the record names it and lists its files. The launcher installs it beside the release, verifies every file on each start (with `openssl`, about a quarter of a second) and uses no other UCM for a pinned repository.
- Not part of the closure yet: the record does not list the managed namespace hashes (the codebase is covered by the archive digest only until UCM writes its working copy); The first `cantor pin` verifies the [publisher's signature](#publisher-signatures-cantor-34kc) of each record.

## Obtaining the pinned version (cantor-gja)

When a repository pins another version (`version = "x"` in the `cantor.toml` of its root), the installed launcher runs that version instead of failing, like bazelisk:

1. it finds the pin by walking up from the working directory to the first `cantor.toml`; a pin equal to its own version, or no pin, changes nothing;
2. it looks for `${XDG_CACHE_HOME:-~/.cache}/cantor/dist/<version>-<os>-<arch>/cantor-<version>/bin/cantor`; when that is missing it downloads `cantor-<version>-<os>-<arch>.tar.gz` and `.sha256` from **`CANTOR_DIST_URL`** (an `https://` or `file://` base; without it the launcher exits with status 2 and says what to set), checks the SHA-256, unpacks into a temporary directory and moves it into place; a download whose checksum does not match is refused and nothing is installed;
3. it runs that launcher with `CANTOR_NO_FETCH=1`: if the pin still differs there (a release that does not know its own version), the program ends with its own "requires cantor-build x" error instead of looping.

`CANTOR_NO_FETCH=1` also turns the lookup off for a build tool that must run as it is. The development layout (binaries side by side) never fetches.

**Publishing** (cantor-rnow). Releases are published as **GitHub releases**, one per version with the tag `v<version>`, and users set `CANTOR_DIST_URL=https://github.com/<owner>/<repo>/releases/download/v{version}`: the launcher replaces `{version}` by the version it is after. A URL without it (`file://`, a bucket, a static host) holds all releases in one place. The first platform is macOS arm64. The repository on GitHub does not exist yet. The packages that repositories list under `[libs]` are released to Unison Share instead ([releasing packages](../../development/releasing-packages.md)); the engine and the managed libraries are in the archive. The steps of the owner are in [releasing cantor](../../development/releasing-cantor.md). `tools/test/launcher_test.sh` tests fetching without a network.

Not done: a default `CANTOR_DIST_URL`, a download progress display, an automatic `latest`.

## Publisher signatures (cantor-34kc)

The digests a repository commits bind the content from then on. Signatures cover what is taken before there is a digest:

| Fetch | Signed file | Also required of the signed content |
|---|---|---|
| `cantor pin <version>` | each closure record (`.closure.sig`), which names the archive and UCM by digest | its `cantor` and `platform` lines are the ones asked for |
| another `version` without `[closure]` | the checksum file (`.tar.gz.sha256.sig`) | it names the archive asked for |

The second column of checks is what keeps a validly signed file of another release from being served in its place. A missing or wrong signature is an error and nothing is written or installed. A start from a pinned or already downloaded release verifies no signature.

- **Format**: `ssh-keygen -Y sign` / `-Y verify` with the namespace `cantor-release` (ed25519). OpenSSH is on macOS; a minimal Linux needs `openssh-client`, only for these two fetches.
- **Keys**: `release_keys` in `tools/cantor-launcher.sh`, one public key per line, so that an old and a new key overlap in a rotation. `CANTOR_RELEASE_KEYS=<file>` replaces them for a distribution of one's own. They are never read from `cantor.toml`, which also chooses the release.
- **Until the owner has added a key** the list is empty and signatures are not checked.
- The first launcher is trusted as it was installed: signatures do not help with that.

Alternatives not taken: minisign (one more program for every user), Sigstore / GitHub attestations (need `cosign` or `gh` and tie verification to a service), signing inside the launcher with `openssl` (the macOS one is LibreSSL; its ed25519 support was not relied on).

## Closure pin (`[closure]`, cantor-m5ds)

A repository that commits the digest of a release's closure record runs exactly that release ([managed dependencies](managed-dependencies.md#selection-and-verification)).

- `tools/package.sh` writes `cantor-<version>-<platform>.closure` (platform as `cantor` names it, e.g. `macos-arm64`) next to the archive: the archive's name and SHA-256, the UCM release, the action / broker / discovery format versions, and the SHA-256 of every file of the archive. It is published with the archive under `CANTOR_DIST_URL`.
- `cantor pin <version>` fetches the records and writes `version` and `[closure]` into `cantor.toml`.
- With a `[closure]` table, the launcher installs the release into `~/.cache/cantor/closures/<digest>/`, checking the record against the pin, then the archive and files against the record, and renaming once.
  - `bin/`, `libexec/`, and `lib/` are checked on every start, and `share/` when the codebase is copied into `work/`; anything that does not match is moved aside.
  - The environment cannot replace the executables, library sources, or codebase.
  - A missing platform entry, a mismatched record or archive, or no source for a missing release is an error.
- The engine refuses a repository with `[closure]` unless the launcher says it runs the pinned release (`CANTOR_CLOSURE_DIGEST`). This stops mistakes, not someone who sets the variable.
- UCM is a member (cantor-21yw): `package.sh` packs the installation of the UCM that compiled the bundles as `ucm-<release>-<platform>-<digest>.tar.gz`, published under `CANTOR_DIST_URL` like the release; the record names it and lists its files. The launcher installs it beside the release, verifies every file on each start (with `openssl`, about a quarter of a second) and uses no other UCM for a pinned repository.
- Not part of the closure yet: the record does not list the managed namespace hashes (the codebase is covered by the archive digest only until UCM writes its working copy); The first `cantor pin` verifies the [publisher's signature](#publisher-signatures-cantor-34kc) of each record.

## Obtaining the pinned version (cantor-gja)

When a repository pins another version (`version = "x"` in the `cantor.toml` of its root), the installed launcher runs that version instead of failing, like bazelisk:

1. it finds the pin by walking up from the working directory to the first `cantor.toml`; a pin equal to its own version, or no pin, changes nothing;
2. it looks for `${XDG_CACHE_HOME:-~/.cache}/cantor/dist/<version>-<os>-<arch>/cantor-<version>/bin/cantor`; when that is missing it downloads `cantor-<version>-<os>-<arch>.tar.gz` and `.sha256` from **`CANTOR_DIST_URL`** (an `https://` or `file://` base; without it the launcher exits with status 2 and says what to set), checks the SHA-256, unpacks into a temporary directory and moves it into place; a download whose checksum does not match is refused and nothing is installed;
3. it runs that launcher with `CANTOR_NO_FETCH=1`: if the pin still differs there (a release that does not know its own version), the program ends with its own "requires cantor-build x" error instead of looping.

`CANTOR_NO_FETCH=1` also turns the lookup off for a build tool that must run as it is. The development layout (binaries side by side) never fetches.

**Publishing.** `tools/package.sh` writes `dist/cantor-<version>-<os>-<arch>.tar.gz` and its `.sha256`. Publishing means putting both, for every platform, under one URL prefix that users set as `CANTOR_DIST_URL`: a GitHub release (`gh release upload v<version> dist/*`), an R2 or S3 bucket (`aws s3 cp dist/ s3://bucket/cantor/ --recursive`; the bucket of `tools/deploy/cloudflare/` can serve it), or any static host. There is no official place yet. `tools/test/launcher_test.sh` tests this without a network (`file://` source, cache hit, wrong checksum, no source).

Not done: signatures (the checksum travels with the archive, so it guards against a corrupt download, not against a compromised host: pin the checksum in the repository or sign the files when that matters), a download progress display, an automatic `latest`.
