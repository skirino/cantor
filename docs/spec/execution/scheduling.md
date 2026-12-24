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

Materialization, producer success reporting, final success progress, Provider evaluation depending on generated content, dynamic expansion, and test admission remain final-result operations. A dependent Action may start as soon as all of its actual Artifact inputs are ready, but its target's success is gated by final success of every upstream target whose early output it consumed. Dependencies not represented by an actual Artifact input, including ordering and test dependencies, remain final-success barriers. Every output not published early remains unresolved until final successful collection; producer failure fails those unresolved waits rather than leaving them pending indefinitely. Sharing of an attempt and its early Artifact bindings follows the rules for [duplicate Actions](#duplicate-actions-within-the-same-build); completed results are reused under the ordinary Action-key rules. Scheduling, capacity, fairness, and failure handling remain unchanged except for the readiness and no-retry rules below. See [design: early outputs](../../design/execution/early-outputs.md) for the execution forms.

## Duplicate Actions within the same build

Within one build, requests for the same Action key share a successfully completed result under the ordinary Action-key rules. A queued or running attempt is also shared when multiple targets request the same Action (for example, acquisition of the same toolchain), but only when that attempt satisfies every sharing request's execution requirements and every sharing request has the same [timeout](action-semantics.md#timeout). Before worker selection this is determined from the requirements the attempt will use; after selection, the selected execution environment must satisfy them.

- A later request whose requirements are not satisfied by an existing attempt, or whose timeout differs from that attempt's, does not inherit that attempt or its early events merely because the Action keys match. It requires a separate eligible attempt, so completion of the build's requests can involve multiple attempts with the same Action key but different execution requirements or timeouts. Once an attempt has successfully completed, result reuse follows the Action key and [cache identity rules](../caching/action-cache-identity.md), not the timeout of that attempt or the capabilities of the worker that happened to execute it.
- If a shared execution fails, the same failure is returned to the requests sharing that attempt. Since failures are [not cached](../caching/action-cache-identity.md), they are run again in the next build.
- Duplicates across multiple clients or builds are not deduplicated ([abnormal cases](#abnormal-cases)).

## When the remote infrastructure cannot be reached

- If the specified remote (broker, object storage) cannot be reached at the start of the build, it is an **error**. It does not silently switch to local execution, because the meaning of the result would change depending on platform differences (Linux Actions cannot be run on macOS) and on whether the cache is shared.
- If the user wants to run locally, the user explicitly states in the [settings](../build-sources/settings.md) that remote is not used.
- If the connection to the broker is lost midway through the build, it follows [broker replacement and reconnection](worker-scaling.md#broker-replacement-and-reconnection).

## Waiting for workers

- If all workers compatible with an Action's resolved execution requirements are in use, the Action waits (is put in a queue). Compatibility includes platform, base environment, and any additional capability requirements ([worker capabilities](worker-capabilities.md)).
- If no compatible worker is registered and none appears after a certain time, it is an error (a pool that can still provide one is covered by [provisioning](worker-scaling.md#provisioning-drain-and-scale-to-zero)). A registered worker with a different platform, base environment, or insufficient capabilities does not prevent this error. The waiting time can be set in the [settings](../build-sources/settings.md).
- While the local worker is in the middle of starting up, it waits until registered ([local execution](local-execution.md)).

## Sharing a broker and workers

A broker and its workers can be shared by several clients at the same time, for example the build tools of the members of a team and CI runners. The clients do not coordinate with each other; what keeps them from harming one another is the broker, with a limit on the client side as a safeguard.

**What a client is.** A client is a **connection (or equivalent isolated broker-session boundary) that belongs to one build invocation**. It is not the person, the machine, a resident engine process, or the credentials behind it. When a resident engine or local pool serves multiple concurrent builds, each build keeps its own broker-client boundary, in-flight accounting, cancellation, and fair share ([resident engine](../planning/resident-engine.md)). This is deliberate: CI runners often use one identity and run many builds in parallel, and each of those builds is expected to make steady progress, so each run is given its own share; a person who starts two builds likewise gets two shares. Authentication ([broker protocol](../distribution/broker-protocol.md)) decides who may use the broker, and does not change the unit of fairness.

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
- The build tool also limits the jobs it has in flight, with a value of its own that has a default and can be set in the [settings](../build-sources/settings.md) and for a single run. It never exceeds the limit that the broker told it: the effective limit is the lower of the two. A ready Action beyond the effective limit waits in the build tool and is submitted, in the order in which it became ready, when a job finishes. An Action that is waiting for its dependencies is not submitted, so the limit cannot stall a build.
- Neither limit is a setting of what a build produces: they do not enter an Action key and do not change a result.
- The limits are safeguards, not the mechanism of fairness: fairness is guaranteed by the broker whatever the clients do (a client with no limit, or with a large one, cannot take more than its share while others wait).
- An attempt that several targets share within a build ([duplicate Actions](#duplicate-actions-within-the-same-build)) counts once.

**Showing why something waits.** "Slow for no visible reason" is a defect of its own. The broker tells the client, for a job that is waiting, what it knows that explains the wait: the number of compatible registered workers and how many of them are busy, the number of jobs waiting for compatible environments, how many other clients have such jobs waiting, and any available information about the order in which the job will be served. Because jobs can have different compatible worker sets, a reported ordering position applies to a particular execution environment or is identified as an estimate rather than a single global position. If no compatible worker is registered, the explanation identifies the unsatisfied execution requirements. The build tool shows this for the Actions that are waiting, and says so when the reason is its own limit (the Action is held back by the in-flight limit, and which limit). The information is shown as far as it is known: a broker that cannot tell some of it does not stop the build tool from showing the rest. How often it is refreshed, and its form, are [design](../../design/execution/cli.md) matters; it must not flood the output.

## Abnormal cases

Actions are hermetic, outputs remain only inside the worker's sandbox, and publication to the cache is only on success and first write wins ([Action Cache](../caching/action-cache-identity.md)). Therefore, running an Action again does not change the meaning of the result. On this premise, the following is defined.

- **Loss of a worker before visible early publication**: If no [early output](#artifact-readiness-action-completion-and-final-outcomes) has become visible and a worker is lost while executing an Action (the connection is cut, or the lease described below expires), that Action is **run again** on another worker. The attempts, including the first execution, are **at most 3**. If it is lost all three times, it is a failure and is returned as an error that includes the number of attempts. An early event is visible only once its complete immutable representation is retrievable by consumers and accepted by the build tool.
- **Loss of a worker after visible early publication**: Once an early event is visible, loss of that producer is a terminal failure of the logical Action and is not retried. A replacement attempt could produce another digest for a path whose first immutable digest has already selected dependent executions. Dependent Actions whose input snapshot is immutable keep the ordinary worker-loss retry rule. Published objects are not regarded as proof of producer success.
- **What is not retried**: A failure of the Action itself (non-zero exit status, timeout, missing declared outputs, or changed early bytes) is the **result** of the Action and is not retried. An error in the worker's processing, such as a missing input object or an unreadable Action object, is also returned as an error of that job and is not retried (because the cause is not necessarily fixed by another worker).
- **lease**: The grace period from handing a job to a worker until the result is returned is the Action's timeout plus 30 seconds. A worker that does not return a result after this is treated as lost (the connection is closed). An early event neither renews this lease nor releases the job's in-flight capacity; it precedes, rather than replaces, the final result. The lease is control information included in the request to the broker, and the broker does not interpret the contents of the Action.
- **Interruption by the user / termination of the build tool**: When the connection between the build tool and the broker is closed, the worker stops the running Action and its recursive descendants following [Action process containment](action-semantics.md#action-process-containment) ([interruption by the user](build-results.md#interruption-by-the-user)). The result of a stopped Action is discarded. After terminal cancellation or timeout is observed, no further early event is accepted. Previously accepted immutable snapshots are not rolled back; their retention follows [in-flight use of early Artifacts](../storage/retention-and-gc.md#in-flight-use-of-early-artifacts). Worker loss leaves containment recovery to an owner independent of that worker.
- **fail-fast**: After a failure, new Actions are not started. Actions that are already running are waited for until completion.
- Duplicates of the same Action across multiple clients or builds (dedup) are not handled. Within the same build, requests for the same Action [share an attempt as long as it satisfies their execution requirements and their timeouts are the same](#duplicate-actions-within-the-same-build).

## Unverified assumptions and open questions

- Whether fairness should later account for the expected duration of jobs (the timeout is known), for groups or for weights. None of these is part of the requirements above.
- The default values of the two limits.
- Confirm the termination conditions, the inspection range of the necessary closure, and cache efficiency when evaluation, dynamic expansion, and execution overlap.
- Handling of storage abnormalities (cannot connect, write fails). The case where the connection to object storage is lost midway through a build.

Related: [execution overall](spec.md), [worker demand and pool lifecycle](worker-scaling.md), [broker protocol](../distribution/broker-protocol.md), [Action Cache identity](../caching/action-cache-identity.md).
