# Approach to obtaining toolchains

Corresponding specs: [Network fetching and obtaining toolchains](../../spec/hermeticity/network-fetch.md), [base environment](../../spec/execution/platform.md#base-environment).
Requirements satisfied: version pinning, identity across multiple platforms, integrity verification by checksum, caching as an ArtifactTree.

## First candidate: mise

**Outcome of the investigation (cantor-94x):** mise's lockfile is used as the pin (URL and SHA-256 per platform) and the files are fetched by the built-in fetch Action; mise is not run on a worker. See [fetch](fetch.md#toolchains-pinned-by-miselock). The rest of this section is the original plan (running `mise install` in a fetch Action), kept for the cases that need it.

[mise](https://mise.jdx.dev/) is the first candidate for the mechanism for obtaining toolchains. It has not been decided that cantor presupposes mise; it will be tried and evaluated.

### Usage

- Run `mise install` inside a fetch Action, as a generic command with network fetching allowed (form (b) of the spec).
- The result is output as an ArtifactTree of the installed tools and stored in the Action Cache. It is passed to subsequent Actions as a declared input.
- The key includes the mise version, the tool version, the platform, and the relevant part of the lockfile.
- Versions are pinned with mise's lockfile (`mise.lock`).

### Constraints

Retaining an engine or worker does not create a second toolchain identity or an ambient installation
shortcut. The [resident engine design](../planning/resident-engine.md#retained-value-forms-and-identities)
keeps compiled/discovery values under their existing identities, and local workers consume the same pinned
ArtifactTrees and base-environment identities as fresh workers. Engine authentication covers the complete
offered/chosen protocol and expected/actual release identities in its transcript; it cannot negotiate a
downgrade, select an ambient executable, or transfer retained state after a timeout.

- Use only sources whose URL and checksum can be recorded in the lockfile. In the range investigated, the aqua, github, gitlab, forgejo, http, and s3 backends record per-platform URLs and checksums (provided by the source, or computed by mise). The cargo, go, gem, and asdf backends record only versions, so they are not used.
- Record the entries for all supported platforms (macOS arm64, Linux arm64, Linux x86_64) in the lockfile (`mise lock --platform`).
- Run in strict mode (`--locked`), and do not allow obtaining tools that are not in the lockfile.
- Do not use sources that build from source or run arbitrary scripts (such as asdf plugins).

### Obtaining the mechanism itself

mise itself is published on GitHub releases as per-platform binaries. There are single binaries and tar.gz / tar.zst archives. For Linux, there is a static musl build that does not need glibc. A single binary needs no unpacking and can be obtained with the built-in fetch Action (fetching with a specified checksum). Using the musl build avoids dependence on the glibc version of the Linux base environment.

### Points that need confirmation

This includes cautions found in the investigation.

- There is a report that even in strict mode, the aqua backend calls the GitHub API for release information. Confirm that the fetch Action can use the network and that the API calls do not affect the result.
- There is a report that some checksums in the lockfile were obtained from an external service without actually downloading the file. Those checksums are verified after download. Confirm whether this behavior is sufficient for integrity verification.
- There is a report (in the version investigated) of a problem where updating the lockfile leaves stale URLs and checksums for old platforms. In the lockfile update procedure, confirm that the records for all platforms match the new version.
- An installed tool must work at `<sandbox>/<declaring package>/<declared output path>` (or subpaths below that tree root). The build does not offer arbitrary per-consumer relocation. If a rule genuinely needs a second package-owned root, it declares a pure alias retaining the complete tree and original producer, and consumes that canonical alias path. Neither form gives the tool its original upstream installation path, so sources with embedded absolute paths still require relocation or an explicitly configured replacement prefix. Confirm representative archives under this canonical layout and on every base environment; a remote worker adds no host installation or toolchain root.
- How to represent the identifier of the macOS base environment.

References: [Lockfile (mise.lock)](https://mise.jdx.dev/dev-tools/mise-lock.html), [Installing mise](https://mise.jdx.dev/installing-mise.html).
