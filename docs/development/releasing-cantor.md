# Releasing cantor

The steps of the owner. Publishing is outward-facing and the signing key is the owner's: neither is done by an agent or CI. **No release has been published yet.** The design is in [packaging](../design/build-sources/packaging.md#publisher-signatures-cantor-34kc). The packages for `[libs]` are released [to Unison Share](releasing-packages.md).

## Keys and repository

- Releases are signed with the key whose public half is in `release_keys` of `tools/cantor-launcher.sh`. The private key is kept outside the repository, with a passphrase.
- Releases are GitHub releases of `skirino/cantor`. The repository is public: the launcher sends no credentials.

## One release

Everything that is published for a version (the archives, the [images](../design/execution/volunteer-workers.md#images-on-several-machines) and the [packages](releasing-packages.md)) is made from one commit, on which `tools/ci.sh` passes. Check it out and:

```sh
tools/package.sh                                          # macOS arm64; writes dist/
tools/package_linux.sh                                    # Linux arm64 and x86_64, into the same dist/
tools/release_sign.sh ~/.ssh/cantor-release <version>     # writes dist/*.sig
```

`tools/package_linux.sh` needs Docker that runs both architectures with enough memory for UCM (on Apple silicon: colima with `--vz-rosetta`, 12 GiB was used), and the UCM directories for Linux in `CANTOR_LINUX_UCM_DIR` (arm64) and `CANTOR_LINUX_X86_64_UCM_DIR` (amd64). It does not check the x86_64 archive under emulation: copy `dist/` to an x86_64 host with Docker and run `tools/test/package_linux_smoke.sh <dist> amd64` there.

Then publish, in this order, since what is on Share cannot be taken back:

1. The images: `CANTOR_PUBLISH_TAG=<version> tools/linux-worker/publish.sh ghcr.io/<owner>`.
2. The [packages](releasing-packages.md).
3. The tag and the GitHub release:

   ```sh
   git push origin main v<version>
   gh release create v<version> --repo skirino/cantor --verify-tag \
     dist/cantor-<version>-* dist/<each ucm archive that a .closure names>
   ```

`dist/` also keeps files of earlier builds: upload only those of this version. Then check from a repository outside this one, with `CANTOR_DIST_URL=https://github.com/<owner>/<repo>/releases/download/v{version}`, that `cantor pin <version>` and a build work.

Then fix what later versions are compared with, and merge it:

1. `git tag v<version>` on the released commit (before publishing), and put `v<version>` into `test/compat/<version>/roots`. The sources under `test/compat/<version>/` are not edited from then on (expected CLI output may follow the CLI).
2. `tools/api/check.py --update`: the baselines are those of this release.
3. When a later version adds stable names, its consumers go into a directory of its own, `test/compat/<that version>/`.

A published file is not replaced: fix a release by publishing the next version.

## Changing the key

Add the new public key beside the old one in `release_keys`, release, and sign later releases with the new key. Launchers released before that accept only the old one, so keep signing with it for as long as they are to fetch new releases, or tell their users to install the new launcher. After a leak of the key, remove it and publish a new launcher: installed launchers go on trusting it until then.
