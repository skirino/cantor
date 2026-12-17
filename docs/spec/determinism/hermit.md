# Selective execution with Hermit

## Purpose and scope

This spec defines, for applying Hermit to selected `Deterministic` / `Chaos` Actions only on Linux x86_64 because of Hermit's constraints, what is controlled, the Action key, and the limits of applicability. It does not include uniform application to all Actions or adoption as a required backend of the build system.

## Model

Hermit controls time, randomness, thread schedules, etc. inside the execution worker / container. The filesystem, external inputs, execution permissions and the external network, on the other hand, are separated out as subjects of control by the worker / container.

Hermit is not a security boundary, and does not automatically exclude modification of host files or the external network. For this reason Hermit alone is not treated as a sandbox, and the ordinary execution conventions that make toolchains and external inputs explicit are maintained.

## Action key

The Hermit binary / resources / version, epoch, RNG seed, scheduler seed, backend, and various settings are also included in the Action key. An Action under `Normal` and an Action under a `Deterministic` / `Chaos` policy are not treated as identical while hiding the difference in execution conditions.

In `Chaos` exploration, making `test + seed` an independent Action lets each schedule be cached and run in parallel as a reproducible unit. However, success with a fixed seed / schedule does not prove the absence of races in other schedules.

## Limits of applicability

The supported range and performance are unverified and are checked on real workloads. The initial applications are limited to codegen, flaky tests, reproducibility checks, debugging of failing runs, etc. Rather than making a large parallel build inside an Action into one deterministic Action, a configuration that runs independent Actions in parallel with an outer engine is preferred.

The reproducibility of deterministic execution is distinguished from a proof that no race exists. Also, suitability as a general-purpose sandbox that can wrap ordinary Linux builds / tests arbitrarily is not presumed.

## Measurement and verification points of the PoC

The Hermit experiments check at least the following.

- Compare stdout, stderr, exit status and artifact digests on the same worker.
- Compare across different workers / kernels / CPUs.
- Check whether unsupported syscalls and execution forms fail closed.
- Measure execution overhead.
- Check that problems found with a chaos seed can be reproduced.

These are not guarantees of implemented features, but experimental items for judging the supported range and adoption conditions.
