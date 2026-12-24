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

The `Action object reference` points to a serialized Action object stored in object storage. The Action object is data that contains no functions or code; the worker fetches its content, fills in the necessary type definitions, deserializes it, and runs it with its own code. The Action object of a [Function Action](../execution/action-semantics.md#function-actions) names a code closure by digest, which the worker runs in a child process. The command, input tree, declared outputs, and so on are concepts on the ActionSpec side, and are not duplicated as fields that the broker edits or inspects.

```text
build tool                         broker                         worker
    │ publish Action object to storage │                              │
    │──── reference + control info ───→│──── reference + control info →│
    │                                │                              │
    │                                │       fetch content and dependencies from object storage, deserialize
```

Large values, Artifacts, stdout / stderr, and the content of ActionResult are not stored inline in the envelope. The broker handles references but does not interpret the type or meaning of serialized bytes.

## Requirements and constraints

- The job ID / attempt are treated as concepts necessary for controlling and observing the same job. Retry conditions follow [scheduling](../execution/scheduling.md#abnormal-cases), including no producer retry after an early output event becomes visible.
- The worker pool / scheduling requirements express the requirements needed for routing. They include each Action's resolved platform and base environment: the configuration's target by default, or the build-tool host for a host-pinned Action. They also include any additional execution capabilities required by the Action ([execution requirements and worker capabilities](../execution/worker-capabilities.md)). The broker dispatches only to a worker satisfying all of them. It is not used to interpret language rules or Providers. One broker accepts connections from multiple clients and workers with different configurations, and one client's Actions can have different resolved requirements.
- Workers advertise their execution-environment capabilities and execution capacity when registering with the broker. Registration and job submission use the same capability semantics: a worker is compatible with a job only when one advertised environment independently satisfies every job requirement, and advertising several environments does not implicitly multiply capacity. The broker preserves the original requirements on retry and distinguishes waiting for a compatible busy worker from having no compatible registered worker.
- The broker tells the clients that submit to it apart, by connection, so that it can share the workers among them fairly ([sharing a broker and workers](../execution/scheduling.md#sharing-a-broker-and-workers)). That requirement also needs from the protocol: the limit on the jobs in flight that the broker tells a client when it connects, the refusal of a submission beyond it, dropping the waiting jobs of a client that went away, and the information that explains the wait of a job that is waiting.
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

Workers can make a declared regular-file [early output](../execution/action-semantics.md#early-output-publication) visible to the build tool before the final `ActionResult`. Each event identifies one job and one immutable ready Artifact. The broker transports its payload without interpreting it and must not accept it as final success or an Action Cache entry.

- Events and the final result preserve their order for a job; a final result cannot overtake an earlier event. An early event leaves the job active until its final result, with its execution quota and final-result responsibility unchanged.
- Job events are evaluated in order. Every duplicate publication, including an exact repetition of a previously accepted event, is invalid. An invalid, conflicting, undeclared, ineligible, or post-final event is a job failure, not an alternate version. None can replace the original binding of a path to a digest. The worker remains responsible for final collection and digest reconciliation after accepted early publication.
- An event becomes visible only after the referenced complete representation is retrievable by consumers and the event is accepted by the build tool. If worker loss happens before any such event becomes visible, ordinary bounded worker-loss retry applies. Loss after the first visible event is terminal for that producer Action: no retry may expose a different Artifact for an already consumed output.
- Early events are not a lease extension and do not relax deadline, cancellation, timeout, or terminal-result requirements. Cancellation prevents acceptance of subsequent early events but does not delete previously accepted content. Losing a producer without an early event remains the only retryable worker-loss case for that Action.

A protocol carrying early events requires explicit version negotiation; peers that do not support them must not silently interpret the stream as final-only. The behavioral requirements are independent of the concrete message format. See [design: early outputs](../../design/execution/early-outputs.md).

## Current status of schema and version

The field list in this spec shows the necessary concepts and is not a finalized JSON schema. At present, the wire format, which fields are required / optional, and the representation of exceptional states have not been designed, so **a JSON schema alone is not made the authoritative source of the protocol**.

At implementation time, given that this is an external process boundary, explicit protocol versioning and runtime validation are provided. On the other hand, the schema version of Unison objects, the protocol version of the broker envelope, and the runtime / codec version are not conflated into a single number.

Permissions are likewise not assumed to be resolved automatically from ownership of references or the meaning of Actions, and are managed separately as operational design of the broker / storage.

## Unverified assumptions and open questions

- Assignment of job IDs and handling of attempts.
- Result consistency on worker crash, missing object, and deserialize failure.
- The concrete message / error schema and wire encoding that express the above.
- Concrete operational methods for exchanging protocol versions; finer permissions than a role (per platform, per team) and how credentials are issued and rotated.

Other, otherwise unspecified failure cases are not classified here as always re-runnable or always a failure. This leaves their design open without weakening the early-publication retry rules above.

Related: [execution scheduling](../execution/scheduling.md), [definition loading](definition-loading.md), [runtime compatibility](runtime-compatibility.md).
