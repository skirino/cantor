# local execution: the same separate-process path as remote

## Purpose and scope

Defines a configuration in which the build tool, the local broker, and the local execution worker run as separate processes, so that local-only operation can verify the same serialization, object references, and broker protocol as remote execution. The processes can share an object store on local disk.

## Model

```text
build tool process
  ↕ broker protocol / object reference
local broker process
  ↕ broker protocol / object reference
local execution worker process

build tool / local worker
  ↕ fetching and storing the required entities
local disk object store (shared disk)
```

The local broker does not interpret the contents of opaque payloads. Large entities such as Action objects, Artifacts, and ActionResults are placed in the local disk object store, and references are passed in the protocol. This path is not skipped by in-process function calls or by special value passing only between the build tool and the worker.

Even when the local broker / worker are on the same host, the following must be verifiable at the same boundary as remote.

- Missing type definitions and their completion from object storage
- deserialize and its failures
- worker crash
- retry, cancellation, cache decisions

These are an enumeration of the phenomena to verify, and the detailed handling conventions for abnormal cases are open questions in [scheduling](scheduling.md).

## Requirements and constraints

- The build tool, the local broker, and the local worker are started as three separate processes, and the local worker alone is not embedded in the build tool. The local disk object store does not require a separate process; each process shares it via a storage adapter.
- The local worker must not implicitly access the build tool's memory, in-process caches, or the UCM project / codebase.
- The values the worker needs are passed, as with remote, by serialization, object references, and completion of type definitions.
- The local store and the broker are subject to endpoint / adapter replacement, and the semantics of ActionSpec and Actions are not changed for local use.
- Start a fresh worker without UCM or a codebase and verify that it can deserialize data types newly defined on the build tool side by completing their definitions.

## Startup, shutdown, and concurrent builds

- The user does not need to start the local broker / local worker individually. When `build` / `test` runs, the build tool starts or acquires the necessary compatible processes automatically.
- The normal interactive local-execution path retains and reuses a compatible local broker / worker pool through the [resident engine](../planning/resident-engine.md). A selectable non-resident path can instead start and terminate a local pool per build without relying on state retained by an engine or worker.
- A reused worker may retain definition and runtime-code caches obtained during earlier execution. These are optional, disposable caches governed by definition identity and runtime / codec compatibility. A worker with no retained definitions remains reusable when its required objects are available through the normal definition and object-store paths. Process reuse and prior execution for a build do not establish compatibility with another build's credentials, configuration, or Actions; current execution capabilities and available capacity still govern per-Action worker eligibility.
- Compatibility, ownership, and authorization are revalidated whenever an existing broker or worker is acquired or its owner is replaced. Endpoint, process-ID, connection, or metadata continuity alone does not establish process identity or permit reuse of retained state.
- A local pool can be shared across builds and worktrees only where its runtime, execution backend, resource ownership, and security boundaries are compatible. Builds retain separate sessions, source snapshots, authorization, cancellation, and broker fairness identities. An engine's process or a long-lived service connection must not combine all builds into one broker client.
- The host's local capacity and idle-resource policies apply to the shared pool, rather than being independently multiplied by the number of simultaneous builds. Each build still observes its configured and broker-admitted in-flight limit under [sharing a broker and workers](scheduling.md#sharing-a-broker-and-workers). Where separately owned pools exist, each has an explicit resource owner and budget rather than implicitly claiming a shared machine-wide limit.
- Cancellation of one build's session does not itself stop a resident pool or cancel another build's jobs. Retirement stops admitting new work to the capacity being retired, then drains active sessions or reports their presence. Forced discard reports and cancels the affected sessions and their queued or running Actions before discarding their owners, leaving no untracked background work. The same broker loss, worker loss, retry, and early-output rules apply whether the processes have just been started or have served earlier builds.
- Reusing a local process does not authorize reuse of a previous build's credentials. The authentication, authorization, and session boundaries in [resident engine](../planning/resident-engine.md#authentication-and-permission-boundaries) apply in addition to the broker protocol.
- Multiple builds running concurrently on the same machine may share the same local disk object store. That they do not corrupt each other's results is guaranteed by the immutability of the CAS ([CAS](../storage/cas.md)) and by first write wins in the Action Cache ([meaning of an entry](../caching/action-cache-identity.md)).
- The consistency of the source / config read by concurrent builds is maintained per build ([source snapshot](../artifacts/source-artifacts.md)). Edits or runs of other builds do not change that guarantee.

## Optimization with a shared disk

Between object stores or workers on the same host, reducing copies with a shared disk may be chosen. This is an optimization of entity placement and the data path, and does not imply the following.

- Direct reference from the worker to the build tool's memory
- Implicit dependency on the UCM codebase
- Omission of the reference protocol
- Omission of input declarations or content digest verification
- Omission of [input protection](action-semantics.md#input-protection-and-writable-locations) (that an Action modifying its inputs does not affect objects on the shared disk)

Even when copies are reduced with a shared disk, the location and consistency of objects required for remote must not be obscured by a separate special rule.

## Choice of object store

A local disk object store is sufficient at first. The configuration keeps open the option of connecting S3-compatible stores such as RustFS, but RustFS is not made a required component.

In a configuration that chooses a server-type store such as RustFS, that server process is added. In either case, the S3 APIs actually used and backend capabilities such as conditional writes are confirmed with contract tests. This is a compatibility verification item and not an adopted conclusion.

## Unverified assumptions and open questions

- Measure whether sufficient startup time, throughput, and cache locality are obtained with the separate-process local path.
- Confirm in a PoC that definition completion and deserialize work in the same way as remote.
- The concrete data path of the shared disk optimization is decided by implementation and measurement.
- Result consistency of crash / retry / cancellation, and details such as leases, are not defined here.

Related: [execution overall](spec.md), [definition loading](../distribution/definition-loading.md), [CAS](../storage/cas.md).
