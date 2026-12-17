# Deterministic / chaos execution

## Purpose and scope

This area defines selective deterministic / chaos execution and the interpretation of its results.

## Common principles

The deterministic executor is not made a precondition of the whole build system or a required backend. Hermeticity by the execution worker / container and the control of time, randomness, thread schedules, etc. by Hermit are separate responsibilities, and deterministic execution is not treated as a security sandbox by itself.

## Child specs

- [ExecutionPolicy and distinguishing tests](execution-policy.md): Normal / Deterministic / Chaos, the difference from native tests, and the position of non-standard executors.
- [Selective execution with Hermit](hermit.md): the scope of control on Linux x86_64, the Action key, limitations and verification items.
