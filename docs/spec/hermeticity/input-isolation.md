# Isolation of Action inputs and the execution environment

## Purpose and scope

Defines the conventions for declaring and controlling the toolchains, files, environment, network, etc. that enter Actions and external discovery processes.

## Requirements and constraints

The level of isolation is to prevent unintended side effects and undeclared inputs. Containing malicious Actions is not required ([threat model](spec.md)).

As build-system conventions, at least the following are maintained. They apply both to ordinary build Actions and to the external process of [target discovery](../planning/target-discovery.md). No convention is provided that relaxes only discovery.

- **Toolchain pinning**: compilers, tools and external environments are made explicit inputs of the Action, and there is no implicit dependency on versions that happen to be installed on the worker or host. This includes shells, coreutils and other general commands, build-time linkers, development headers, and sysroots, which are outside the [minimal base environment](../execution/platform.md#base-environment). The [standard shell tool bundle](network-fetch.md#standard-shell-tool-bundle) is likewise a declared toolchain input rather than an implicitly available command set.
- **No host-command fallback**: commands are resolved only from declared Action inputs. If a required tool, toolchain input, platform pin, or command within a toolchain is absent or cannot be acquired, the Action does not fall back to a command installed on the worker or host. Such a failure is reported rather than making execution depend on undeclared host state. An Action sees none of the host's commands unless it declares that it needs the host's shell alone or the host's commands as a whole; the declaration is an [execution requirement](../execution/worker-capabilities.md) and part of the Action key. Declaring it gives up this convention for that Action: what the commands are is not identified.
- **No unisolated fallback**: where these conventions cannot be enforced, because the machine has no sandbox, Actions and discovery fail instead of running without it. A user may allow it for their own machine; the committed settings of a repository cannot. Results obtained without isolation are not reused by builds that did not allow it.
- **Read-only toolchain identity**: a toolchain ArtifactTree is subject to ordinary read-only input protection. Its resolved content digest, together with its canonical input path or the path of a declared alias, enters the [Action key](../caching/action-cache-identity.md#items-in-the-key); a tool name, version, or `mise.lock` entry does not substitute for the digest of the actual input. Tool command paths remain stable as required by the [standard shell tool bundle](network-fetch.md#standard-shell-tool-bundle) and [Action input paths](../execution/action-semantics.md#canonical-repository-relative-paths).
- **Pinning container image digests**: when a container is used, the image is pinned by digest rather than selected only by a mutable tag. The image is part of the [base environment](../execution/platform.md#base-environment), and its identifier enters the Action key.
- **Environment variable allowlist**: the environment of the host / broker / worker is not passed to the Action as is; the variables to pass are made explicit.
- **No implicit working tree input**: the host working tree is not an input. Sources, config, and dependencies are declared as [Artifacts](../artifacts/source-artifacts.md), and an Action sees only its declared inputs, at their canonical paths. Discovery takes the source snapshot it reads as its input.
- **Dedicated Actions and lockfiles for network fetch**: network fetching of dependencies etc. is managed by dedicated Actions and lockfiles, and undeclared fetching from an arbitrary build Action is not assumed. Ordinary Actions cannot access the network. For details, follow [network fetch and obtaining toolchains](network-fetch.md).
- **Eliminating worker-specific paths**: Actions do not see paths that depend on the worker (temporary areas, cache locations); the temporary area has the same path on every worker ([environment](#the-environment-an-action-sees)). macOS has no mount namespace and cannot guarantee this (a [known limit](../execution/platform.md)). There, rules keep such paths out of outputs, using relative paths or path-remapping options.
  - The build system does not prevent hostnames, time, users, etc. from leaking into products. It is the responsibility of the rule author that the output does not depend on them. When strict checking is desired, use [Hermit](../determinism/spec.md).

[Selective deterministic / chaos execution such as Hermit](../determinism/spec.md) is not a substitute for this list either. Uniform application to all Actions is not assumed.

## Dependencies on the host

Every dependency of an Action on the host is declared, and a repository can list and forbid them.

- The declarations that count are the requirement of the host's shell, the requirement of the host's commands, and network access. The built-in [fetch](network-fetch.md) is not one: its checksum fixes what it takes. Sub-Actions have no more than the Action that asks for them.
- External discovery has the same convention: it runs no command of the host, except the shell that its script names ([target discovery](../planning/target-discovery.md)), which counts as the requirement of the host's shell.
- A read-only query lists the targets that have them, their tests included, and the discoveries.
- The committed settings of a repository can forbid a choice of them. Building or testing a target that has a forbidden one fails before anything runs for it, also where its result is cached, and names the target. A user's settings cannot lift it.
- A query does not evaluate [expansions](../planning/dynamic-graph.md): the targets that they add are not listed, and are refused when they are built.

## The environment an Action sees

The environment variables passed to an Action and the standard state of the sandbox are as follows.

- Environment variables are limited to those explicitly specified in the [configuration setting values](../execution/platform.md#structure-of-the-configuration) and a minimal set of fixed variables. The fixed variables are `TMPDIR` (pointing to the temporary area of the Action, with the same value regardless of the worker) and `HOME` (a directory inside the temporary area), among others. The list of fixed variables is decided in the [design](../../design/execution/action-spec.md).
- `PATH` is not set by default. Tools are specified by the paths of declared inputs.
- Initially, the build system is not required to fix time, timezone, locale, user or hostname. It is the responsibility of the rule author that the output does not depend on them. For Actions whose determinism is to be checked strictly, use [Hermit](../determinism/spec.md).
- Of the fixed variables above, those that affect the output are treated as part of the environment that enters the [Action key](../caching/action-cache-identity.md).

## Responsibilities of ActionSpec and the worker

The worker must construct, as declared, what the [ActionSpec](../execution/action-semantics.md) (the Action with its inputs resolved to content digests at execution time) holds: the command argv, input root digest, declared outputs, environment / cwd, platform / worker requirements, tool identity, and execution policy. It is not treated as being blocked automatically by declaration alone, and is verified in the implementation of the worker / container / OS sandbox.

- Distribution of code from the build tool to the worker is checked separately from input control of the compiler / test processes inside Actions.
- Optimizations of shared disks or local caches must not become a path that makes undeclared host files / state into inputs.
- A local worker also does not implicitly access the memory of the build tool or the UCM codebase.
- An ArtifactTree created by a network-only Action, including its manifest etc., becomes an input of subsequent Actions; when its content is reflected in the graph or in Providers, [dynamic graph expansion](../planning/dynamic-graph.md) is followed.
- The [Action identity / cache](../caching/action-cache-identity.md) reflects the necessary differences such as execution policy and toolchain.

- Discovery does not take Action output as input, while its tools and environment are declared under the same conventions as Actions and reflected in the key of the discovery cache. The source / config it reads is recorded as the [read set](../planning/target-discovery.md) and used to decide cache reuse. Discovery runs locally on the same machine as the build tool ([obtaining the discovery tool and its execution environment](../planning/target-discovery.md#obtaining-and-execution-environment-of-discovery-tools)) and satisfies these conventions.
