# Sandbox implementation (macOS, Linux)

Corresponding specs: [input isolation](../../spec/hermeticity/input-isolation.md), [network fetching](../../spec/hermeticity/network-fetch.md), [input protection](../../spec/execution/action-semantics.md#input-protection-and-writable-locations). Implementation: `packages/cantor-internal/60_worker.u`. This is provisional (not final).

## Approach

The worker runs an Action's command under `/usr/bin/sandbox-exec -f <profile>`. The profile is created per Action and deleted after execution. `sandbox-exec` is said to be deprecated, but its operation was confirmed on macOS 26. In an environment without `sandbox-exec` but with `/usr/bin/bwrap` (Linux), it runs with the method in "Linux" below. In an environment with neither, an Action and an external discovery fail, unless `cantor.user.toml` of the repository has `sandbox = "optional"`:

- The build tool then gives every Action the requirement `unsandboxed`. It is in the Action key, so that a result made without isolation is not taken for an isolated one, and a worker without a sandbox runs only an Action that has it. A worker with a sandbox isolates it all the same, and brokers are not asked to match it. Sub-Actions inherit it.
- A discovery that runs without a sandbox adds the same mark to the key of its cache.
- The committed `cantor.toml` cannot set it. Tests simulate a machine without a sandbox with `CANTOR_TEST_NO_SANDBOX=1` (e2e `sandbox-required`, `sandbox-required-discovery`).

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
(deny mach-lookup)
(allow mach-lookup (global-name "com.apple.system.opendirectoryd.libinfo"))
(allow mach-lookup (global-name "com.apple.trustd.agent"))   ; only when the network access policy is true
(deny file-write*)
(allow file-write* (subpath <attempt>) /dev/null etc.)
(deny file-read-data (subpath "/Users") "/private/tmp" "/private/var/folders" "/opt" "/usr/local" "/Volumes")
(allow file-read-data (subpath <attempt>))
(deny file-write* (subpath <input path>))         ; per input
(deny file-write-unlink (literal <parent>))       ; per directory between <attempt> and an input: a renamed parent would take the input from under its rule
(deny network*)                                    ; when the network access policy is false
(allow network* (remote ip "localhost:*") (local ip "localhost:*"))
```

- OS services reached over Mach IPC cannot be looked up, so an Action cannot ask them to act for the user who runs the worker (keychain service, pasteboard and so on). The directory service stays, for user name lookups. With the network, `trustd` too, because programs that verify certificates through the system fail without it; without the network it stays denied, since it can fetch from outside. A program that needs another service fails ([spike](../../development/spikes/macos-volunteer-protection.md)).
- Writes are possible only inside the sandbox directory, and input files cannot be written (including modification, deletion, and rename).
- Reads of undeclared host files are forbidden under user data, temp, `/opt`, `/usr/local`, and volumes. `/usr`, `/bin`, `/System`, and `/Library`, which the OS provides, can be read as the base environment. `file-read-metadata` is allowed (for path resolution).
- By default, the network cannot connect outside, and loopback can be used. If the Action's network policy is true, there is no restriction.
- Pinned environment variables: `TMPDIR=<attempt>/private/tmp` and `HOME=<attempt>/private/home`, outside the sparse repository. `PATH` is not set; `PWD` is the working directory. Early control/snapshot requests use `<attempt>/private/early`, while canonical event paths continue to resolve below `<attempt>/repository`.
- The paths of the executable and the sandbox directory are written as canonical paths (`pwd -P`) (because macOS's temporary directory goes through a symlink).

## Host commands

An Action runs the programs among its inputs, and no program of the host, unless it requires one of two capabilities (`cantor.ActionSpec.requiring`, `dsl.requires`, `"requires"` of external discovery):

- `host-shell`: `/bin/sh` alone (on macOS it starts `/bin/bash` or `/bin/dash`, which are allowed with it).
- `host-commands`: every program of the host.

**What of a macOS host is in the key** (cantor-umyo). The base environment is `macos-<version>-<build>` (`sw_vers`), so every update of the OS, which is what an isolated command can use of it, changes the keys, and machines share results only when they run the same build. Xcode and the Command Line Tools are updated apart from the OS and only an Action of `host-commands` can use them: it has the requirement `macos-developer-tools:<clang>; <ld>; <SDK build>` of the build tool's host. Brokers do not match it; a worker whose own differ fails the Action. Such an Action for macOS can therefore only be built from a macOS build tool. Programs under `/opt` and `/usr/local` are not readable in the sandbox.

The requirement is part of the Action key and of the resolved Action, so declaring and not declaring never share a result. Every worker offers both without advertising them, and brokers are not asked to match them (`cantor.internal.broker.Client.runWithEarly` leaves them out).

- macOS: the profile denies `process-exec*` except below the attempt directory, `/usr/bin/env` (which starts the Action) and, for an Action with early outputs, the programs that publication runs (`/usr/bin/find`, `/bin/cp`).
- Linux: instead of all of `/usr`, the sandbox binds `/usr/lib`, `/usr/lib64`, `/usr/share` and the same few programs.
- A script run by its `#!/bin/sh` line, and a program that calls `system()` or `popen()`, start the host's `/bin/sh`: they need `host-shell`. GNU tar does so to run a compression program (`tar -czf`; extraction works without).
- The processes of target discovery and the wrappers around Unison function Actions still use `/bin/sh`: discovery is not an Action, and function code is pure. Of the host's programs a discovery can run only `/bin/sh`, and only when that runs its script ([external rule process](../language-rules/external-rule-process.md)).

## Linux (bubblewrap)

Implementation: `packages/cantor-internal/60_worker.u` (`cantor.internal.bwrap.args`), `tools/linux-worker/`. The worker runs an Action's command under `/usr/bin/bwrap`.

```text
bwrap --die-with-parent --unshare-pid --unshare-ipc --unshare-uts --cap-drop ALL [--unshare-net]
      --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib64 /lib64
      --ro-bind /etc /etc --dev /dev --proc /proc --tmpfs /tmp
      --bind <attempt/repository> /sandbox --bind <attempt/private> /cantor-action
      --ro-bind <staged input> <staged input>...  --chdir /sandbox --  /usr/bin/env -i ... <argv>
```

- What the Action sees is a new root in which the OS directories (`/usr`, `/etc`) are read-only, the sandbox is writable, the inputs are read-only, and `/tmp`, `/dev`, `/proc` are private. Neither the worker's store nor other Actions' sandboxes are visible (unlike macOS, only what is shown is allowed, rather than an enumerated list of "forbidden directories").
- The Action gets no capability of the worker that would let it mount (cantor-z7di): the container worker runs as root, and an Action with `SYS_ADMIN` could remount its read-only inputs writable, and with them what is mounted from the store. A root worker leaves it `CHOWN`, `DAC_OVERRIDE` and `FOWNER`, so that files behave as for root (GNU tar restores owners and fails otherwise). Only a root worker adds the arguments for that: bubblewrap would grant another worker's Action these capabilities within its user namespace.
- If the policy is false, the network namespace is empty (loopback only). Because it is isolated per Action, there are no loopback port collisions as on macOS.
- Thanks to `--die-with-parent` and the pid namespace, when the worker stops an Action due to cancellation or timeout, the child processes the Action created are stopped too.
- **The Action sees its repository at a fixed path on Linux** (cantor-byxu): `--bind <attempt/repository> /sandbox`, `--chdir /sandbox`, inputs bound read-only below it, `TMPDIR=/cantor-action/tmp`, `HOME=/cantor-action/home`.
  - Early and Function protocol areas are other subdirectories of `/cantor-action`, not repository Artifacts.
  - The random host attempt directory is not visible, so outputs that embed the working directory, `TMPDIR`, or `HOME` do not depend on the worker.
  - The path is `/sandbox`, not `/cantor`, because the container worker lives under `/cantor` and the Action must not see it (checked by `hello-linux`: `03-isolation`, `04-fixed-directory`).
  - macOS cannot provide fixed paths (below).
- **Inputs are placed by cloning** (cantor-f46r): `cantor.internal.cas.copyTo` runs `cp -c` (APFS copy-on-write clone) or `cp --reflink=auto` (Linux) from the local CAS object.
  - A large tree such as a 500 MB toolchain is thus not read and hashed for every Action (it cost +1.3 s before; now nothing measurable).
  - The copy is independent, so writing to it leaves the CAS alone. The local object was verified when stored or fetched; `cantor.internal.cas.get` still verifies on every read, and is used for objects that are not local.
  - Without clone support, `cp` copies, still without hashing.
- **A tree input is duplicated as a whole** (cantor-679o). Writing it entry by entry costs a process each (about 0.5 ms per file on macOS: seconds for a toolchain with a sysroot). The tree is written that way once per store, into `<store>/staged/<digest>` (renamed into place when complete), and each Action gets a copy of that directory: on macOS with one `clonefile(2)` call (`cantor-containment clone-tree`), otherwise with one `cp -R --reflink=auto`.
  - `clonefile(2)` discourages directories because the clone is not atomic against writes to the source. Nothing writes to a prepared tree: Actions get copies, and the sandbox denies them the store.
  - The files of a copy have the times of the prepared tree (clone) or of the copy (`cp`). Neither is part of the input's identity.
  - An Action with a tree of 5000 small files as input took 2.7-3.4 s when written entry by entry ([measurements](../../development/spikes/sub-actions.md#cost-cantor-cjqc)) and 0.62 s with a clone (0.37 s without the tree), most of the difference being the removal of the sandbox (`tools/bench/action_overhead.sh`).

- **Linux mounts large inputs instead of copying them** (cantor-2hzo). A tree input, and a file input of 4 MiB or more, is not placed in the sandbox directory: `bwrap --ro-bind` mounts it from where the store has it (`staged/<digest>`, `staged/<digest>.x` for an executable file, the CAS object otherwise) at the input path. Nothing is written per file or per byte, and the kernel denies writes.
  - Smaller files are copied. A copy of up to 1 MiB takes about 6 ms, which is the cost of starting `cp`; 8 MiB take 94 ms and 64 MiB 1.3 s (arm64, ext4). Mounts are free for ten inputs, but add 0.14 s for 100 and 7 s for 1000, so mounting every file would be slower.
  - Inputs nested in one another are copied. So are the inputs of the built-in Actions, which the worker reads outside the sandbox.
  - A request for a [sub-Action](../execution/sub-actions.md) that names something below a mounted tree is read from the mount's source; a directory around mounted inputs is put together before it is stored.
  - 200 MB in 2000 files: 1.5 to 8 s to copy, about 12 ms to mount.

- **macOS lends clones of trees and executables** (cantor-ixky). macOS checks a newly created executable file on its first run (about 90 ms) and does so one file at a time across the system, so tools cloned anew for every Action cost that every time, and at most about 12 Actions start a second. A clone therefore outlives its Action: it is moved (`rename`) from `<store>/staged-idle/<key>/<slot>/item` to the input path and moved back when the Action is over. It is in one place at a time; a slot without `item` is lent out, and a new clone is made when none is idle.
  - `cantor-containment tree-state` digests the inodes, modes, sizes and times of everything in the clone when it is lent and again before it is taken back. A clone that changed, or whose Action left processes that could not be reaped, is not lent again. The sandbox rules above are what protect inputs; this limits what a gap in them can do to later Actions.
  - Only for sandboxed command Actions, and not for an input that has another input inside it.
  - Hard links to one prepared copy are not used: running several links of one file at once gets a process killed (`SIGKILL`) now and then. Symbolic links would let resolved store paths into outputs.
  - So every Action that runs at the same time as another has a clone of its own, and each new clone is checked once (cantor-p0ir). The check of large libraries is the expensive one: a Rust toolchain (`librustc_driver` and `libLLVM`, about 220 MB) costs about 3 s per clone, and 8 new clones started at once took 28 s. The clones are kept, so this is paid again mainly when more run at once than before, after `gc` removed them, or for another toolchain.
  - Hard links for libraries alone are not used either. They remove most of the cost (8 new clones in about 2 s), but the path macOS reports for a library with several links may be that of another link. rustc finds its sysroot from the path of `librustc_driver`: with concurrent clones it named another clone's directory in 67 of 3111 runs, and 6 of 11894 compilations failed to find one.

### Linux worker on macOS (container)

- The platform is **Linux arm64** (runs natively in containers on Apple silicon). Emulated x86_64 is not treated as Linux x86_64 ([supported platforms](../../spec/execution/platform.md)).
- Two images, built by `tools/linux-worker/build.sh`:
  - **base** (`cantor-base:current`): Debian pinned by digest, bubblewrap, ucm, and the tools that Actions may use from the host (git, the C toolchain: gcc, g++, make). Tools have to be here and not in the worker image, which is not part of Action keys. Its image id identifies the base environment (part of the platform id and Action key). It is rebuilt only when its Dockerfile changes (the Dockerfile hash is an image label), because BuildKit gives every build a new id, which would turn every Linux Action Cache entry into a miss.
  - **worker** (`cantor-worker:current`): the base plus the Linux `cantor-worker`, rebuilt on every run from the current sources; Linux Actions stay `[cached]` across rebuilds (cantor-q8od). The executable is `bundle`d inside the container with the Linux UCM (the codebase is streamed in as a tar).
- A repository can instead name published images by digest ([images on several machines](../execution/volunteer-workers.md#images-on-several-machines)); the base digest then identifies the base environment.
- With `--platform linux-arm64`, the build tool starts `-j N` workers (`docker run --rm --init <sandbox options> -v <store>:<store> --add-host host.docker.internal:host-gateway ... /cantor/cantor-worker`). The sandbox options are what bubblewrap needs inside the worker ([below](#privileges-of-the-worker-container)). The broker listens on 127.0.0.1 on the macOS side, and the container connects through `host.docker.internal`.
- **The store is placed (under) the home directory.** colima shares only the home directory with the VM (`/private/tmp` and the like are not shared and are visible only inside the container). Therefore, before starting, it checks whether the store is visible from the container, and if not, it fails with an error prompting the user to specify `CANTOR_STORE`.
- Verification: `tools/test/linux_worker_test.sh` runs the unit tests for tree, mode, worker, and sandbox on Linux (the pinned tree digest is the same as on macOS). The e2e `hello-linux` runs with `CANTOR_E2E_LINUX=1`.

### Privileges of the worker container

The worker is a trusted process; Actions are isolated by the bubblewrap inside it. The container is not `--privileged` (cantor-f5ir): `cantor.internal.container.sandboxOptions` gives it what bubblewrap needs, measured on colima (Ubuntu 24.04 VM, Docker 28.4).

| Option | Why |
|---|---|
| `--cap-drop ALL --cap-add SYS_ADMIN` | creating namespaces and mounting |
| `--cap-add NET_ADMIN` | setting up loopback in the empty network namespace |
| `--cap-add CHOWN`, `DAC_OVERRIDE`, `FOWNER` | files behave as for root, for the worker and its Actions |
| `--security-opt seccomp=<lib>/linux-worker-seccomp.json` | Docker's profile denies `pivot_root` even with `SYS_ADMIN` |
| `--security-opt apparmor=unconfined` | Docker's default AppArmor profile denies mounting |

- The seccomp profile is [moby/profiles](https://github.com/moby/profiles) `seccomp/default.json` at commit `9ee3204f0d0cfa19ca2c6a7b0fcf5a2b353954ae` (Apache License 2.0) with one entry added at the end, which allows `pivot_root` with `SYS_ADMIN`. To update it, take the newer file and add the entry again.
- Residual: the worker has no AppArmor confinement (a profile of our own would have to be loaded as root in the VM), and `SYS_ADMIN` is broad, so this is not a boundary against a hostile worker. Compared with `--privileged`, the devices of the VM are not exposed, seccomp stays in effect and the other capabilities are gone.
- Unprivileged user namespaces instead of capabilities did not work in this VM (`setting up uid map: Permission denied`). Other Docker hosts than colima have not been tried.

## Known limitations

- **At most 5000 inputs per Action and sub-Action** (a tree is one). Each is a rule of the profile: `sandbox-exec` compiles them in time that grows with the square of their number (about 3 s for 4000, 14 s for 8000) and refuses a profile somewhere past 6000. More fail at once with a message that says to use a tree input. The same limit on Linux keeps a repository from building on one platform only.
Reviewed in cantor-woa: each is either fixed, inherent to the platform, or tracked.

- **The Linux sandbox is verified mainly with the container worker on macOS** (Linux arm64, `hello-linux`). On a native Linux x86_64 host, `tools/test/volunteer_linux_test.sh` was run once with the published form of the images (2 CPUs, 951 MB): volunteer containers ran shell Actions. The other Linux checks have not been run there, and an emulated x86_64 container is not a native platform. Tracked in cantor-f61e.
- **On macOS, the `TMPDIR` path differs per worker** (`<store>/sandbox/<random>/private/tmp`). macOS has no mount namespace and `sandbox-exec` cannot fix a path. Rules keep such paths out of outputs (relative paths, `-ffile-prefix-map` and similar, `PATH`-independent tools), as the spec says. On Linux the paths are fixed (see above).
- **On macOS, the network space cannot be isolated.** Inherent to `sandbox-exec` (it filters, it does not virtualise). Loopback ports are shared among Actions running at the same time: a test that listens on a port must choose a free one ([network fetching](../../spec/hermeticity/network-fetch.md)); the e2e case `hello-sandbox` uses a fixed port only because it is the only case that does. On Linux the network namespace is per Action.
- Read prohibition is limited to under the enumerated directories. Reads elsewhere (for example `/var`, `/etc`, `/Applications`) are not prohibited. The extent of the base environment (what the OS provides) has not yet been strictly defined.
- `sandbox-exec` is deprecated. It may become unusable in a future macOS. Investigation of successors: [spike](../../development/spikes/macos-sandbox-successors.md) (there is currently no usable successor, so we continue with it).
