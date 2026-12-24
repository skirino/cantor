# Hermeticity: conventions needed beyond remote / typed transport

## Purpose and scope

This area defines the conventions for controlling the execution environment and inputs on the build system side, and the trust boundary of opaque Unison objects.

## Threat model

What is to be prevented is **unintended side effects and undeclared inputs**. For example, an Action implicitly using host files, environment variables or the network that it has not declared, or worker-specific paths (temporary areas, cache locations) being visible to the Action. The build system does not prevent hostnames, time, etc. from leaking in; this is the responsibility of the rule author ([input isolation](input-isolation.md)).

**Preventing the execution of malicious Actions, including the code of [Function Actions](../execution/action-semantics.md#function-actions), is outside the scope of this area.** Preventing malicious rules, tools or Actions from getting into the build is the responsibility of other layers (code review, management of the sources of dependencies and toolchains, access control, etc.). The same position is taken as in general build systems such as Bazel.

For this reason, the strength required of the OS sandbox / container is not containment of malicious processes, but the ability to block or detect access to undeclared inputs. The concrete mechanism may be chosen per platform ([supported platforms](../execution/platform.md)).

## Common principles

Executing Actions remotely and using Unison's typed object transport does not by itself make a build hermetic. The following responsibilities are distinguished.

```text
reference protocol / remote worker
  = mechanism for passing values and Artifacts, and for where execution happens

hermeticity
  = build-system-side conventions that control the information entering
    execution from the declared toolchain / inputs / environment, etc.

OS sandbox / container
  = boundary for the filesystem, network, etc. that processes inside the worker can touch
```

These are related but do not substitute for one another. [Deterministic / chaos execution](../determinism/spec.md) is likewise not a substitute for hermeticity or the OS sandbox.

## Child specs

- [Network fetch and obtaining toolchains](network-fetch.md): the sandbox where no network is the default, checksum-specified fetch Actions, and reflecting network permission in the Action key.
- [Isolation of Action inputs and the execution environment](input-isolation.md): control of toolchains, containers, environment, input trees, network, and worker-specific state.
- [Trust boundary between opaque Unison objects and the OS sandbox](trust-boundary.md): unverified items concerning deserialization of Unison objects and control of external processes.
