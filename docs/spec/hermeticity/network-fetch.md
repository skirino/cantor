# Network fetch and obtaining toolchains

## Purpose and scope

Defines the conventions for Actions that fetch external dependencies (toolchains, packages, environments, etc.), on the premise that ordinary Actions cannot access the network.

## Principles

- The execution environment (sandbox) of an Action normally cannot access the network.
- Whether network access is allowed is declared as the **network access policy** of the `ActionSpec`. An Action that is allowed runs in a sandbox configured to permit network connections.
- "Cannot access the network" means blocking connections to the outside. **Loopback (communication within the same machine) is available regardless of the network access policy.** This is so that a test can start a server and a client within the same machine.
- On platforms that can isolate the network space per Action, it is isolated. On platforms that cannot (macOS), multiple concurrently running Actions may collide by trying to use the same port. This is a known limitation ([supported platforms](../execution/platform.md)). Avoiding port collisions (for example by choosing a free port) is the responsibility of the rule author.
- The network access policy is **included in the Action key**. Actions that differ in whether network access is allowed are not treated as identical.
- External dependencies are fetched by dedicated Actions that declare network fetching. Undeclared fetching from an arbitrary Action is not assumed.

## Two forms of fetch Action

Both of the following forms are accepted.

**(a) Built-in fetch Action**
- The URL and the checksum of the archive to fetch are specified as data. The worker fetches it with its own code and verifies the checksum. If they do not match, the Action fails.
- The checksum covers the downloaded archive itself. A user need not extract the archive in advance in order to write the fetch configuration.
- The fetch result outputs the archive as an Artifact. Extracting the archive can be done by an ordinary Action that does not use the network.

**(b) General command with network allowed**
- An external tool (for example `uv sync`) fetches from the network. Integrity is guaranteed by the mechanism of the tool or the rule, such as lockfile hashes.
- The build system does not require a checksum of the whole output in advance and does not verify the output. Integrity and reproducibility are the responsibility of the rule author. An external Python environment ([ArtifactTree of an external Python environment](../artifacts/external-dependencies.md)) is of this form.

## Obtaining toolchains

A toolchain is obtained as the output of a fetch Action (an Artifact or an extracted ArtifactTree) and is declared as an explicit input of subsequent Actions. This makes the toolchain pin appear as the digest of the input.

A mechanism for obtaining toolchains (a tool responsible for managing tool versions, fetching and extraction) may be used. In that case, the following are satisfied.

- **Version pinning**: the tool version can be pinned. The pin is treated as a reproducible input of the repository.
- **Identity across multiple platforms**: on every [initially supported platform](../execution/platform.md#initial-targets) (macOS arm64, Linux arm64, Linux x86_64), the same tool can be obtained at the same version.
- **Integrity verification**: the checksum of each fetched file is pinned and verified at fetch time. Obtaining that cannot pin and verify checksums (such as pinning only the version, or involving a build from source or the execution of an arbitrary script) is not used for obtaining toolchains.
- **Cache**: the result of obtaining is output as an ArtifactTree and stored in the Action Cache. It is passed to subsequent Actions as a declared input. It does not depend on the state pre-installed on the worker.
- **Obtaining the obtaining mechanism itself**: acquisition of the first executable required by the obtaining mechanism must not depend on an undeclared extraction tool or another command supplied by the [base environment](../execution/platform.md#base-environment). The chain of prerequisites must not be circular.

This obtaining may be done in form (b) above (a general command with network allowed). The integrity verification above must be satisfied in this case too. For candidates for the concrete mechanism, see the [design](../../design/hermeticity/toolchain.md).

### Standard shell tool bundle

The standard toolchain centered on a shell and coreutils is a declared input, not an extension of the [minimal base environment](../execution/platform.md#base-environment). Its acquisition and use satisfy the following requirements on macOS arm64, Linux arm64, and Linux x86_64.

- **Per-platform lock pins**: the repository's `mise.lock` pins the tool version and, for every supported platform, the exact URL and SHA-256 checksum of each fetched file used by the bundle. An entry for one platform must not be substituted for another. A missing platform entry, URL, or checksum is an error rather than permission to use an unpinned or host-provided tool.
- **Verified acquisition**: every fetched file is verified against its pinned SHA-256 checksum before its contents can contribute to the toolchain ArtifactTree. A checksum mismatch is a failed acquisition and produces no usable successful result. The completed bundle is an ArtifactTree output as described above.
- **Cold start and bootstrap**: acquisition must be possible when a worker has only the minimal base environment and no cached bundle. Bootstrap must not require a shell, coreutils, an archive extractor, or any other general command to be preinstalled on the worker, and must not depend on commands from the bundle being acquired. Any auxiliary executable needed to prepare the bundle must itself come through an acyclic chain of declared, pinned inputs. The concrete bootstrap and archive preparation mechanisms are outside this specification.
- **No runtime mise dependency**: `mise.lock` supplies the version and acquisition pins, but acquisition and consumption must not require `mise` to be installed or executed on a worker or inside an Action.
- **Declared, read-only consumption**: an Action using the bundle declares its ArtifactTree as an ordinary input. Its exact pinned content enters the [Action key](../caching/action-cache-identity.md#items-in-the-key) through the resolved input digest. The tree follows the usual [read-only input protection](../execution/action-semantics.md#input-protection-and-writable-locations).
- **Stable command paths**: commands are exposed at fixed paths beneath the tree's canonical input path, or the path of its declared alias. The relative path for a logical command is the same on all three platforms and across bundle revisions, and does not vary with the worker, cache state, or acquisition history. These paths follow the usual [sandbox input-path rules](../execution/action-semantics.md#canonical-repository-relative-paths), and rules address the shell and coreutils through them.
- **No host-command fallback**: a tool available on the worker or host is never used to complete a missing pin, a missing bundle command, or a failed acquisition. The applicable failure is reported instead, in accordance with [input isolation](input-isolation.md).

## Cache

The result of a fetch Action is stored in the [Action Cache](../caching/action-cache-identity.md) by Action key, like other Actions. **Even if the source disappears, the result can be used if it hits the cache.**

## Open questions

- The granularity of allowing the network (full permission, or restriction of destinations).
- How to pass credentials needed for fetching (such as for a private registry), and the relationship to the allowlist of environment variables. At present, secrets must not be specified as values of environment variable settings, because environment variable values enter the ActionSpec and the Action key and are stored in the shared object storage. The expected uses are limited to fetch Actions (network allowed), such as authentication to a private registry or a token for avoiding the GitHub API rate limit. User-facing documents warn against including secrets in inputs. A mechanism will be provided when it becomes necessary.
- Handling of proxies, mirrors, and the parallelism and rate limiting of fetching.
