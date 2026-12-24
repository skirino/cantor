# execution: engine and Action execution

## Purpose and scope

Defines a configuration that executes the Actions of the graph IR frozen from a query, locally / remotely, using common semantics and process boundaries.

## Overall structure

The build tool / engine, the broker, and the execution worker are separate processes. The build tool and the execution worker are implemented in Unison. The broker does not depend on the payload's types or language, and its implementation language and execution platform are not requirements. The entities of Action objects and Artifacts are placed in object storage, and what is passed to the broker is references to the entities and control information.

```text
query-driven build definition / target discovery
  ↓ lazy load / necessary evaluation
Target / Provider / Artifact / graph IR of the necessary range (added by dynamic expansion)
  ↓
build tool process: Unison-based engine / scheduler
  ↓ request containing an Action object reference
broker process (implementation arbitrary, payload is opaque)
  job state / lease / cancellation / routing
  ↓
execution worker process (Unison-based)
  complete missing type definitions from object storage
  deserialize
  ↓
execution process of command / compiler / test, etc.
  ↓
ActionResult reference / CAS artifacts / serialized object reference

build tool process ─────↔ object storage
execution worker process ─↔ object storage
  cas/ / unison-objects/ / action-cache/
```

The broker does not deserialize payloads. A configuration that embeds huge values into broker messages with base64 or the like and relays them is not adopted. Even locally, the build tool, broker, and worker are separate processes, and each process uses the object store through the same storage adapter / protocol path.

## Responsibilities of the engine

The language-independent engine core is responsible for the following.

- Lazy evaluation of the dependency closure required by a query, discovery, and freezing of the graph IR
- Evaluation of [dynamic graph expansion](../planning/dynamic-graph.md) that takes Action outputs as input (performed within the scope of the Build ability)
- Label, DAG, and dependency resolution, and checks for cycles, undefined references, output collisions, etc.
- Generating Action IR from the common representation created by language-dependent rules / adapters
- On the frozen graph, handing Actions whose dependency outputs are ready to the executor
- Querying the Action Cache, collecting Action Results and output Artifacts, and [retrieving the default outputs of the requested targets and reporting results](build-results.md)
- Local / remote execution through the broker / object storage adapters

Conversely, the `P` of `Target<P>`, language-specific attributes, and the meaning of compilers and package managers are not interpreted by the engine core. Separately from whether language-dependent processing is made a separate process, the responsibility boundary between core and rules is maintained.

## Principles common to local / remote

- The declaration, reference scheme, serialization, and execution policy of Actions are not changed by the execution destination.
- The build tool, broker, and worker are separate processes, and local execution is not reduced to in-process function calls.
- The worker does not assume implicit access to the build tool's memory or the UCM codebase.
- References to entities are passed in the protocol, and the payload entities are fetched from object storage.
- Switching between local / remote is basically done by replacing the endpoint / adapter of the broker and the object store.
- Hermeticity is not assumed to result from remote execution or typed transport alone.

## Child specs

- [Action semantics](action-semantics.md): ActionSpec / ActionResult, and the execution semantics needed even when REAPI is not required.
- [Supported platforms](platform.md): the platforms initially targeted, and constraints per platform.
- [Execution requirements and worker capabilities](worker-capabilities.md): the environments Actions require, the capabilities workers advertise, and requirement-based broker dispatch.
- [Commands for users](commands.md): the initial commands (`build` / `test` / `query`) and what is out of scope.
- [Build outputs and result reporting for build / test](build-results.md): default outputs, retrieval to local, results and exit status of build / test.
- [local execution](local-execution.md): the separate processes also used locally, and the scope of local disk store optimization.
- [scheduling](scheduling.md): starting Actions before and after graph freezing, future pipelining, and undecided abnormal cases.
- [worker demand, pool lifecycle and interruptible capacity](worker-scaling.md): what a remote service makes known for scaling, drain, broker replacement, and developer machines as workers.
- [distribution](../distribution/spec.md): opaque payload, broker protocol, definition completion, runtime compatibility.
- [storage](../storage/spec.md): storage responsibilities for the CAS, Unison objects, and the Action Cache.
- [hermeticity](../hermeticity/spec.md): conventions for making the execution environment reproducible, and unverified trust boundaries.
