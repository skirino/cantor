# distribution: opaque payload and reference protocol

## Purpose and scope

This defines the model of distributing values between the build tool written in Unison and execution workers through a language-independent broker.

## Model

```text
build tool (Unison)
  ActionSpec / serialized Unison value / dependent definitions
    │ publish the content
    ▼
object storage
  unison-objects/, cas/, action-cache/
    ▲                         │
    │ relay references         │ fetch / store the content
    │ without interpreting     ▼
broker (any implementation) ──→ execution worker (Unison)
  job / lease / routing        fill in dependencies / deserialize / run process
```

The build tool / engine and the execution worker are implemented in Unison. The implementation language and execution platform of the broker are not requirements, and it may be implemented in anything as long as it does not depend on the payload. The serialized Unison payload is opaque to the broker, which does not interpret `Target<P>`, Providers, the Build DSL, or language metadata. The content of Action objects, Artifacts, stdout / stderr, and so on is placed in object storage, and huge payloads are not embedded inline in broker messages by base64 or the like.

An Action object is data that contains no functions or code, and the worker interprets and runs it with its own code. Apart from the code closure of a [Function Action](../execution/action-semantics.md#function-actions), what is distributed to and filled in on the worker is only the data type definitions needed for deserialization; language rules are not distributed. Evaluation of language rules is done on the build tool side. Publishing and filling in type definitions are defined in [definition loading](definition-loading.md).

## Common principles

- The same reference-based protocol and serialization are used for local / remote.
- The worker does not implicitly access the build tool's memory or the UCM project / codebase.
- It is not assumed that the root serialized object alone automatically creates the execution environment.
- Runtime / codec compatibility is distinguished from the long-term Action identity.
- Protocol versioning, authentication / permissions, and runtime compatibility are managed separately from payload schema evolution.
- REAPI compatibility is not required, but this is not a reason to omit the necessary [Action semantics](../execution/action-semantics.md).

## Child specs

- [broker protocol](broker-protocol.md): the responsibilities of BrokerEnvelope and control information, and the undesigned wire format.
- [object references](object-references.md): digest / size / codec / runtime compatibility and the constraints on inline transfer.
- [definition loading](definition-loading.md): publishing the data type definitions of Action objects, and recursive filling in on a fresh worker.
- [runtime compatibility](runtime-compatibility.md): `.uc` / unisonrt / bundle, runtime / codec, Provider types, and performance verification.
- [Public Unison API compatibility](public-api-compatibility.md): automatic declaration/signature identities, compatibility and upgrades, adapters, and old-consumer verification distinct from transport compatibility.

The child specs are the authoritative source for individual control fields, references, filling in type definitions, and the unverified assumptions about the runtime. The trust boundary between workers and external processes is left to [hermeticity](../hermeticity/spec.md), and storage of content to [storage](../storage/spec.md).
