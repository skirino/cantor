# macOS per-Action descendant containment

Corresponding specs: [Action semantics](../../spec/execution/action-semantics.md), [Scheduling](../../spec/execution/scheduling.md), and [Local execution](../../spec/execution/local-execution.md).

Requirement satisfied: recursively terminate every child belonging to an ordinary or Function Action, including after detachment and worker loss, without terminating another Action or indefinitely waiting for captured output.

## Decision

Use a **unique temporary launchd job for each Action child**, a **trusted per-child supervisor**, and an **independent native containment service**. The launchd job supplies a resource-coalition identity inherited across process creation, regardless of subsequent changes to the process group or session. The containment service stops, enumerates, and terminates coalition members. Removing the launchd job is not itself cleanup.

This selection uses the undocumented XNU `proc_pidinfo` flavors `PROC_PIDCOALITIONINFO` (`20`) and `PROC_PIDUNIQIDENTIFIERINFO` (`17`). These constants and layouts are absent from the installed public SDK headers. `proc_listallpids`, `proc_pidinfo`, `task_name_for_pid`, `TASK_AUDIT_TOKEN`, `proc_signal_with_audittoken`, and the `libbsm` audit-token conversion functions supply the remaining operations. This is therefore an **explicit private-XNU compatibility dependency**, not a supported public Darwin containment API. The compatibility checks and operational consequences below are mandatory; a best-effort private-API fallback is not acceptable.

The empirical basis and rejected alternatives are in [the containment spike](../../development/spikes/macos-action-containment.md). The public Endpoint Security descendant API is a future investigation once macOS 27 can be tested with the required signing entitlement. It supplies observation, not an atomic kill-tree operation, so it does not by itself replace this design.

## Components and ownership

```text
worker ──registers child──> persistent containment service
  │                              │ independent launchd KeepAlive job
  │                              ├── registry (outside every Action sandbox)
  │                              └── stop / freeze-kill / recover
  │
  └──launchctl bootstrap──> per-child launchd job (unique coalition)
                             └── trusted native supervisor
                                   └── existing sandbox wrapper and Action child
```

- A Function Action has two registrations, one for `--stage-fn` and one for `--run-fn`. They retain their existing sequential execution, common absolute monotonic deadline, cancellation promise, and heap limits. There is no attempt to share a coalition between the two stages.
- The same launch boundary serves ordinary commands, early-output command Actions, built-in fetch children, and external discovery children. Function staging is not exempt because its argv names a trusted subcommand: deserialized code and its descendants execute in that child too.
- The per-child supervisor is launched as the root of the temporary job. It writes its coalition ID and direct child's exit information only to a worker-owned control directory inaccessible to the Action sandbox. It does not let Action-controlled argv write status records.
- Each label contains a cryptographically random registration nonce. Labels are never derived only from a PID, target name, or other reusable identifier. The registration contains the label, coalition ID, real UID, worker connection/generation, state, and control paths. Updates are atomic and persistent until an empty census has been observed and the launchd job has been removed.
- The containment service is a separate per-user `launchd` job with `KeepAlive` and `RunAtLoad`. It is not in an Action coalition and does not share the lifetime of a worker. A worker must confirm that this service is ready before submitting an Action. No registration or execution falls back to process-group-only cleanup when the service is unavailable.
- The service job declares `ProcessType` `Interactive`; without a type `launchd` limits its resources and startup can exceed the readiness bound on a loaded host. An idle service (empty registry) removes its own job before it ends, so that no job stays loaded for a store that may be gone. A worker that waits for readiness bootstraps an absent job, starts an exited service with `launchctl kickstart` (without `-k`, so that concurrent waiters do not kill a starting one), and replaces the service only after the whole bound has passed. The wait ends early when the Action it is for is cancelled or has expired, so that the worker is freed at once.
- The service reaps a supervisor as soon as it sees its exit record, while the owning worker is still waiting for it. The worker therefore tests the supervisor's liveness before it reads the exit record; in the other order a finished Action can look like a lost one. A lost or never-ready supervisor is reported with its reason on the Action's stderr.
- The service is a recovery mechanism, not an assumption that an operating-system daemon cannot fail. Restarting it replays every nonterminal registration, kills the corresponding coalition, and only then removes its job and registration. Crash-to-restart recovery is eventual cleanup; the design does not claim an instantaneous kernel guarantee comparable to a PID namespace.

A same-UID process outside the containment boundary can interfere with signalling or kill a supervisor. Seatbelt policy and host-user separation remain necessary security boundaries; the coalition only identifies descendants. No stronger protection against a cooperating external same-UID process is claimed.

## Submission and launch

1. Generate a registration and reserve its control directory. Submission must report failure if the compatibility probe or service handshake has not succeeded this boot.
2. Write the Action's argv (NUL-terminated strings, which the supervisor reads; a property list cannot carry every byte) and the job's property list into the registration, and start the unique job with `launchctl bootstrap`. The job declares `ProcessType` `Interactive`: `launchd` limits the CPU and I/O of a job without a type, including every job made by `launchctl submit`, and on a loaded host such an Action runs several times slower than a directly started process. The job has no `KeepAlive`, so `launchd` never runs an Action a second time. Its stdout and stderr are dedicated files in a per-Action output directory separate from the registration. Standard descriptors are not assigned to an Action-visible registry file. The worker pre-creates both control and output directories as `0700`; the supervisor requires the control directory to stay `0700`. Both directory descriptors must be non-symlinks owned by the worker UID. launchd can widen log-parent permissions to `0744`; these remain separate from the recovery records and do not invalidate the supervisor's control-directory check.
3. The supervisor obtains its coalition ID before starting the Action and performs an atomic ready-state write. It establishes the worker-liveness connection, then runs the existing sandbox wrapper with its input and network policy. The worker does not treat launchctl's successful return as proof that the Action started or became contained.
4. Drain both output files concurrently from their initial offsets. Normal completion collects both streams after child termination and successful containment teardown. Timeout and cancellation never wait for a trailing output drain. They preserve the existing result mapping and at best return output from streams whose capture completed; containment teardown must not broaden this into a new guaranteed partial-output contract.
5. Keep early-publication terminal admission ahead of teardown exactly as in the existing runner. An accepted in-flight callback is allowed to finish, but cancellation/timeout admits no later event.

A native pipe-forwarding supervisor can replace output files later if it preserves these ordering rules. Output transport alone must never determine when containment is finished.

## Membership, identity, and safe signalling

The current process tree is irrelevant once a parent exits. Instead, a census dynamically grows its PID list and member storage, filters `proc_listallpids` by the registered coalition and UID, and excludes zombies. Membership is an immutable integer property observed through `PROC_PIDCOALITIONINFO`; it is not reconstructed through PPID, process group, session, responsibility, or command name.

For each candidate:

1. Read `(unique_id, pid_version)` using `PROC_PIDUNIQIDENTIFIERINFO` and recheck coalition membership. All equality checks include process identity, not PID alone. The private structure length and fields are checked exactly during the service compatibility probe.
2. Obtain the task's audit token using `task_name_for_pid` and `TASK_AUDIT_TOKEN`. Confirm that its PID and `pidversion` still match, then repeat coalition and unique-identity checks.
3. Send the signal with `proc_signal_with_audittoken`, never bare-PID `kill`. Audit-token signalling provides the final identity check in the kernel. A stale token, dead process, or concurrently changed execution is skipped and assigned to the next census; it is never redirected to a replacement PID.

`exec` may change `pid_version`, causing a conservative skip and rescan. Unexpected `EINVAL`, short records, permission failures, or process-list overflow indicate an unsupported ABI or incomplete census. They fail the registration and quarantine its sandbox; they do not convert results into a successful cleanup. A process disappearing or a zero-length record during teardown is handled as disappearance and still requires a final empty census.

## Teardown state machine

Output completion, direct-child exit, job removal, and an empty coalition are four different observations.

### Normal child return

1. The supervisor durably records the direct child's exit status and asks the service for normal teardown.
2. The service sends TERM by audit token to running members and allows the existing one-second grace, which ends as soon as the supervisor, which ignores TERM, is the only member left. Cancellation of a worker connection also closes early-output admission before this phase.
3. It runs **freeze-and-kill rounds**:

   - census the full coalition and send STOP to every member not stopped;
   - repeat until two consecutive censuses contain the same `(PID, unique_id)` members and every member is stopped;
   - send KILL by audit token to every member of that stable stopped set;
   - repeat the entire procedure if members remain, because exit and process-creation transitions are not instantaneous and a stopped set can change between observations;
   - finish only after a full empty census. Zombie references are not evidence of a live descendant, while disappearing records always trigger another census.

4. Remove the launchd job only after emptiness. `launchctl bootout`, `launchctl remove`, and successful supervisor exit are not substitutes for this operation.

The freeze phase prevents members from creating an unbounded successor after census. A production implementation uses a monotonic operation deadline to report a wedged teardown and leaves the registry and sandbox in quarantine for continued recovery; an actual nonzero census is never reported as successful completion.

### Timeout and cancellation

The worker closes early-output admission, records the established 124 or 143 outcome, stops waiting for unfinished output drains, and requests teardown. The result is returned only after containment teardown succeeds. Prelaunch cancellation still takes precedence and returns 143 without submitting a job; prelaunch expiry returns 124 without submitting a job. Between Function stages, an existing deadline is not renewed. A teardown result must never replace the recorded timeout/cancellation code with a launchd or service status.

### Worker or supervisor loss

EOF on the worker-liveness connection requests cancellation independently of the broker. The persistent service also watches registered worker generations and tears down their abandoned nonterminal registrations. If the per-child supervisor exits before its Action's empty census, the service retains enough coalition identity to clean up the entire job after that death. If the worker dies, its replacement does not reuse labels or registries and does not require surviving PPID relationships.

If the service itself crashes, launchd restarts it and startup recovery handles all surviving registrations. A worker checks recovery completion before it starts another Action. The broker may classify a worker as lost earlier, but an executor without a functioning containment service is unavailable for new work. Registry deletion, sandbox reuse/deletion, output finalization, and retry reporting are not proof that foreground or detached descendants have exited.

## Compatibility, packaging, and tests

`cantor-o0el` implements this boundary. Before execution, it probes `17` and `20` with a known same-coalition child, checks audit-token PID-reuse rejection, and proves recovery service registration on the actual OS release. Runtime isolation tests separately use known per-Action and unrelated launchd coalitions: while one Action is cancelled, the main process and detached descendant in the other coalition must retain their identities, advance independent heartbeat canaries, and record no TERM delivery. A failed probe makes the macOS executor explicitly unsupported for these launches. An explicit developer-only unsandboxed execution mode may retain old process-group behavior, but must not be presented as contained local execution.

Build and package the trusted native supervisor/service as worker infrastructure under `libexec`; do not depend on an Action-provided compiler or SDK. Development launcher discovery, installed packaging, sandbox read grants where applicable, and package tests must include both executables and their private-ABI preflight. No Apple Endpoint Security entitlement is required by the selected spike. Any later migration to that public API requires separate deployment validation.

The implementation tests must use explicit native `fork`, double-fork, `setsid`, `POSIX_SPAWN_SETSID`, and `POSIX_SPAWN_SETPGROUP` fixtures, not only shell backgrounding. The matrix covers normal return, timeout, and cancellation for ordinary Actions and both Function children; TERM-resistant descendants; an unrelated live concurrent Action; stdout/stderr in normal and terminal paths; exit 124/143; early-publication closure; worker and per-child supervisor death; and containment-service restart recovery. Tests must use an independent canary and per-Action PID/identity records, never `pkill -f` as a containment assertion. Include an actually observed census larger than the private sysctl's 512-PID buffer before relying on this enumeration strategy at that scale. With `CANTOR_TEST_CONTAINMENT_SCALE=1`, the ordinary containment suite grows one coalition until an independent census observes at least 600 members, then requires cancellation, exit 143, and a final empty census. This resource-intensive check is opt-in so it runs in isolation rather than competing with unrelated parallel tests for process slots; the initial spike alone did not reach this scale.
