# Worker demand, pool lifecycle and interruptible capacity

## Purpose and scope

Defines what a remote execution service must make known so that the number of workers can follow demand, how workers enter and leave the service without losing work, what happens when the broker is replaced, and the conditions under which developer machines contribute capacity. It does not choose a deployment platform, a scaling controller, a formula for the number of workers, or a form for the observations.

## Terms

- **Worker slot**: the unit of concurrent execution capacity that a worker declares ([matching and dispatch](worker-capabilities.md#matching-and-dispatch)). A worker process, container or machine can have several slots.
- **Capacity class**: how much the capacity can be relied on, and who controls the machine. **Managed** capacity is operated for the service. **Volunteer** capacity, such as a developer's machine, is [interruptible and not controlled by the service](#developer-machines-as-workers).
- **Pool**: a set of workers of one capacity class that is provisioned as a unit and offers the same execution environments. A pool has a stable identity within a broker, independent of the workers that are registered at any moment, so that it exists when it has none. A **scaled pool** is one whose number of workers is changed to follow demand.
- **Demand for a pool**: the Actions that a slot of that pool could run.

## Demand

The demand that a scaled pool has to carry consists of three disjoint quantities.

| Name | Meaning |
|---|---|
| **Q** | ready Actions waiting at the broker that the pool is eligible to run |
| **R** | Actions occupying slots **of that pool** |
| **H** | ready Actions compatible with the pool that a build tool has not submitted because of its [in-flight limit](scheduling.md#sharing-a-broker-and-workers) |

- Q alone is not a measure of demand. It falls to zero when every Action has been handed to a worker, which would invite removing the busy workers; and the in-flight limit keeps a large backlog out of the broker, which would hide the need for more.
- R counts only the pool in question. An Action running on another pool or capacity class does not count, or the pool would be kept large for work it does not carry.
- An Action occupies a slot from dispatch until the worker has published its outputs and the final result is accepted, or the attempt has ended otherwise.
- An Action waiting for a dependency is in none of the three.
- An Action compatible with several pools is waiting once. Observations must allow a consumer not to add it once per pool.
- **H is a report, not a job.** A build tool reports how many Actions it holds back, by execution requirements. A report grants no dispatch, starts no lease and is not counted against the in-flight limit. It expires unless it is renewed within a stated validity period, and it is withdrawn when the build's connection ends. The broker shows expired reports as no longer current rather than keeping their counts.

## Observations

A broker that serves a scaled pool makes the following available to an authorized observer, without depending on any particular monitoring system.

- Q, R and H for each pool, and by the execution requirements where these differ within a pool.
- Slots registered, idle, busy and draining. Slots and worker processes are reported as different things; the number of processes or containers is not a measure of capacity.
- The age of the oldest waiting Action.
- **Unsatisfiable demand**: waiting Actions that no registered or provisionable pool can satisfy, with the requirements that are not met.
- Signals for diagnosis: waiting time and execution time, worker losses, retries, cancellations, and Actions that failed for reasons of the service rather than of the Action.

Requirements on the observations:

- Each observation carries the time at which it was true. A consumer can tell how old it is.
- **Failure to observe is not zero demand.** An observation that cannot be made, is stale, or covers only part of the state is reported as such. A consumer must not remove capacity on the strength of it.
- After a broker starts or is replaced, its counts are incomplete until the clients and workers have had the opportunity to reconnect, and are reported as incomplete for that time.
- The values by which observations are distinguished come from a bounded set such as pools, capacity classes and requirement sets. Job, Action, target, build or client identifiers are not among them.
- Observing requires authorization. A credential for observing does not permit submitting jobs or registering workers ([authentication and roles](../distribution/broker-protocol.md#authentication-and-roles)).

## Provisioning, drain and scale to zero

- A broker can know pools that have no registered worker and the environments they will provide (**provisionable**). An Action that only such a pool can run **waits**: the absence of a registered worker is not yet an error. The wait is bounded by a time limit, after which the error says that the pool did not provide a worker.
- An Action whose requirements no registered and no provisionable pool satisfies is unsatisfiable. When the broker knows its pools, it may report this at once; otherwise the rule of [waiting for workers](scheduling.md#waiting-for-workers) applies.
- **Scale from zero**: demand for a pool without workers is observable as Q and H like any other.
- **Drain**: a worker that is to be removed tells the broker, or the broker is told. A draining worker receives no new Action. Its running Actions continue until their outputs are published and their results accepted; only then is the worker idle and removable. Removing a worker in a planned way goes through drain.
- A drain can have a deadline. Actions still running at the deadline are stopped, and the worker counts as [lost](scheduling.md#abnormal-cases) for them.
- A pool is reduced to zero workers only when a current and complete observation shows Q, R and H of zero for it. Work that arrives during the removal waits for a new worker; it does not fail.
- A stopped Action is cancelled within a bounded time, including its descendants ([process containment](action-semantics.md#action-process-containment)). Retries stay within the [attempt limit](scheduling.md#abnormal-cases).

## Broker replacement and reconnection

A broker may lose all of its job state, for example when it is restarted or replaced. It is not required to store that state durably. A build that is still running continues.

- A build and its Actions have identities that do not depend on the broker. Each connection of a build to a broker is a **session** with its own identity.
- When the build tool reconnects, it invalidates the previous session, asks for the old session's waiting and running work to be cancelled where that is still possible, and submits again **only the Actions without an accepted final result**. Results already accepted are kept.
- Messages of an invalidated session, including late results and early events, are rejected. Neither a broker nor a build tool applies them to the current session.
- A worker that loses its session stops the Actions of that session, and reports itself idle only after they and their descendants have ended. It does not carry an old attempt into a new session.
- An attempt that had [visibly published early output](scheduling.md#artifact-readiness-action-completion-and-final-outcomes) and is lost in this way is a terminal failure of its Action, as for any other loss of its worker. Actions that only consume such an input are resubmitted as usual.
- Replacement does not reset the attempt limit for an Action whose attempts the build tool knows to have started. The number of reconnections of one build, and the time spent reconnecting, are bounded; after that the build fails and says that the broker could not be reached. It does not switch to local execution.

**Execution is at least once.** A cancellation may not reach a worker that is cut off, so an Action can run more than once and two attempts can overlap. The result of a build stays unique through the rejection of stale messages and through [first write wins](../caching/action-cache-identity.md#meaning-of-an-entry). Effects outside the declared outputs are not covered: the service gives no exactly-once guarantee for an Action that changes something external, and a rule must not rely on one. Such an Action has to tolerate being repeated.

## Developer machines as workers

A developer's machine can contribute idle capacity. It is volunteer capacity: it may sleep, lose its network or be withdrawn at any time, and the service does not control what runs on it.

- **Enrollment**: a machine registers with a credential that is issued for it or its owner, limited to the pools and the storage access it needs (read-only for `unison-objects/`, as for [every worker](../storage/logical-stores.md#storage-paths)), and revocable without affecting other workers. A revoked worker receives no further Action, and its results are not accepted.
- **Classes**: the capacity class of a worker is determined by its credential, not by what the worker claims about itself.
- **Routing**: volunteer capacity can be given any Action whose execution requirements it satisfies. Actions are not classified by the sensitivity of their inputs or by their external side effects. Inputs, including environment variables, are not meant to carry secrets; keeping them out is the responsibility of whoever declares the Action.
- **Limits**: the owner sets the CPU, memory, disk and concurrency a machine offers. The limits are enforced, not merely advertised, and the worker declares no more slots than they allow. Isolation requirements for Actions are the same as for managed workers.
- **Interruption**: a planned withdrawal (the owner wants the machine back, it is about to sleep) goes through drain where time permits and otherwise stops the Actions and says so. An Action stopped in that way, or by an unplanned withdrawal, is lost with its worker. The interruption is not a result of the Action, but the attempt limit and the rule for [early output](scheduling.md#abnormal-cases) apply to it, so it can make the Action fail. Volunteer capacity is not counted in the R of a managed pool.
- **Shared caches**: a result produced on volunteer capacity is treated like any other. It is written to a remote cache when writing to that cache is configured, so that other builds can reuse it. The Action key does not identify the worker, so a wrong or malicious result is reused in the same way. Keeping a shared cache trustworthy is a matter of operation: if its users cannot accept results from volunteer capacity, builds that can use volunteer capacity are not configured to write to it, and it gets nothing to reuse from them. The origin of a published entry can be determined, so that the entries of a revoked worker can be withdrawn.

## Open questions

- How a build tool tells that a new broker has replaced the one it knew, as opposed to the same one after a short disconnection, and whether the latter may resume without resubmitting.
- The default time limits (provisioning wait, drain deadline, reconnection, validity of held-back demand).
- Whether results from volunteer capacity are verified, for example by running a sample again.
- Fairness between pools of different classes when an Action is compatible with both.

Related: [scheduling](scheduling.md), [execution requirements and worker capabilities](worker-capabilities.md), [broker protocol](../distribution/broker-protocol.md), [trust boundary](../hermeticity/trust-boundary.md), [Action Cache identity](../caching/action-cache-identity.md).
