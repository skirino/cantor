# Build outputs and result reporting for build / test

## Purpose and scope

Defines what becomes the output when a user runs `build` / `test`, and how the result is returned to the user. The basic behavior is the same as Bazel. Cache hit / miss and the local / remote distinction do not change the meaning of the results defined here.

Concrete forms such as command spelling, option names, and the output directory layout are decided in the [design](../../design/README.md).

## Default outputs

A target can declare the **default outputs** (Artifact / ArtifactTree) that the user wants to obtain when requesting it with `build`.

- The default outputs are one of the [standard published information](../model/target.md#standard-public-information) interpreted by the engine core. What is made the default is decided by the rule / adapter.
- `build <target>` produces the default outputs of that target. It does not make all outputs under the target, or the outputs of transitive dependencies, subject to being returned to the user.
- A mechanism for selecting and requesting outputs other than the default outputs (equivalent to Bazel's output groups) is added when it becomes necessary. For now, only the default outputs are handled.

## Outputs intended for direct execution

Only a target explicitly intended for direct user execution makes the following runtime-packaging promise. Not every executable Artifact, executable target, or default output has to provide a runnable, self-contained application, and `build` does not infer such a promise from an executable bit.

Such a target has an executable entry point, and its [default outputs](#default-outputs) include every file the build supplies to run it, including runtime data and libraries. A library, resource, or environment produced by a dependency must be included in those outputs (directly or inside a declared tree), because `build` does not materialize transitive dependencies. Otherwise output selection is the same as for any target.

The entry point finds its runtime files after the outputs are materialized and moved to a compatible user environment, through a relocatable layout or a launcher among the outputs. It must not need the Action sandbox, source tree, worker or CAS location, configuration-specific sandbox paths, or a generic runfiles lookup. The layout and entry point are decided by the rule / adapter; this spec prescribes no language-specific layout, launcher, or API.

Self-contained output packaging concerns the files delivered by the build. It does not imply static linkage against every operating-system facility, nor prevent the application from using network services, user configuration, credentials, or other runtime context supplied by the user. Once directly executed, the application is an ordinary user process rather than a hermetic Action; its runtime environment and side effects are not build results or Action Cache entries.

## Retrieving outputs (materialize)

With remote execution, outputs are in the CAS.

- The build tool retrieves the default outputs of the requested targets from the CAS to local so that the user can use them locally. This is the default.
- Outputs of the dependencies of the requested targets (intermediate artifacts) are not retrieved. When needed, the executing worker fetches them from the CAS as inputs of an Action.
- A mode may be provided that skips retrieval and reports only digests. In that case, the result indicates that the outputs are not present locally, together with the digest of each output.
- Where the retrieved outputs are placed, and how it is ensured that their contents do not change between builds, is decided in the design.
- With local execution too, the result is the same: the default outputs become visible to the user.

## Build result

- The build succeeds if every Action it needs has succeeded (by execution or from the cache), the default outputs of all requested targets are available, and nothing else fails the build, such as a [detected edit of the source tree](../artifacts/source-artifacts.md#source-snapshot). Available outputs alone do not make a build successful.
- If any Action fails, the build fails. The target / Action, exit status, and stdout / stderr of the failed Action are reported.
- By default, starting new Actions is stopped when a failure is detected. Actions that are already running are waited for until completion ([scheduling](scheduling.md#abnormal-cases)).
- A **keep-going** mode may be provided that continues the parts without dependency relationships as far as possible and collects all failures. With keep-going, targets that depend on a failed Action cannot be built, and this is reported.

## Results before final Action success

An [early output](action-semantics.md#early-output-publication) is not a successful build or target result. A dependent Action can already use it, but materializing default outputs, running tests, and reporting a dependent target as successful wait until the upstream targets have succeeded. Reports and logs distinguish Action readiness, Action completion, and target completion.

If the producer later fails, the build follows ordinary fail-fast or keep-going policy. A dependent Action that has already run is not retroactively changed, and its valid cache entry is retained, but that Action's success does not make its target, its tests, materialization, or the build successful. Cancellation likewise makes no result successful merely because an early Artifact was accepted; already completed ordinary cache entries remain governed by their own keys.

See [design: early outputs](../../design/execution/early-outputs.md).

## Errors during plan construction

Errors that occur before Actions (typecheck of `BUILD.u`, target instantiation, graph validation, invalid results returned by discovery or dynamic expansion) are handled under the same rules as Action failures.

- A target that produced an error cannot be built. Targets that depend on it cannot be built either.
- By default, starting new Actions is stopped when an error is detected. With keep-going, independent parts without errors are continued.
- The report includes the relevant target and, where possible, its origin (package, definition, discovery recipe) (the rules of [Graph validation](../planning/graph-validation.md)).
- The exit status is included in build failure.

## stdout / stderr

The stdout / stderr of an Action are held by the ActionResult as references.

- The stdout / stderr of a failed Action are always reported.
- The stdout / stderr of a successful Action are not shown by default. The stored content can be viewed by the user as a reference to the log.
- In the case of a cache hit, the stored content can be viewed in the same way. The form of the report does not change between when the Action was run and when the result was obtained from the cache.
- stdout / stderr are included neither in the [Action key](../caching/action-cache-identity.md) nor in the output digest. Even if the content changes from run to run (for example, a displayed timestamp), it does not prevent cache reuse.
- Whether to show the stdout / stderr of a successful Action (such as compiler warnings) can be specified by the user. The concrete specification is decided in the [design](../../design/README.md).

## Sub-Actions

[Sub-Actions](action-semantics.md#sub-actions) are reported under the target of the outer Action, not as targets or Actions of their own.

- The report says how many were run and how many were taken from the cache.
- A sub-Action that exits with a non-zero status is shown with its stdout / stderr, also when the outer Action succeeds.
- When a sub-Action makes the outer Action unsuccessful, the report says which command and why.

## Test declaration

`test <target>` produces the outputs of the target representing the test, and then runs that test.

That a target is a test is declared by having **test information**, one of the [standard published information](../model/target.md#standard-public-information). This corresponds to Bazel's `test = True` rules. The engine core does not interpret language-specific rule kinds and determines whether something is a test only by the presence of test information.

- The test information holds, at a minimum, the following.
  - The command and arguments to run as the test
  - The inputs required for execution (data, runtime dependencies). As with ordinary Actions, they are expressed as Artifact references.
  - Environment variables
  - timeout
- `test <target>` selects targets that have test information and creates the test Action from that information. The Action follows the same rules as ordinary Actions (input isolation, Action key, cache).
- When a set of targets is specified, such as `test //...`, only the targets that have test information within that range are run as tests. The other targets are only built.
- If a target without test information is explicitly specified with `test`, it is an error.
- Since the presence of standard published information is determined statically, which of the targets declared before [dynamic expansion](../planning/dynamic-graph.md) are tests can be determined without evaluating it. The targets that an expansion adds, and their test information, are determined only after the expansion, so `test` of a [target pattern](../planning/query-resolution.md#repository-root-and-labels) evaluates the expansions of the matched packages before it selects the tests.

The shape of the test information type, the names of environment variables, and the handling of result files are decided in the [design](../../design/model/provider-and-action.md).

## Test execution and results

Tests are not a way to run applications. A test runs with the argv, environment, and inputs declared as test information, as a hermetic and cached Action, whereas a user-launched application is neither. A test target that also offers direct execution must meet the [packaging contract](#outputs-intended-for-direct-execution) separately: running as a test does not make a target directly runnable or its default outputs self-contained.

- As with Bazel, a test succeeds if the exit status is 0 and fails otherwise.
- Test execution is an Action and is subject to caching. Its result is reported in the same form whether it was run or obtained from the cache. A cache hit is indicated in the result.
- For each test, a state such as success / failure / could not be run (build failure) and a reference to the log (stdout / stderr) are reported.
- The whole is a success only if all tests in the requested range succeed.
- The logs of failed tests are made available to the user. Where they are retrieved to is decided in the design.
- The results of failed Actions / tests are not cached and are run again in the next build ([results that are cached](../caching/action-cache-identity.md)).

## Interruption by the user

When the user interrupts `build` / `test` (Ctrl-C, etc.), the behavior is as follows.

- Starting new Actions is stopped, and cancellation of running Actions is attempted. Even if cancellation fails, it may exit without waiting.
- The results of cancelled Actions are [not cached](../caching/action-cache-identity.md). Results that have already completed and been cached remain as they are.
- The exit status is "interruption" and is distinguished from build failure and test failure.
- The cancellation procedure (stopping the running command, discarding the result) follows [scheduling](scheduling.md#abnormal-cases).

## Exit status

The exit status of a command distinguishes at least the following.

- Success
- Build failure (Action failure, graph validation failure, etc.)
- Test failure (the build succeeded and a test failed)
- A user specification error, such as a requested target that does not exist or invalid arguments
- Interruption by the user

The concrete values are decided in the design.

## Open questions

- A mechanism for selecting outputs other than the default, such as output groups.
- Whether to make skipping retrieval (digest only) the default.
- Policies such as "do not cache" and "always re-run", and flaky test detection and retry (not provided for now).
