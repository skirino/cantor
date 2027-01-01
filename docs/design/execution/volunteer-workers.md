# Developer machines as volunteer workers

Corresponding spec: [developer machines as workers](../../spec/execution/worker-scaling.md#developer-machines-as-workers)

## First form: Linux containers

A volunteer runs the [Linux worker](../hermeticity/sandbox.md#linux-worker-on-macos-container) in containers. They run natively, so the platform is that of the host: `linux-arm64` on an Apple silicon Mac, and on a Linux host its own (`linux-arm64` or `linux-x86_64`).

- The owner is protected by the VM of the container runtime, the [container's privileges](../hermeticity/sandbox.md#privileges-of-the-worker-container) and bubblewrap.
- CPU and memory limits are enforced by Docker.
- Not chosen: a native macOS worker. It would serve macOS builds, but nothing there enforces CPU or memory limits, and only `sandbox-exec` would protect the owner.

## Command

`cantor volunteer start --jobs J --cpus N --memory M [--broker HOST:PORT]`, `stop [--drain-seconds S]`, `status` (`packages/cantor-internal/98_volunteer.u`). They need no repository.

- `start` runs J containers `cantor-volunteer-<i>` (one slot each), each limited to `--cpus N/J` and `--memory M/J`, with the [sandbox options](../hermeticity/sandbox.md#privileges-of-the-worker-container). No directory of the machine is mounted: the worker store is a Docker volume of the same name, which `stop` keeps. The broker is `--broker` or `CANTOR_BROKER`; the remote store is required, since a volunteer reads its inputs from it. It refuses to start beside existing volunteer containers, and reports a worker that ends within 3 seconds with its log. No restart policy: after a restart of the machine or the VM the owner starts again.
- The broker and storage credentials are taken from the environment of the command and given to the containers by variable name, never on a command line. The owner of the machine can read them from Docker; they are the owner's own.
- `stop` creates the [drain file](../distribution/broker.md#drain) in every container and waits up to S seconds (default 300) before it removes what is still running, which the broker treats as the loss of the worker. A machine that sleeps or leaves the network is lost to the broker's heartbeat, with no further mechanism.
- Disk: Docker does not limit a container's volume on this setup, so the bound is the disk size of the VM. Not measured.
- Checked by `cantor.tests.volunteerSettings` and, with containers, `tools/test/volunteer_linux_test.sh` (part of `tools/test/linux_ci.sh`).

## Enrollment and revocation

Each owner has a name, a broker token and a storage token of their own.

- Broker: `CANTOR_BROKER_VOLUNTEER_TOKENS` (`VOLUNTEER_TOKENS` on workerd), a comma-separated list of `name=token`. A worker that connects with one is a volunteer of that name; the class follows from the token, not from the message. The managed `WORKER_TOKENS` are not given to owners.
- Storage: one R2 account token per owner with the permissions of a worker (read and write of the data bucket, read of the control bucket).
- Terraform: a variable with the names creates both. Revoking is removing the name and applying. The broker takes the new list when it is restarted; a deployed Worker was replaced about 5 minutes after a deployment (cantor-8ufx), and until then a revoked worker is still served.
- Not chosen: temporary R2 credentials minted by the broker. The broker would hold a credential that can grant storage access.

## Observations

Volunteers' Actions do not count in R ([demand](../../spec/execution/worker-scaling.md#demand)), and their slots are reported apart from the managed ones. Dispatch does not distinguish classes.

## Origin of cache entries

Only the build tool writes the Action Cache, so the broker tells it where a result came from.

- Right before the result of a job that a volunteer's worker ran, the broker sends `origin <id> <name>`. The protocol version goes up (12), so that a client that would ignore it cannot receive such results. The build tool notes the name in its local store, by Action key; a result of a managed worker removes the note.
- For a volunteer's result the build tool writes `action-cache-origin/<name>/<action key>` in the control store, holding the SHA-256 of the entry's bytes, **before** the entry. If the record cannot be written, neither is the entry. Managed results cost nothing extra.
- The note in the local store (`action-cache-origin/`) makes a later upload of the local copy write the record again; `cantor gc` removes a note whose entry is gone.
- `cantor cache withdraw <name>` lists the records of a name, removes each entry that still has the recorded digest, and then the record. Before removing an entry it writes `action-cache-withdrawn/<digest>`, which a build tool looks up before it adds an entry that the remote cache does not have, so that a developer who still holds a withdrawn entry does not bring it back. It needs the build tool's storage credential, which is also what deletes. The same Action, run again by someone else, has another digest unless it produced the same result.
- Records and withdrawal marks have no lifecycle rule: an entry in use is rewritten and outlives the age limit, and its record must not expire before it. They are small; `withdraw` removes the records it has read.

Results computed from a withdrawn result have the digests of its outputs in their keys: once the producer runs again and produces something else, they are no longer hit.

## What remains exposed

- A volunteer can read every object of the data bucket, and can overwrite or delete them. A changed object is detected by its digest; the build that needs it fails or runs the Action again.
- A volunteer chooses its results, including those of Actions with [sub-Actions](sub-actions.md), and can ask the build tool to run sub-Actions, which may be placed on managed workers.
- Local copies of a withdrawn entry on other machines are still used there until they are collected or removed.
- Actions with network access run from the owner's network.

Not decided (open in the spec): re-running a sample of results, fairness between classes.

## Images on several machines

The base image identifies the base environment, which is part of the platform id ([sandbox](../hermeticity/sandbox.md#linux-worker-on-macos-container)). Builds and volunteers need the same images, so they are published to `ghcr.io` as public packages and named by digest.

- `tools/linux-worker/publish.sh ghcr.io/<owner>` builds both images for arm64 and amd64, pushes each pair under one name (an index of the two, so that one digest serves every machine) and prints the lines of `cantor.toml`: the two images, and the [base environment](../hermeticity/sandbox.md#linux-worker-on-macos-container) of `linux-x86_64`, which a build that sends such work to a broker needs. The owner of the packages runs it after `docker login`; a new package of `ghcr.io` is private until it is made public in its settings.
- Settings `linux-base-image` and `linux-worker-image` name them, by digest only (a tag could be moved under the Action Cache). `CANTOR_LINUX_BASE_IMAGE` and `CANTOR_LINUX_WORKER_IMAGE` override them. `cantor volunteer start` reads them when run inside a repository, else takes the variables.
- A build or `volunteer start` pulls an image that is named by digest and missing, and refuses a worker image whose layers do not start with those of the base image.
- The base environment of an image named by digest is that digest. The local image id would not do: it is the digest of the configuration or of the manifest, depending on the image store of Docker. An image named otherwise (as built by `tools/linux-worker/build.sh`) is identified by its local id, as before.
- One digest for both architectures means that a change of either image changes the Action keys of both platforms.
- The build of the other architecture needs a Docker that can run it. On Apple silicon that is colima with `--vz-rosetta`; under QEMU, UCM was killed.
- Checked by `cantor.tests.linuxImages`, and by hand with a registry on the same machine: publish, pull a worker image that was removed, run an Action.
