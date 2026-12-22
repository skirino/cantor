# Spike: per-Action descendant containment on macOS

Issue: `cantor-u9f6`, with implementation assigned to `cantor-o0el`. Checked on macOS 26.7.3 with the Command Line Tools SDK, 2026-12-22.

## Question

Can a per-Action mechanism clean up descendants that leave the original process group or lose their original parent, without using process names, killing another Action, or waiting forever on inherited output descriptors?

## Candidates tested independently

**A temporary launchd job is not cleanup.** A C fixture was submitted with `launchctl submit`. Its terminal descendants ignored TERM. Both ordinary successful service exit and explicit `launchctl bootout` returned without killing direct/double-fork descendants and spawned descendants using `POSIX_SPAWN_SETSID` or `POSIX_SPAWN_SETPGROUP`. Launchd's documented `AbandonProcessGroup=false` behavior addresses the job process group, not all descendants after detachment. Consequently launchd is retained only as a source of inherited coalition membership.

**Coalition lifecycle calls are not a substitute either.** XNU `coalition_terminate()` prevents future spawn-into-coalition operations but explicitly permits existing members to fork. Coalition management syscalls and spawn attributes are nonpublic. The prototype did not rely on those operations or on the private `kern.coalition_pid_list` interface; its buffer in the reviewed implementation is limited to 512 PIDs.

**Endpoint Security is not today's baseline.** `es_new_descendants_client()` in the installed SDK declares entire-subtree visibility, but Apple lists it for macOS 27+ and it requires `com.apple.developer.endpoint-security.client`. This host cannot execute it. It also has no documented subtree freeze or recursive kill operation. An event-driven token list would still need a termination mechanism, so ordinary current-macOS functionality cannot be gated on an unvalidated ES prototype.

The API review also rejected process-group/session changes (escape by those very operations), kqueue-only descendant registration (registration races and unsupported recursive `NOTE_TRACK`), responsibility scans (not stable process ancestry), process accounting (retrospective, globally privileged), and PID/PPID scans (reparenting and PID-reuse races).

## Coalition-reaper prototype

The prototype used:

- one unique `launchctl submit` job per simulated Action;
- `proc_listallpids`, with per-PID coalition filtering through XNU `PROC_PIDCOALITIONINFO` flavor `20`;
- process identity `(unique_id, pid_version)` through XNU `PROC_PIDUNIQIDENTIFIERINFO` flavor `17`;
- `task_name_for_pid` and `TASK_AUDIT_TOKEN` to obtain an audit token;
- `proc_signal_with_audittoken` for STOP and KILL, never a bare-PID kill;
- repeated census/STOP rounds until the same identities were all stopped twice in a row, then KILL of that set and further census rounds until empty.

`20` and `17` are **private XNU interfaces**, not names exposed by the public SDK. Their definitions and layout were taken from the corresponding XNU source, not discovered in a supported header. `proc_listallpids` and audit-token signalling do not make this overall design public-only. Compatibility preflight, exact record-length checks, and fail-closed behavior are therefore prerequisites for implementation. The selected design and its limits are in [design: macOS containment](../../design/execution/macos-containment.md).

During the tests, members disappeared between census and `task_info`, and process-info calls could return zero bytes while a killed member was exiting. These were treated as disappearance followed by another census, not as permanent errors or proof of emptiness. Census-set comparison includes both PID and `unique_id`, not only PID counts. The final empty census is essential after KILL.

## Observed results

The standalone native C reaper, not just theoretical API documentation, produced these results:

| Scenario | Observation |
| --- | --- |
| Direct fork, with the final descendant in a new session | Coalition member found and killed after Action root return |
| Double fork; intermediate parent exited; final descendant called `setsid` | Reparented member found and killed |
| `POSIX_SPAWN_SETSID` | Spawned member survived service bootout but was found and killed by coalition reaping |
| `POSIX_SPAWN_SETPGROUP` | Same; the original job process group was not used for discovery |
| Every terminal fixture ignored SIGTERM | STOP/KILL still reached an empty coalition |
| Two simultaneous jobs with separate coalitions | Reaping A killed A and its released descendant; B's root and idle descendant stayed alive |
| Action root/supervisor killed before reap | The remaining descendant was still found by coalition ID and killed; reaping B was not attempted |
| Rapid producer recursively forking `setsid` children while reaper runs | Converged to an empty census in repeated stress runs (23 and 62 rounds in the last two) |
| Quiesced 800-child attempt | Reached at most 89-92 live members because descendant fork calls hit a host/fixture process-creation ceiling; did **not** validate enumeration above 512 |

A surviving zombie PID is not counted as a running leak. The concurrent assertion checked the other coalition's processes both before and after reap. These experiments cover detached-membership behavior and termination; they do not establish security against a cooperating same-UID process outside the job that can send signals or kill the supervisor.

The prototype kept a hard iteration cap to avoid wedging its test harness. Reaching the cap is failure, not an empty-coalition result. Production code also needs a monotonic operation deadline, persistent quarantine, and independent recovery rather than silently abandoning remaining members.

## Scope and remaining validation

This spike tested the containment primitive after normal root return and immediate cleanup invocation. Timeout and cancellation call the same termination phases but were not wired through `cantor.proc.runCancellableUntilEnv`; likewise no native launchd output-forwarding runner was integrated. Existing worker tests establish the current 124/143 and unresolved-drain behavior, while `cantor-o0el` must demonstrate their preservation after integration.

The “supervisor death” experiment killed the root of the launchd job and then independently invoked the reaper using the retained coalition ID. It validates recovery from that metadata, not yet automatic liveness detection or restart of the persistent service. Those remain explicit implementation tests.

No claim is made that two stopped censuses are a formal kernel-provided atomic subtree operation. It is a tested stop/rescan algorithm over inherited membership, with conservative audit-token signalling and empty-census admission. The private ABI itself has no compatibility guarantee, hence fail-closed preflight is part of the mechanism rather than an optional hardening exercise. A supported ES-or-later mechanism should replace this only after equivalent race, recovery, packaging, and entitlement tests pass.
