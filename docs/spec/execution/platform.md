# Supported platforms

## Purpose and scope

Defines the platforms targeted by the build tool, execution workers, and Action execution, and the constraints for each platform.

## Initial targets

The platforms initially targeted for operation are the following three.

- macOS arm64
- Linux arm64
- Linux x86_64

A worker running in a container or VM on macOS arm64 participates as the natively running Linux arm64 platform. Linux x86_64 is the platform of workers running on an x86_64 host (or VM), and a worker running under emulation on macOS arm64 is not treated as Linux x86_64 (see "Worker execution forms" below).

Broader platform support is preferable, but platforms other than the above are not initial requirements.

## Requirements and constraints

- The build tool and the execution worker must each be able to run on the platforms above.
- The platform of the build tool and the platform of the worker that runs an Action may differ (for example, requesting a Linux x86_64 worker from a macOS arm64 build tool).

## Configuration and platform

The configuration includes **which platform the build is for**. The target platform of the configuration supplies the default platform requirement of the build's Actions. A rule may explicitly pin an individual Action to the build-tool host instead, for build-time tools such as proc-macros and build scripts ([host and target Actions](../language-rules/spec.md#host-and-target-actions)).

- An Action for a target platform must not be assigned to a worker that cannot run builds for that platform (for example, Linux Actions are not given to a macOS worker that cannot build for Linux).
- Workers advertise the capabilities of their execution environments, and the broker dispatches an Action only to a worker satisfying all of its resolved execution requirements. Platform and base-environment identity are mandatory parts of that match; instruction-set and other capability requirements follow [execution requirements and worker capabilities](worker-capabilities.md).
- A single broker accepts connections from multiple clients (build tools) with different configurations and from workers at the same time. Each Action is assigned only to a worker that matches all of its resolved requirements; host-pinned and target Actions of one client can therefore use different workers. This matching does not require interpreting language rules or Providers.
- The configurations targeted by one build are limited to one initially. Cross-compilation and multiple configurations within one build are not initial requirements (an open question in [query resolution](../planning/query-resolution.md)).

## Base environment

The Action sandbox implicitly includes, outside its sparse repository-visible tree, a **base environment** provided by the worker. The base environment is limited to the runtime files required to load and run platform binaries: libc, the dynamic loader (the runtime dynamic linker), and other required system libraries. The dynamic loader is distinct from a build-time linker, which combines objects or libraries to produce a program or library and is not part of the base environment. The base environment, the Action-local temporary area, and the staged Function Action closure store do not create entries in the virtual repository tree or implicit source/generated Artifacts.

Shells and other command interpreters, coreutils and other general-purpose commands, compilers, assemblers, build-time linkers, build tools, archive extraction tools, development headers, and sysroots are not included in the base environment. An Action that needs any of them receives it through a declared [toolchain input](../hermeticity/network-fetch.md#obtaining-toolchains), including the [standard shell tool bundle](../hermeticity/network-fetch.md#standard-shell-tool-bundle) where appropriate. This boundary applies equally to target and host-pinned Actions. A worker must not supply an undeclared host command as a substitute for a tool omitted from these inputs.

- The base environment has an identifier. The identifier is treated as part of the platform and enters the [Action key](../caching/action-cache-identity.md), because differences in the base can change the result. A declared toolchain, by contrast, enters the key through its ordinary resolved input digest rather than through the base environment identifier.
  - Linux: identified by pinning the container image by digest.
  - macOS: the OS version is part of the identifier. Which isolation means is used on macOS follows the open questions.
- Workers providing interchangeable execution environments for the same Actions must use the same base environment identifier. The broker dispatches each Action only to a worker whose base-environment identifier matches that Action's requirement; registered workers for other clients or configurations need not share that identifier.
- Updating the base environment changes the identifier, and the cache is no longer shared. Updating the base environment is an operation performed intentionally.

## Structure of the configuration

The configuration consists of the following.

- The target platform (required)
- Settings passed by the user (such as explicit specification of environment variables passed to Actions). Determined from the [settings file](../build-sources/settings.md) and per-run specifications

A rule can read the configuration and change the contents of an Action (command, environment). The changed contents are reflected in the [Action key](../caching/action-cache-identity.md) by the usual rules. The target platform enters the key as the platform of the Actions that require it (a [host-pinned Action](../language-rules/spec.md#host-and-target-actions) has the host's platform instead). Other configuration settings enter the key only as far as they are reflected in the contents of an Action.

- Environment variables are passed to Actions only if they are explicitly specified as configuration settings. The host / broker environment variables are not passed as they are ([input isolation](../hermeticity/input-isolation.md)).
- The kind of build (debug / release, optimization) and target-specific options (equivalent to Bazel's `--define`) are not required initially. They are added as configuration settings when they become necessary.
- Test arguments and filters (such as running only specific tests) are not part of the configuration but **execution-time specifications** applied when creating the test Action. The specified arguments are reflected in the contents (command, environment) of that test's Action and enter the Action key.

## Selecting the configuration

- The user can select the configuration by explicitly specifying the target platform in the `build` / `test` invocation. For example, a macOS arm64 build tool can build for Linux x86_64.
- If nothing is specified, the default is the configuration targeting the build tool's own platform. Therefore the configuration of one build is determined as one, not implicitly, regardless of whether it is specified.
- If the specified platform is not a supported platform, it is an error. If an Action has to run and no worker can be obtained for it, that is an error under the rules of [waiting for workers](scheduling.md#waiting-for-workers) and [provisioning](worker-scaling.md#provisioning-drain-and-scale-to-zero). A build that has no Action to run needs no worker.
- Initially, no mechanism (such as `select`) is provided to vary target definitions per platform. The same target definition is used in any configuration. A rule can change the contents of an Action according to the configuration's target platform.
- The concrete spelling of the specification is decided in the [design](../../design/README.md).

## Isolation limits per platform

- On macOS arm64, the network namespace cannot be isolated per Action. Loopback ports are shared among concurrently running Actions and may collide. This limit is accepted under the rules of [network fetching](../hermeticity/network-fetch.md) (loopback is usable). On Linux, it is isolated per Action.

## Worker execution forms

As long as a worker meets the requirements of the same platform, the execution form (physical host, container, VM) does not matter. For example, a Linux worker may be run in a container or VM on macOS and join the worker fleet. The intended use is to make use of spare CPU time.

- The platform a worker declares is limited to the platform on which that worker runs **natively**. A worker running under emulation (for example, an x86_64 container run with QEMU on Apple silicon) must not be registered as a native platform (Linux x86_64). This is because emulation differs from native in performance, instructions, time and concurrency behavior, and whether Hermit is available, weakening the premise for treating results as identical (the same platform gives the same result).
- Therefore, on Apple silicon macOS, Actions for Linux are run as Linux arm64. Actions for Linux x86_64 require a worker on an x86_64 host.
- The platform is reflected in the Action key. Outputs of different platforms are not treated as identical.
- [Deterministic / chaos execution with Hermit](../determinism/hermit.md) can be used only on Linux x86_64 workers because of Hermit's constraints. On macOS arm64, only `Normal` is allowed. If `Deterministic` / `Chaos` is specified while the Action's platform is other than Linux x86_64, it is an error ([ExecutionPolicy and platform](../determinism/execution-policy.md#executionpolicy-and-platform)).

## Open questions

- Confirming the extent to which the Unison runtime (`unisonrt`, bundle) is available on the platforms above.
- Differences per platform in the means of [input isolation](../hermeticity/input-isolation.md) (container, OS sandbox). In particular, which means to use for isolation on workers on macOS arm64. The required level is the prevention of unintended side effects, as given in the [threat model](../hermeticity/spec.md).
- How to handle the Linux container image (pinned by digest) when local execution is done on macOS arm64.
