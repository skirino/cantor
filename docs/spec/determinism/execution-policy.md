# ExecutionPolicy and distinguishing tests

## Purpose and scope

This spec defines the execution policy for selecting deterministic / chaos execution only for the Actions / tests that need it, and the difference from native tests. The deterministic executor is not made a precondition of the whole build system or a required backend.

## ExecutionPolicy

On Linux x86_64, Hermit is tried as a selective execution policy.

```text
ExecutionPolicy
  = Normal
  | Deterministic HermitConfig
  | Chaos HermitConfig Seed
```

A deterministic executor is not applied uniformly to all Actions. Initially it is limited to codegen, flaky tests, reproducibility checks, debugging of failing runs, etc., and the supported range and performance are verified on real workloads.

Rather than making a large parallel build inside an Action into one deterministic Action, a configuration that runs independent Actions in parallel with an outer engine is preferred. The detailed settings applied to Hermit and the Action key are defined by [selective execution with Hermit](hermit.md), which is the authoritative source.

## ExecutionPolicy and platform

`Deterministic` / `Chaos` can be used only when the platform of the Action (corresponding to the configuration) is Linux x86_64. If it is specified for an Action on an unsupported platform, **it is an error**.

- There is no fallback to `Normal` and no silent switch to a worker of another platform. This is because the policy is a difference in meaning that enters the Action key, and also does not change the correspondence of configuration / platform.
- The error is detected at graph validation time, from the combination of the platform and the policy of the requested Action. It does not take the form of failing after execution has started.
- The error includes the relevant target / Action, the specified policy, its platform, and the supported platforms.
- When supported platforms are added, the target platforms of this rule are updated.

Who selects the policy (whether the rule author fixes it in the Action, or the user selects it in the build / test invocation) is undecided. In either case, the error rule above does not change.

## Distinguishing tests

| Test execution | What it checks |
| --- | --- |
| native | Actual parallelism and performance |
| deterministic | Reproducibility with a fixed seed / schedule |
| chaos | Exploration of multiple reproducible schedules |

If `test + seed` is made an independent Action, chaos exploration can also be cached and run in parallel. Passing every time with a fixed schedule is not a proof that there is no race, so deterministic tests and exploratory tests must not be confused.

## Position of non-standard executors

DeCl is a base for deterministic machine code and a dedicated runtime API, and is not an alternative executor that wraps ordinary Linux builds / tests as they are. rr is useful for replay after recording, but does not guarantee determinism of the first run. Including DetTrace and Antithesis, these are not made standard Action executors and serve as a reference for future research and debugging integration.
