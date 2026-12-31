# scheduling: graph freezing and starting Actions

## Purpose and scope

Defines the order of query-driven evaluation / discovery, graph freezing, Action execution, and dynamic graph expansion. It also defines the handling of abnormal cases such as a worker crash.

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

## Artifact readiness, Action completion, and final outcomes

A declared regular-file [early output](action-semantics.md#early-output-publication) can supply an immutable input Artifact before its producer Action finishes. Readiness alone must not be represented as a successful `ActionResult`, a successful target, or a completed build.

An early output changes only when its consumers can start:

- A dependent Action may start as soon as all of its actual Artifact inputs are ready.
- A target succeeds only after every upstream target whose early output it consumed has succeeded.
- Dependencies that are not Artifact inputs, such as ordering and test dependencies, still wait for final success.
- Materialization, success reporting of the producer, Provider evaluation that depends on generated content, dynamic expansion, and test admission also wait for the final result.
- An output that was not published early is resolved on final successful collection. If the producer fails, everything waiting for its unresolved outputs fails instead of waiting forever.

An attempt and its early Artifacts are shared under the rules for [duplicate Actions](#duplicate-actions-within-the-same-build). Scheduling, capacity, fairness, and failure handling are otherwise unchanged. For the execution forms, see [design: early outputs](../../design/execution/early-outputs.md).

## Sub-Actions

[Sub-Actions](action-semantics.md#sub-actions) are looked up, submitted and run like other Actions. An outer Action keeps its worker while it waits for them, so the following keeps a build from waiting for itself, also with one worker.

- **Lent slot**: while an Action waits for sub-Actions, the capacity it occupies may run one of them at a time. Other compatible workers can run the rest. This use is not counted against the in-flight limits below or against other clients' share.
- An attempt that an outer Action waits for, also one it [shares](#duplicate-actions-within-the-same-build) with other requests, can run in that Action's lent slot.
- Under fail-fast, sub-Actions of Actions that are already running are still started. A sub-Action that exits with a non-zero status is not a failure of the build by itself.
- The loss of a worker that runs a sub-Action is handled as for any Action. When the outer Action is run again, it asks again.

## Duplicate Actions within the same build

Within one build, requests for the same Action key share a successful result under the ordinary Action-key rules.

A queued or running attempt is also shared (for example, when several targets need the same toolchain), but only when the attempt:

- satisfies every sharing request's execution requirements (judged by the requirements the attempt will use before a worker is selected, and by the selected environment afterwards), and
- has the same [timeout](action-semantics.md#timeout) as every sharing request.

- A request that cannot share an existing attempt gets its own, and does not inherit the other attempt or its early events. One build can therefore run several attempts with the same Action key. Once one has succeeded, its result is reused by Action key ([cache identity](../caching/action-cache-identity.md)), whatever its timeout or worker was.
- If a shared execution fails, the same failure is returned to the requests sharing that attempt. Since failures are [not cached](../caching/action-cache-identity.md), they are run again in the next build.
- [Sub-Actions](action-semantics.md#sub-actions) are shared by the same rules; requests also share only if they name the same early outputs. An attempt that ends without a result (it was cancelled with the Action that asked for it, it timed out, or a worker or the broker failed it) is not passed on: each request sharing it runs its own, unless it has already seen an early output of that attempt, in which case it fails.
- Duplicates across multiple clients or builds are not deduplicated ([abnormal cases](#abnormal-cases)).

## When the remote infrastructure cannot be reached

- If the specified remote (broker, object storage) cannot be reached at the start of the build, it is an **error**. It does not silently switch to local execution, because the meaning of the result would change depending on platform differences (Linux Actions cannot be run on macOS) and on whether the cache is shared.
- If the user wants to run locally, the user explicitly states in the [settings](../build-sources/settings.md) that remote is not used.
- If the connection to the broker is lost midway through the build, it follows [broker replacement and reconnection](worker-scaling.md#broker-replacement-and-reconnection).

## Failures of the remote object store

- A failure that can pass (no connection, no answer or a partial one, an error of the server) is retried a limited number of times with pauses in between, and each retry is reported.
- A request that makes no progress for a limited time is given up and counts as such a failure. The store not answering never makes a build wait without end.
- When the retries are used up, and at once for a refusal that retrying cannot change (credentials, a missing bucket), the build fails and says which store and which request failed. This holds for reading and for writing, at the start of the build and midway: the build does not go on with the local cache alone. The one exception is writing an Action Cache entry, which is reported as a warning ([cache usage](../caching/cache-usage.md#requirements)).
- A partial answer is never taken for the content of an object.

## Waiting for workers

- If all workers compatible with an Action's resolved execution requirements are in use, the Action waits (is put in a queue). Compatibility includes platform, base environment, and any additional capability requirements ([worker capabilities](worker-capabilities.md)).
- If no compatible worker is registered and none appears after a certain time, it is an error (a pool that can still provide one is covered by [provisioning](worker-scaling.md#provisioning-drain-and-scale-to-zero)). A registered worker with a different platform, base environment, or insufficient capabilities does not prevent this error. The waiting time can be set in the [settings](../build-sources/settings.md).
- While the local worker is in the middle of starting up, it waits until registered ([local execution](local-execution.md)).

## Sharing a broker and workers

A broker and its workers can be shared by several clients at the same time, for example the build tools of the members of a team and CI runners. The clients do not coordinate with each other; what keeps them from harming one another is the broker, with a limit on the client side as a safeguard.

**What a client is.** A client is one **broker session (a connection or equivalent) of one build invocation**. It is not a person, a machine, a resident engine, or a credential.

- Each concurrent build has its own session, in-flight accounting, cancellation, and fair share, even when a [resident engine](../planning/resident-engine.md) or local pool serves several.
- This is deliberate: CI runners often run many builds under one identity, and each should make steady progress. A person who starts two builds likewise gets two shares.
- [Authentication](../distribution/broker-protocol.md) decides who may use the broker and does not change the unit of fairness.

**Fairness at the broker.**

- When more compatible jobs are waiting than there are eligible workers, the broker uses each free worker for clients with waiting jobs compatible with that worker in turn, so that each such client gets about the same share, however many jobs each has submitted. A client that submits thousands of jobs does not make another client's single job wait behind all of them.
- Capacity is not reserved. A client that is alone, or whose competitors have nothing waiting, can use every compatible worker ([work conserving](https://en.wikipedia.org/wiki/Work-conserving_scheduler)). Fairness matters only while jobs wait.
- For a worker with available capacity, the broker considers only waiting jobs for which that worker is eligible. After selecting a client under the fairness rule, it considers that client's eligible jobs in submission order. An older job for which this worker is not eligible does not block a later eligible job. No global order is assumed across jobs that are compatible with different sets of workers.
- A running job is not preempted to make room for another client's job. The share is counted in jobs, not in their expected duration.
- There are no priority classes and no shares for groups (a team, CI): every connection is equal. Differences between workers or users are left to other means (such as which capabilities workers register), not to this requirement.
- Waiting for an eligible worker, including waiting because other clients are served in turn, is a normal wait. The error when no compatible worker is registered ([waiting for workers](#waiting-for-workers)) is not caused by it.
- When a client disconnects, its jobs that are still waiting are dropped without being run, and its running jobs are stopped as described under [interruption](#abnormal-cases). A client that has gone away does not keep using workers.

**Limits on the number of jobs in flight.**

- The broker has a limit on the jobs that one client may have in flight (submitted and not finished), and tells the client the limit when it connects. A submission beyond the limit is refused with an error that names the limit; it is not queued silently. The limit bounds the work that the broker keeps for one client.
- The build tool also has its own limit on jobs in flight. It has a default and can be set in the [settings](../build-sources/settings.md) or for a single run. The effective limit is the lower of this and the broker's.
  - A ready Action beyond the limit waits in the build tool and is submitted, in the order it became ready, when a job finishes.
  - An Action waiting for its dependencies is not submitted, so the limit cannot stall a build.
- Neither limit is a setting of what a build produces: they do not enter an Action key and do not change a result.
- The limits are safeguards, not the mechanism of fairness: fairness is guaranteed by the broker whatever the clients do (a client with no limit, or with a large one, cannot take more than its share while others wait).
- An attempt that several targets share within a build ([duplicate Actions](#duplicate-actions-within-the-same-build)) counts once.

**Showing why something waits.** "Slow for no visible reason" is a defect of its own. For a waiting job, the broker tells the client what it knows that explains the wait:

- the number of compatible registered workers and how many are busy;
- the number of jobs waiting for compatible environments, and how many other clients have such jobs;
- where known, the order in which the job will be served. Jobs can have different compatible workers, so a position applies to one execution environment or is marked as an estimate;
- if no compatible worker is registered, which execution requirements are not met.

The build tool shows this for waiting Actions. It also says when its own side holds an Action back, and which in-flight limit does so. What a broker cannot tell does not stop the rest from being shown. The output must not flood; its form and refresh interval are [design](../../design/execution/cli.md) matters.

## Abnormal cases

Actions are hermetic, outputs remain only inside the worker's sandbox, and publication to the cache is only on success and first write wins ([Action Cache](../caching/action-cache-identity.md)). Therefore, running an Action again does not change the meaning of the result. On this premise, the following is defined.

- **Loss of a worker before visible early publication**: If a worker is lost while executing an Action (the connection is cut, or the lease below expires) and no [early output](#artifact-readiness-action-completion-and-final-outcomes) has become visible, the Action is **run again** on another worker.
  - There are **at most 3 attempts**, including the first. If all are lost, the Action fails with an error that says how many attempts were made.
  - An early event is visible only once consumers can retrieve its complete immutable content and the build tool has accepted it.
- **Loss of a worker after visible early publication**: Once an early event is visible, loss of that producer is a terminal failure of the logical Action and is not retried. A replacement attempt could produce another digest for a path whose first immutable digest has already selected dependent executions. Dependent Actions whose input snapshot is immutable keep the ordinary worker-loss retry rule. Published objects are not regarded as proof of producer success.
- **What is not retried**: A failure of the Action itself (non-zero exit status, timeout, missing declared outputs, or changed early bytes) is the **result** of the Action and is not retried. An error in the worker's processing, such as a missing input object or an unreadable Action object, is also returned as an error of that job and is not retried (because the cause is not necessarily fixed by another worker).
- **lease**: A worker must return the result within the Action's timeout plus 30 seconds of being handed the job, not counting the time that the [timeout does not count](action-semantics.md#timeout). Otherwise it is treated as lost and its connection is closed.
  - An early event does not renew the lease or release the job's in-flight capacity.
  - The lease is control information in the request to the broker, which does not interpret the Action.
- **Interruption by the user / termination of the build tool**: When the connection between the build tool and the broker closes, the worker stops the running Action and all its descendants ([process containment](action-semantics.md#action-process-containment), [interruption by the user](build-results.md#interruption-by-the-user)) and discards the result.
  - No early event is accepted after cancellation or timeout is observed. Snapshots accepted earlier are not rolled back, and are kept as long as [in-flight use](../storage/retention-and-gc.md#in-flight-use-of-early-artifacts) requires.
  - If the worker is lost, something independent of it cleans up its processes.
- **fail-fast**: After a failure, new Actions are not started. Actions that are already running are waited for until completion.
- Duplicates of the same Action across multiple clients or builds (dedup) are not handled. Within the same build, requests for the same Action [share an attempt as long as it satisfies their execution requirements and their timeouts are the same](#duplicate-actions-within-the-same-build).

## Open questions

- Whether fairness should later account for the expected duration of jobs (the timeout is known), for groups or for weights. None of these is part of the requirements above.

Related: [execution overall](spec.md), [worker demand and pool lifecycle](worker-scaling.md), [broker protocol](../distribution/broker-protocol.md), [Action Cache identity](../caching/action-cache-identity.md).
