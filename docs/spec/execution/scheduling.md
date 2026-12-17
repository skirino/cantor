# scheduling: graph freezing and starting Actions

## Purpose and scope

Defines the order of query-driven evaluation / discovery, graph freezing, Action execution, and dynamic graph expansion. For abnormal cases such as worker crash, it clarifies the current subjects of verification and open questions.

## Basic progression

```text
query / target pattern
  ↓
resolution of repo-wide settings and target names
  ↓
evaluation of the necessary packages / external discovery
  ↓ resolve dependencies recursively
freeze and validate the necessary partial graph
  ↓
run Actions that are ready by dependency, via the broker
  ↓ input Artifacts of an expansion point are determined
evaluate dynamic graph expansion → validate the addition → add to the graph
  ↓
run the added Actions
```

Finite target discovery before graph freezing is permitted. The subject and inputs of discovery are determined from the query, package rules, source / config, etc. Reflecting Action outputs into the graph goes only through [dynamic graph expansion](../planning/dynamic-graph.md). The scheduler does not add targets or edges during execution other than the frozen graph and additions validated as expansions.

A build that does not use dynamic expansion may start Actions after freezing the entire dependency closure. Actions of the already frozen partial graph may run concurrently with the evaluation / discovery of other targets and with dynamic expansion.

```text
frozen partial graph ──→ ready Actions ──→ run
unevaluated dependency candidates ──→ evaluation / discovery ──→ add to graph and freeze
outputs of executed Actions → dynamic expansion ──→ add to graph and freeze
```

## Requirements and constraints

- An ordinary Action is started based on a graph in which that Action and its transitive dependencies are frozen and validated.
- An Action that depends on the result of an expansion is started after the evaluation of the expansion and the validation of the addition are finished. An Action that does not depend on the expansion need not wait for it.
- By routes other than dynamic expansion, Providers, dependencies, and targets are not added or changed by an ActionResult.
- Output content digests that become known only at execution time are handled as ActionResult / Artifact. What is needed in advance is the output paths, ArtifactTrees, and the declaration of dependencies that become expansion points.
- The design does not make the scheduler / broker interpret Providers or language metadata. The evaluation of expansions is the engine's responsibility.

## Duplicate Actions within the same build

Within one build, Actions with the same Action key are **executed only once**. When multiple targets request the same Action (for example, the acquisition Action of the same toolchain), if the same key is requested during execution, the request waits for that result and shares it.

- If the execution fails, the same failure is returned to the waiting requests. Since failures are [not cached](../caching/action-cache-identity.md), they are run again in the next build.
- The handling of duplicates across multiple clients or builds (dedup) is left as an abnormal-case issue below.

## When the remote infrastructure cannot be reached

- If the specified remote (broker, object storage) cannot be reached at the start of the build, it is an **error**. It does not silently switch to local execution, because the meaning of the result would change depending on platform differences (Linux Actions cannot be run on macOS) and on whether the cache is shared.
- If the user wants to run locally, the user explicitly states in the [settings](../build-sources/settings.md) that remote is not used.
- If the connection is lost midway through the build, it follows the abnormal-case issue below.

## Waiting for workers

- If all workers for the target platform are in use, the Action waits (is put in a queue).
- If no worker for the target platform is registered and none appears after a certain time, it is an error. The waiting time can be set in the [settings](../build-sources/settings.md).
- While the local worker is in the middle of starting up, it waits until registered ([local execution](local-execution.md)).

## Abnormal cases

Actions are hermetic, outputs remain only inside the worker's sandbox, and publication to the cache is only on success and first write wins ([Action Cache](../caching/action-cache-identity.md)). Therefore, running an Action again does not change the meaning of the result. On this premise, the following is defined.

- **Loss of a worker**: If a worker is lost while executing an Action (the connection is cut, or the lease described below expires), that Action is **run again** on another worker. The attempts, including the first execution, are **at most 3**. If it is lost all three times, it is a failure and is returned as an error that includes the number of attempts.
- **What is not retried**: A failure of the Action itself (non-zero exit status, timeout, missing declared outputs) is the **result** of the Action and is not retried. An error in the worker's processing, such as a missing input object or an unreadable Action object, is also returned as an error of that job and is not retried (because the cause is not necessarily fixed by another worker).
- **lease**: The grace period from handing a job to a worker until the result is returned is the Action's timeout plus 30 seconds. A worker that does not return a result after this is treated as lost (the connection is closed). The lease is control information included in the request to the broker, and the broker does not interpret the contents of the Action.
- **Interruption by the user / termination of the build tool**: When the connection between the build tool and the broker is closed, the worker stops the command of the running Action ([interruption by the user](build-results.md#interruption-by-the-user)). The result of a stopped Action is discarded. Child processes spawned by the command are not necessarily stopped.
- **fail-fast**: After a failure, new Actions are not started. Actions that are already running are waited for until completion.
- Duplicates of the same Action across multiple clients or builds (dedup) are not handled. Within the same build, it is [executed only once](#duplicate-actions-within-the-same-build).

## Unverified assumptions and open questions

- Confirm the termination conditions, the inspection range of the necessary closure, and cache efficiency when evaluation, dynamic expansion, and execution overlap.
- Handling of storage abnormalities (cannot connect, write fails). The case where the connection to object storage is lost midway through a build.
- Reaping child processes (how to stop grandchild processes created by a command upon cancellation or timeout).

Related: [execution overall](spec.md), [broker protocol](../distribution/broker-protocol.md), [Action Cache identity](../caching/action-cache-identity.md).
