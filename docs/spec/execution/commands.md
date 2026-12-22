# Commands for users

## Purpose and scope

Defines the initial scope of the commands that cantor-build provides to users. The concrete names and options are decided in the [design](../../design/README.md).

## Initial commands

Initially, the commands are limited to the following three.

- **`build`**: Builds the default outputs of the specified targets. How results are returned follows [Build outputs and result reporting for build / test](build-results.md).
- **`test`**: Runs the tests of the specified targets after building the necessary outputs. Result reporting follows the same spec.
- **`query`**: Obtains information about the graph. It is a [read-only query](../planning/graph-validation.md) and does not run build Actions.

## Resident-engine controls

The user can select the non-resident path for these operations and explicitly inspect, retire, or discard the resident engine and its managed local execution state as required by [resident engine](../planning/resident-engine.md). Ordinary build / test / query does not require the user to invoke separate service-management operations. These controls do not change the meaning of the three build operations. Concrete command names, options, status output, and confirmation behavior for destructive control operations are decided in design.

## Direct execution of application outputs

The way to run an application is to `build` it and directly execute an entry point from the [default outputs intended for direct execution](build-results.md#outputs-intended-for-direct-execution), after those outputs have been materialized for the user. This is a normal user-launched process, not another build or test Action.

This is a deliberate alternative to a generic `run` command. Build-time arguments, target configuration, Action environment, and platform describe how Artifacts are produced; an application invocation separately supplies runtime argv, environment, working directory, credentials, network access, and other user-process context. A build configuration must not implicitly become that runtime context. After the user launches the output, no hermeticity, input isolation, caching, or successful-test guarantee of an Action is implied.

Direct execution therefore uses a target's explicit runtime packaging rather than a generic runfiles lookup convention. It does not require the engine to synthesize a dependency tree, revisit an Action sandbox, or guess an entry point and runtime environment for every executable target. [Test Actions](build-results.md#test-execution-and-results) remain hermetic, declared, and cacheable and are not a substitute for ordinary user application execution.

Output-path discovery, output-location reporting, and other UX that helps a user find and invoke a built output may be provided independently of a `run` command. These facilities do not change the default-output contract or conflate build and test configuration with runtime process configuration.

## Out of scope

The following are not included in the initial commands.

- `run` (runs a built executable file), for the reasons above and the boundary below
- `clean` (deletes local outputs and caches)
- Prefetching of toolchains and the like

The exclusion of `run` is a current boundary, not a promise that a command is already planned or a decision that it can never be reconsidered. A future proposal must first define an explicit target interface identifying a directly executable output and its complete runtime files; a clear separation between build settings and runtime argv / environment / cwd / credentials / network access; and the materialization, relocation, and dependency-closure behavior of the invocation. It must also preserve the distinction between uncached user processes and hermetic test Actions. Only if those obligations are specified and the need remains after independent output-discovery and invocation UX has been considered may `run` be introduced through a specification change.

Other specs may assume the three commands above. Do not newly add descriptions that assume out-of-scope commands.
