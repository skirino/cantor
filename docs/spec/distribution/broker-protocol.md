# broker protocol: BrokerEnvelope

## Purpose and scope

This defines the control information the broker needs for routing and job coordination, separated from the opaque Unison payload. It does not newly establish an authoritative source for the meaning of ActionSpec or for a JSON schema, and distinguishes the current conceptual model from the parts not yet designed.

## Model

Conceptually, the envelope holds the following information.

```text
BrokerEnvelope
  job ID / attempt
  Action object reference
  worker pool / scheduling requirements
  lease / deadline / cancellation
```

The `Action object reference` points to a serialized Action object in object storage. The object is data only: the worker fetches it, deserializes it, and runs it with its own code. For a [Function Action](../execution/action-semantics.md#function-actions) it also names, by digest, a code closure that the worker runs in a child process. The command, inputs, and outputs belong to the ActionSpec and are not repeated as fields that the broker reads or edits.

```text
build tool                         broker                         worker
    │ publish Action object to storage │                              │
    │──── reference + control info ───→│──── reference + control info →│
    │                                │                              │
    │                                │       fetch content from object storage, deserialize
```

Large values, Artifacts, stdout / stderr, and the content of ActionResult are not stored inline in the envelope. The broker handles references but does not interpret the type or meaning of serialized bytes.

## Requirements and constraints

- The job ID / attempt are treated as concepts necessary for controlling and observing the same job. Retry conditions follow [scheduling](../execution/scheduling.md#abnormal-cases), including no producer retry after an early output event becomes visible.
- The worker pool / scheduling requirements are what routing needs: each Action's platform and base environment (the configuration's target, or the build-tool host for a host-pinned Action) and any [additional capabilities](../execution/worker-capabilities.md). The broker dispatches only to a worker that satisfies all of them, and does not use them to interpret rules or Providers. One broker serves clients and workers with different configurations, and one client's Actions can have different requirements.
- Workers advertise their execution-environment capabilities and execution capacity when registering with the broker. Registration and job submission use the same capability semantics: a worker is compatible with a job only when one advertised environment independently satisfies every job requirement, and advertising several environments does not implicitly multiply capacity. The broker preserves the original requirements on retry and distinguishes waiting for a compatible busy worker from having no compatible registered worker.
- The broker distinguishes clients by connection, to [share the workers fairly](../execution/scheduling.md#sharing-a-broker-and-workers). The protocol therefore also carries the in-flight limit told at connect, refusal of submissions beyond it, dropping the waiting jobs of a client that left, and the explanation of why a job waits.
- A broker serving pools that are scaled also needs from the protocol: the identity of a build's session, so that messages of an invalidated session are rejected; reports of held-back demand; drain of a worker; and the [observations](../execution/worker-scaling.md#observations). Its job state need not survive its replacement ([broker replacement and reconnection](../execution/worker-scaling.md#broker-replacement-and-reconnection)).
- lease / deadline / cancel are necessary control items. Re-run on loss of a worker, leases, and cancellation on interruption follow [scheduling](../execution/scheduling.md#abnormal-cases). Duplicate Actions across multiple clients or builds are not deduplicated ([scheduling](../execution/scheduling.md#abnormal-cases)), and publication of their results follows [first write wins](../caching/action-cache-identity.md#meaning-of-an-entry).
- Schema evolution of the payload is not brought into the broker.
- Broker protocol versioning and runtime / codec compatibility are managed separately; authentication and roles are in [authentication and roles](#authentication-and-roles). A Unison definition hash is not treated as replacing all of these operational versions.
- The digest / size / codec and so on of an object reference follow [object references](object-references.md).

## Authentication and roles

- A broker that can be reached from outside the machine it runs on accepts only authenticated connections. A client (a build tool) and a worker each prove, when they connect, that they are allowed to use the broker; a connection that does not is rejected, with a reason that names what is missing, before it can see or change anything (queues, other clients' jobs, who else is connected).
- The two roles are separate (observing is a third permission, which grants neither: [observations](../execution/worker-scaling.md#observations)). A credential that lets a client submit jobs does not let its holder register as a worker (and so receive other clients' Action objects), and a worker's credential does not let its holder submit jobs.
- Credentials are not part of the committed [settings](../build-sources/settings.md), of an Action, or of an Action key. They can be revoked without changing any of those.
- A broker started only for one build, by that build, on the same machine accepts only the processes that build started: another process of the machine, which can reach a loopback port, is not allowed to use it.
- A broker and engine reused across local builds authenticate their authorized local security owners rather than treating a loopback address or former build process as sufficient proof ([resident engine](../planning/resident-engine.md#authentication-and-permission-boundaries)). Each build keeps its own client boundary, cancellation, permissions, and fair share; sharing a transport or service process does not merge all builds into a single broker client. Credentials expire or are revoked independently of the lifetime of the connection.
- Authentication proves who is connecting; it does not protect the credentials in transit. A broker that is reached over a network that is not trusted is reached through an encrypted channel.

### Early output events

A worker can report an [early output](../execution/action-semantics.md#early-output-publication) before the final `ActionResult`. Each event names one job and one immutable Artifact. The broker relays it without interpreting it and never treats it as final success.

- Events and the final result of a job keep their order. The job stays active, keeping its quota, until the final result, and an event does not extend the lease.
- A duplicate (even an exact repeat), conflicting, undeclared, ineligible, or post-final event fails the job. No event can replace the digest first bound to a path.
- An event is visible only once consumers can retrieve the content and the build tool has accepted it. Worker loss after that is not retried ([abnormal cases](../execution/scheduling.md#abnormal-cases)).
- Cancellation stops further events from being accepted but does not delete accepted content.

The protocol version is negotiated: a peer without early events must not silently treat the stream as final-only. See [design: early outputs](../../design/execution/early-outputs.md).

### Sub-Action requests

A worker can pass on a request of a running job for a [sub-Action](../execution/action-semantics.md#sub-actions) to the client of that job, and the client's answer goes back to that worker, preceded by the [early outputs](../execution/action-semantics.md#early-output-publication) of the sub-Action. The broker relays both without interpreting them. The sub-Action itself is a job that the client submits, naming the job it is for, so that the broker can use the [lent slot](../execution/scheduling.md#sub-actions) and leave the waiting time out of the lease. A peer that does not support this must be recognised as such when the protocol is negotiated, not answer a request with silence.

## Schema and version

The field list in this spec shows the necessary concepts and is not a JSON schema. The wire format is decided by the design.

Because this is an external process boundary, the protocol is versioned explicitly and messages are validated at run time. The schema version of Unison objects, the protocol version of the broker envelope, and the runtime / codec version are not conflated into a single number.

Permissions are not assumed to follow automatically from ownership of references or the meaning of Actions, and are managed separately.

## Open questions

- Permissions finer than a role (per platform, per team), and how credentials are issued and rotated.

Related: [execution scheduling](../execution/scheduling.md), [definition loading](definition-loading.md), [runtime compatibility](runtime-compatibility.md).
