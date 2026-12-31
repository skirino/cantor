# Releasing cantor

The steps of the owner. Publishing is outward-facing and the signing key is the owner's: neither is done by an agent or CI. **No release has been published, and there is no key or GitHub repository yet.** The design is in [packaging](../design/build-sources/packaging.md#publisher-signatures-cantor-34kc). The packages for `[libs]` are released [to Unison Share](releasing-packages.md).

## Once

1. Make a key with a passphrase and keep it outside the repository:

   ```sh
   ssh-keygen -t ed25519 -f ~/.ssh/cantor-release -C cantor-release
   ```

2. Put the line of `~/.ssh/cantor-release.pub` into `release_keys="..."` of `tools/cantor-launcher.sh` and merge it. Releases packaged from then on require signatures.
3. Make the GitHub repository that holds the releases. It has to be public: the launcher sends no credentials. The source need not be in it.

## One release

On the commit to release, with `tools/ci.sh` passing:

```sh
tools/package.sh                                          # writes dist/
tools/release_sign.sh ~/.ssh/cantor-release <version>     # writes dist/*.sig
gh release create v<version> --repo <owner>/<repo> \
  dist/cantor-<version>-* dist/ucm-<the archive that the .closure names>
```

`dist/` also keeps files of earlier builds: upload only those of this version. Then check from a repository outside this one, with `CANTOR_DIST_URL=https://github.com/<owner>/<repo>/releases/download/v{version}`, that `cantor pin <version>` and a build work.

Then fix what later versions are compared with, and merge it:

1. `git tag v<version>` on the released commit, and put `v<version>` into `test/compat/<version>/roots`. The sources under `test/compat/<version>/` are not edited from then on (expected CLI output may follow the CLI).
2. `tools/api/check.py --update`: the baselines are those of this release.
3. When a later version adds stable names, its consumers go into a directory of its own, `test/compat/<that version>/`.

A published file is not replaced: fix a release by publishing the next version.

## Changing the key

Add the new public key beside the old one in `release_keys`, release, and sign later releases with the new key. Launchers released before that accept only the old one, so keep signing with it for as long as they are to fetch new releases, or tell their users to install the new launcher. After a leak of the key, remove it and publish a new launcher: installed launchers go on trusting it until then.
