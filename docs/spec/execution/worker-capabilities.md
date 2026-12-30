# Execution requirements and worker capabilities

## Purpose and scope

Defines how an Action describes the execution environment it needs, how workers describe the environments they provide, and how the broker uses those descriptions to dispatch work. This covers the semantics of matching, waiting, retry, and cache identity; concrete registration messages, requirement fields, and capability-detection mechanisms are design concerns.

## Action requirements and worker capabilities

Every Action has **execution requirements** resolved before it is submitted to the broker. Every worker advertises **capabilities** for one or more execution environments when it registers with the broker.

- Execution requirements include the Action's platform and base-environment identity, following [supported platforms](platform.md). They may additionally require instruction-set features needed to execute the Action.
- A capability describes what is available to an Action inside one execution environment. Platform and base-environment identity remain exact matches; additional capabilities cannot substitute for either of them.
- An Action without optional capability requirements is compatible with every execution environment with the required platform and base environment. Such an Action does not acquire extra requirements merely because some registered workers have more advanced capabilities.
- The broker matches only the common execution representation. It does not inspect source code, executable bytes, language rules, or Providers to infer requirements or capabilities.
- A rule is responsible for declaring every requirement of the processes its Action launches, including build scripts and generated programs, when that requirement is not already guaranteed by the platform and base environment.

A worker advertising several execution environments offers a choice among those environments, not a union of their properties. Each Action is assigned to one environment that independently satisfies all of its requirements. The number of advertised environments does not by itself multiply the worker's execution capacity, and the broker must not assign concurrent Actions beyond the capacity the worker declares, except for the [lent slot](scheduling.md#sub-actions) of an Action that waits for sub-Actions.

Capabilities describe properties of the execution environment, not its transient load or performance. Registration describes the environment but does not itself establish isolation, prove physical hardware properties, or relax authentication and trust boundaries.

## Target ISA is not an execution requirement by itself

The instruction-set architecture required by a produced Artifact is distinct from the instruction set required to execute the Action that produces it.

For example, a compiler may emit an x86-64-v4 executable while the compiler itself has only baseline x86-64 execution requirements. The compilation Action need not require an x86-64-v4 worker. An Action that subsequently executes that executable does require a worker capable of executing x86-64-v4.

The configuration's target OS/architecture platform remains the default platform requirement of its Actions, as defined in [configuration and platform](platform.md#configuration-and-platform). A produced Artifact's microarchitecture level or additional ISA features are a separate concern: they affect the Action through ordinary Action contents such as its command and declared toolchain, but do not thereby become execution requirements of the producing Action. A rule separately declares the execution requirements of every process that actually runs code needing those features. Conversely, an Action's execution requirements must not silently change the microarchitecture target of its outputs.

## Instruction-set requirements

For Linux x86_64, the standard cumulative microarchitecture levels are the preferred vocabulary for instruction-set requirements.

- `x86-64` denotes the architecture baseline, also called `x86-64-v1`.
- `x86-64-v2`, `x86-64-v3`, and `x86-64-v4` denote the corresponding levels defined by the x86-64 psABI. In particular, v3 includes AVX and AVX2, while v4 includes AVX512F, AVX512BW, AVX512CD, AVX512DQ, and AVX512VL; v4 does not imply every other AVX-512 extension.
- A requirement for a minimum level is satisfied by that level or a higher cumulative level. An Action may additionally require named features outside those levels, in which case every required feature must be available.
- ISA levels and features distinguish execution environments; they do not create new top-level OS/architecture platform names.

A worker advertises the levels and features available to Actions in its execution environment, including any operating-system support needed to use them. The physical processor's model or theoretical maximum support is not sufficient when a container, VM, hypervisor, or operating system does not expose that support to the Action.

The same separation applies to other architectures: the platform's architecture defines its baseline, while additional architectural requirements use capabilities defined for that architecture. Capabilities from different architectures are not compared with one another.

## Matching and dispatch

A worker is **compatible** with an Action when one of its advertised execution environments satisfies all of the Action's execution requirements. It is **eligible** to receive that Action when it is compatible and can accept the Action within its declared capacity.

- The broker dispatches an Action only to an eligible worker. It must not relax a requirement, select a lower ISA level, substitute a different base environment, or treat an emulated platform as a native one in order to make progress.
- When several workers are eligible, capability matching does not by itself prefer the worker with the greatest or most specialized capabilities. Selection among eligible workers follows the ordinary capacity and fairness rules in [scheduling](scheduling.md#sharing-a-broker-and-workers).
- Compatible workers that are busy are different from registered workers that are not compatible. Waiting, diagnostics, and the no-worker error follow [waiting for workers](scheduling.md#waiting-for-workers).
- A retry after worker loss preserves the original execution requirements. A different eligible worker may execute the retry, but no retry may weaken the requirements.
- Worker loss, cancellation, leases, and early-output publication do not otherwise change capability matching or make an ineligible worker eligible.

The native-execution restrictions in [worker execution forms](platform.md#worker-execution-forms) remain requirements even when an emulated environment advertises sufficient instruction-set features. Capability advertisement is not a way to register an emulated x86_64 environment as a native Linux x86_64 worker.

## Action Cache identity

The identity of the worker selected by the broker and the full set or maximum level of capabilities that worker offers are not part of the Action key merely because they participated in scheduling. The same Action can therefore execute on workers with different additional capabilities when its resolved requirements and all other Action-key inputs are unchanged.

A requirement that changes the meaning of the Action or its verification result follows the ordinary rule in [Action Cache identity](../caching/action-cache-identity.md#items-in-the-key): it enters the Action key. In particular, a successful result obtained without a required ISA or execution-mode check must not be reused as evidence that the check passed with that requirement.

A target microarchitecture level or additional ISA features normally affect the key through rule-generated Action contents such as the command, toolchain, or inputs. A different target OS/architecture platform affects the key through the independently specified platform item. Neither causes the selected worker's capabilities to enter the key. Scheduling requirements and cache identity remain related but distinct concerns.

## Open questions

- The canonical vocabulary for additional features and for ISA profiles beyond the standard x86-64 levels and the initial supported architectures.
- Whether explicitly non-native execution environments are later introduced with their own requirement, result, and verification semantics.
- Whether capability discovery is exposed to users for diagnostics or used to help construct remote execution configurations.
