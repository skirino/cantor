# Trust boundary between opaque Unison objects and the OS sandbox

## Purpose and scope

Distinguishes the trust boundaries needed for a worker that deserializes Unison objects and for external processes such as compilers and tests. The worker process runs its own code, and what it deserializes is data (Action objects) and their type definitions. The one kind of distributed Unison code is the closure of a [Function Action](../execution/action-semantics.md#function-actions), which is loaded and run only in child processes.

## Threat model

What is to be prevented is unintended side effects; preventing malicious code or Actions from getting in is the responsibility of another layer ([hermeticity](spec.md)). On this premise, what a worker is asked to run, whether a command or the code of a Function Action, is trusted not to be malicious, and the following trust boundaries are distinguished.

## Model

That the type of `Target<P>` or an opaque Unison object can be restored does not mean that the files, environment variables, network and host paths an Action reads have been restricted. Structuring plan construction with a Unison `Build`-equivalent ability is also a constraint within the language, and is not an OS security sandbox.

The worker process deserializes opaque data fetched from the object storage and executes it with its own code. External processes such as compilers and tests, and the child processes of Function Actions, on the other hand, need OS-side controls over the filesystem, execution permissions, network, etc. These are different trust boundaries.

Whoever can submit jobs or write `unison-objects/` can have code run on a worker. That access is granted only to those trusted to supply code ([authentication and roles](../distribution/broker-protocol.md#authentication-and-roles)).

Typed transport and digest verification of references alone do not guarantee the safety of the data being deserialized or of the type definitions being filled in, nor all side effects. Conversely, control of time, randomness, thread schedules, etc. by an execution policy such as Hermit does not by itself provide a security boundary or isolation of host files / network.

## Workers that the service does not control

A developer's machine that runs Actions can read their inputs and can return any result, which other builds then reuse if it is written to a remote cache. The sandbox protects the machine from the Action, not the Action from the machine's owner. The service accepts this exposure; the conditions follow [developer machines as workers](../execution/worker-scaling.md#developer-machines-as-workers).

## Unverified items

- What the worker verifies at fetch and deserialization time to detect corruption or mix-ups (unintended inconsistencies).
- At the level of preventing unintended side effects, which isolation mechanism is applied to the execution of the worker process and of external processes, respectively.
- How to connect the authentication / permissions of the broker / storage with the resource limits that an Action requests.
- How to handle syscalls / execution forms not supported by the sandbox, and whether performance and coverage are sufficient for real workloads.
- The supported range and performance of deterministic / chaos execution.

The choice of concrete isolation mechanisms, the verification procedure at deserialization time, and the behavior on failure are undecided.
