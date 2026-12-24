# Sandbox implementation (macOS, Linux)

Corresponding specs: [input isolation](../../spec/hermeticity/input-isolation.md), [network fetching](../../spec/hermeticity/network-fetch.md), [input protection](../../spec/execution/action-semantics.md#input-protection-and-writable-locations). Implementation: `src/60_worker.u`. This is provisional (not final).

## Approach

The worker runs an Action's command under `/usr/bin/sandbox-exec -f <profile>`. The profile is created per Action and deleted after execution. `sandbox-exec` is said to be deprecated, but its operation was confirmed on macOS 26. In an environment without `sandbox-exec` but with `/usr/bin/bwrap` (Linux), it runs with the method in "Linux" below. In an environment with neither, it runs without isolation.

```text
/bin/sh -c 'cd "$1"; shift; exec "$@"' sh <attempt/repository> /usr/bin/sandbox-exec -f <profile> /usr/bin/env -i <declared environment variables> <argv...>
```

- The `cd` is done first because it is done outside the sandbox. If `cd` were done inside the sandbox, the cwd at startup (the worker's cwd, under a directory whose reads are forbidden) could not be obtained, and the shell would print a warning.

## Sparse canonical repository layout

The worker realization target is an attempt-local `repository/` containing exactly the resolved
canonical input entries and declared output locations, plus a sibling `private/` for temporary,
home, and Function protocol data. It never binds or copies the user's repository as a convenience
parent. Parent directories are synthesized from the canonical input map and expose no undeclared
siblings. Sources and generated files can therefore share a directory without merging repository
snapshots, while input trees remain disjoint by the graph-validation rule. Outputs are collected at
the same canonical paths and returned with those paths in `ActionResult`.

On Linux the repository is bound at `/sandbox` and the private area has a separate fixed location;
the container passes the same `ResolvedAction` to this worker and mounts no host source tree. Remote
workers fetch only map entries from their configured CAS. macOS uses the attempt-local repository as
cwd while retaining its existing base-environment allowances. The full pseudocode and Function
staging boundary are in [sparse worker realization](../artifacts/canonical-paths.md#sparse-worker-realization).
Read-only mounts, profiles, and verified clone/copy staging are alternative protection mechanisms,
not alternative Artifact namespaces.

## profile

```text
(version 1)
(allow default)
(deny file-write*)
(allow file-write* (subpath <attempt>) /dev/null etc.)
(deny file-read-data (subpath "/Users") "/private/tmp" "/private/var/folders" "/opt" "/usr/local" "/Volumes")
(allow file-read-data (subpath <attempt>))
(deny file-write* (subpath <input path>))         ; per input
(deny network*)                                    ; when the network access policy is false
(allow network* (remote ip "localhost:*") (local ip "localhost:*"))
```

- Writes are possible only inside the sandbox directory, and input files cannot be written (including modification, deletion, and rename).
- Reads of undeclared host files are forbidden under user data, temp, `/opt`, `/usr/local`, and volumes. `/usr`, `/bin`, `/System`, and `/Library`, which the OS provides, can be read as the base environment. `file-read-metadata` is allowed (for path resolution).
- By default, the network cannot connect outside, and loopback can be used. If the Action's network policy is true, there is no restriction.
- Pinned environment variables: `TMPDIR=<attempt>/private/tmp` and `HOME=<attempt>/private/home`, outside the sparse repository. `PATH` is not set. Early control/snapshot requests use `<attempt>/private/early`, while canonical event paths continue to resolve below `<attempt>/repository`.
- The paths of the executable and the sandbox directory are written as canonical paths (`pwd -P`) (because macOS's temporary directory goes through a symlink).

## Linux (bubblewrap)

Implementation: `src/60_worker.u` (`cantor.internal.bwrap.args`), `tools/linux-worker/`. The worker runs an Action's command under `/usr/bin/bwrap`.

```text
bwrap --die-with-parent --unshare-pid --unshare-ipc --unshare-uts [--unshare-net]
      --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib64 /lib64
      --ro-bind /etc /etc --dev /dev --proc /proc --tmpfs /tmp
      --bind <attempt/repository> /sandbox --bind <attempt/private> /cantor-action
      --ro-bind <staged input> <staged input>...  --chdir /sandbox --  /usr/bin/env -i ... <argv>
```

- What the Action sees is a new root in which the OS directories (`/usr`, `/etc`) are read-only, the sandbox is writable, the inputs are read-only, and `/tmp`, `/dev`, `/proc` are private. Neither the worker's store nor other Actions' sandboxes are visible (unlike macOS, only what is shown is allowed, rather than an enumerated list of "forbidden directories").
- If the policy is false, the network namespace is empty (loopback only). Because it is isolated per Action, there are no loopback port collisions as on macOS.
- Thanks to `--die-with-parent` and the pid namespace, when the worker stops an Action due to cancellation or timeout, the child processes the Action created are stopped too.
- **The Action sees its repository at a fixed path on Linux** (cantor-byxu): `--bind <attempt/repository> /sandbox`, `--chdir /sandbox`, the resolved inputs bound read-only below it, and `TMPDIR=/cantor-action/tmp`, `HOME=/cantor-action/home`. Early and Function protocol areas are other subdirectories of `/cantor-action`; they are not repository Artifacts. The host attempt directory (a random path inside the store) is not visible, so outputs that embed the working directory, `TMPDIR` or `HOME` do not depend on the worker or its store. The repository is `/sandbox`, not `/cantor`, because the container worker lives under `/cantor` and the Action must not see it; `/cantor-action` is a separate Action-local tree (`hello-linux` checks the worker boundary: `03-isolation`, `04-fixed-directory`). macOS cannot provide these fixed paths (below).
- **Inputs are placed by cloning** (cantor-f46r): `cantor.internal.cas.copyTo` runs `cp -c` (macOS, a copy-on-write clone on APFS) or `cp --reflink=auto` (Linux) from the local CAS object to the sandbox path, so a large input tree such as a toolchain (500 MB) is not read into memory and hashed again for every Action (measured: +1.3 s per Action before, no measurable cost after). The copy is an independent file (a write to it leaves the CAS alone); the local object was verified when it was stored or fetched (`docs/spec/storage/cas.md`: verification is at those boundaries), while `cantor.internal.cas.get` still verifies on every read. An object that is not local goes through `cas.get` (fetch and verify). Where the file system has no clones, `cp` copies, which is still without the hash.

### Linux worker on macOS (container)

- The platform is **Linux arm64** (runs natively in containers on Apple silicon). Emulated x86_64 is not treated as Linux x86_64 ([supported platforms](../../spec/execution/platform.md)).
- Two images: **base** (`cantor-linux-base:current`: Debian pinned by digest + bubblewrap + ucm. The image id is the identifier of the base environment and goes into the platform id and the Action key) and **worker** (`cantor-linux-worker:current`: the base plus the Linux `cantor-worker`). They are built with `tools/linux-worker/build.sh`. The base image is rebuilt only when its Dockerfile changes (the hash of the Dockerfile is a label of the image): BuildKit gives an image a new id on every build, even with every layer cached, and the id is part of the platform id, so rebuilding it each time would make every Linux result in the Action Cache a miss. The worker image is rebuilt on every run (it holds the worker built from the current sources); a Linux Action stays `[cached]` across that (cantor-q8od). The worker's executable is `bundle`d from the development codebase with the (Linux) UCM inside the container (the codebase is passed by streaming a tar).
- With `--platform linux-arm64`, the build tool starts `-j N` workers (`docker run --rm --init --privileged -v <store>:<store> --add-host host.docker.internal:host-gateway ... /cantor/cantor-worker`). `--privileged` is needed because bubblewrap creates namespaces inside the worker (the worker is a trusted process, and Actions are isolated by the bubblewrap inside it). The broker listens on 127.0.0.1 on the macOS side, and the container connects through `host.docker.internal`.
- **The store is placed (under) the home directory.** colima shares only the home directory with the VM (`/private/tmp` and the like are not shared and are visible only inside the container). Therefore, before starting, it checks whether the store is visible from the container, and if not, it fails with an error prompting the user to specify `CANTOR_STORE`.
- Verification: `tools/test/linux_worker_test.sh` runs the unit tests for tree, mode, worker, and sandbox on Linux (the pinned tree digest is the same as on macOS). The e2e `hello-linux` runs with `CANTOR_E2E_LINUX=1`.

## Known limitations

Reviewed in cantor-woa: each is either fixed, inherent to the platform, or tracked.

- **The Linux sandbox was verified only with the container worker on macOS** (Linux arm64, `hello-linux`). It has not been verified on a Linux x86_64 host: no such host is available to the development environment, and an emulated x86_64 container is not a native platform (and the bundle of the worker is built for the host architecture). Tracked in cantor-xod (an optional Linux job in CI), which is where it will be checked.
- **On macOS, the `TMPDIR` path differs per worker** (`<store>/sandbox/<random>/private/tmp`). Inherent: macOS has no mount namespace, and `sandbox-exec` cannot give a directory a fixed path. A stable name inside the store would still differ per worker, so it is not attempted. Mitigation, which the spec now says: a rule must keep such paths out of outputs (relative paths, `-ffile-prefix-map` and similar options, `PATH`-independent tools); on Linux the Action sees the fixed repository `/sandbox` and private `/cantor-action` (see the Linux section).
- **On macOS, the network space cannot be isolated.** Inherent to `sandbox-exec` (it filters, it does not virtualise). Loopback ports are shared among Actions running at the same time: a test that listens on a port must choose a free one ([network fetching](../../spec/hermeticity/network-fetch.md)); the e2e case `hello-sandbox` uses a fixed port only because it is the only case that does. On Linux the network namespace is per Action.
- Read prohibition is limited to under the enumerated directories. Reads elsewhere (for example `/var`, `/etc`, `/Applications`) are not prohibited. The extent of the base environment (what the OS provides) has not yet been strictly defined.
- `sandbox-exec` is deprecated. It may become unusable in a future macOS. Investigation of successors: [spike](../../development/spikes/macos-sandbox-successors.md) (there is currently no usable successor, so we continue with it).
