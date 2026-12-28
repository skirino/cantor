# Hermit requirements on the worker

Spec: [selective execution with Hermit](../../spec/determinism/hermit.md) and [ExecutionPolicy](../../spec/determinism/execution-policy.md). This document covers what a worker's execution environment must provide before it can run `Deterministic` / `Chaos` Actions. It is provisional and nothing here is implemented.

Running Linux x86_64 is necessary but not sufficient: Hermit cannot simply be switched on for every such worker.

## What Hermit needs the PMU for

Hermit counts retired conditional branches (RCB) with the CPU's performance monitoring unit (the virtual PMU in a VM). It uses the count to:

- preempt a thread that makes no system calls, at a point intended to be the same in every run;
- advance virtual time (by default).

An inexact counter therefore breaks both reproducible time and `Chaos` replay by seed.

## Requirements

| Requirement | Why | Fixable on the worker |
| --- | --- | --- |
| Native Linux x86_64 | Hermit's only supported platform | No |
| A PMU whose RCB count passes Hermit's validation | Preemption and virtual time | Depends on the CPU. AMD Zen needs SpecLockMap disabled on the physical host ([rr wiki](https://github.com/rr-debugger/rr/wiki/Zen)), normally impossible from a guest |
| CPUID faulting (`cpuid_fault`) | Virtualizing CPUID. Without it Hermit runs only with `--no-virtualize-cpuid`, and the guest sees the host CPU | No |
| Permission to use `perf_event_open` | Opening the counter | Yes (`kernel.perf_event_paranoid`, or privileges) |
| Permission to create namespaces | Isolated execution; `--strict` cannot be combined with `--no-namespace` | Yes (AppArmor user namespace restriction, sysctls, container seccomp policy) |
| `libunwind` (including `libunwind-ptrace`) and `liblzma` | Linked dynamically by the `hermit` binary | Yes (install, or ship them with Hermit) |

## Checking a worker

`hermit host-capabilities` reports CPUID faulting, `/dev/kvm` access and the branch counter. Read the text, not only the status word: `exact-branch-counter: PRESENT` is also printed when perf events cannot be opened and no counter is armed. The counter is usable only if the report says validation passed.

Passing this report is not a proof that Hermit works. A candidate worker also needs runtime tests: reproduced time, randomness and PIDs; threads that sleep repeatedly; CPU-bound threads; `--verify`; and `--chaos` replay with the same seed.

## Dispatch (proposal)

- A worker probes at startup and advertises Hermit support as a capability of an execution environment ([worker capabilities](../../spec/execution/worker-capabilities.md)).
- A `Deterministic` / `Chaos` Action requires that capability. With no compatible worker it fails under the ordinary [waiting rules](../../spec/execution/scheduling.md#waiting-for-workers), without falling back to `Normal`.
- This is in addition to the platform check at graph validation time.

## Host selection

No host has passed yet. An x86_64 machine with an Intel CPU, either bare metal or a VM that exposes its PMU and CPUID faulting, is the likely choice; this is untested.

## Trial on an unsuitable host (2026-12-29)

Hermit 0.5.8 (commit `db30b50`), built in an amd64 Ubuntu 24.04 container. Host: Oracle OCI `VM.Standard.E2.1.Micro` (AMD EPYC 7551, Zen 1, KVM guest), Ubuntu 26.04. sysctls were left at their defaults (`perf_event_paranoid=4`, AppArmor user namespace restriction on).

The host has no CPUID faulting, so runs used `--cpu-profile x86-64-v2 --no-virtualize-cpuid`, and its PMU fails validation (`AmdSpecLockMapShouldBeDisabled`).

| Mode | Result |
| --- | --- |
| Unprivileged | Ran only with `--no-namespace --max-timeslice=disabled`. Threads that sleep repeatedly hung; PIDs differed between runs |
| root, with namespaces | Did not start (`perf_event_open`: `EACCES`), including with the timeslice disabled or `--no-rcb-time` |
| root, `--no-namespace` | Sleeping threads finished and `--verify` passed; virtual time differed between runs; CPU-bound Python threads hung (over 40 s, 0.45 s natively) |
| root, `--no-namespace --no-rcb-time` | Virtual time reproduced; sleeping threads hung |

No setting passed everything. The causes of the hangs were not investigated, so a host that meets the requirements above may still show them. Attributing the `EACCES` to `perf_event_paranoid` is also an inference.

## Open questions

- Whether Hermit support is one capability or separate ones (CPUID virtualization, precise preemption).
- Whether a worker without CPUID faulting may be accepted, given that results then depend on the host CPU.
- How the Hermit binary and its libraries are delivered to workers and identified in the Action key.
