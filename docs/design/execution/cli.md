# Commands and exit status (implementation)

Corresponding specs: [User-facing commands](../../spec/execution/commands.md), [Build artifacts and result reporting](../../spec/execution/build-results.md). Implementation: `src/99_cli.u`, `tools/cantor-launcher.sh`. This is provisional (not final).

The resident/non-resident session boundary, lifecycle protocol and output ownership are specified in
[Resident engine and retained local execution](../planning/resident-engine.md). That design is not yet
implemented. In particular, both routes share session finalization and source-observation checks rather
than giving the resident route different query, result or materialization semantics.

## Commands

```text
cantor build [options] <label or pattern>...
cantor test  [options] <label or pattern>...
cantor gc [--keep-days N] [--cas-grace-days N] [--dry-run]
cantor query targets [//package] | deps <label> | rdeps <label> | show <label> | validate
cantor version
```

- Multiple targets can be specified. The closure of their dependencies is built together, in dependency order.

### Resident selection and lifecycle (designed, not implemented)

`build`, `test`, and `query` use a compatible resident engine by default. `--no-resident` selects a fresh
in-process engine adapter for one invocation; `CANTOR_NO_RESIDENT=1` is its environment equivalent.
Neither disables ordinary persistent caches. There is no automatic non-resident fallback before or after a
resident session has been accepted, including on startup, authentication, or acquisition timeout, and an
external broker is never silently replaced by a local pool. Explicit `--no-resident` is the recovery route
when an ambiguous resident incumbent remains quarantined; that route does not disturb the incumbent.

```text
cantor engine status
cantor engine stop
cantor engine kill
```

These commands address the selected checkout's current engine key and one verified service incarnation.
The [mutual transcript handshake](../planning/resident-engine.md#mutual-authentication-and-authorization-handshake)
completes before any session or lifecycle request; the raw instance credential is never sent. `stop`
rejects new work and drains or reports active sessions; `kill` explicitly cancels and discards only that
instance's managed work. A timeout leaves an unresponsive instance and its runtime/socket/pool ownership
untouched rather than taking over or creating a second engine. The CLI, not the resident process, writes
result lines, `cantor-out` files and logs, and maps the final outcome to the existing exit status. See the
[session protocol](../planning/resident-engine.md#session-protocol-results-and-cancellation).

- By default, the build stops at the first failure. With `-k` (`--keep-going`), parts that do not depend on the failure continue, and targets that depend on a failed target become `[skipped]`.
- Progress is printed to standard output per target as `[ran]`, `[cached]`, `[failed]`, `[skipped]`. The details of a failure (command, exit status, stdout, stderr) are printed to standard error as `error: ...`.

## gc

Frees space in the local store ([local store](../storage/local-store.md#retention-and-gc)): Action Cache and plan-cache entries older than `--keep-days` (default 30) go, then the blobs that no remaining entry needs and that are older than `--cas-grace-days` (default 1). `--dry-run` only reports. Exit status 0; 2 for a bad option.

## query

This is a [read-only query](../../spec/planning/graph-validation.md). It does not run Actions and does not start workers. `BUILD.u` is compiled and loaded through the same path as in a normal build (the plan-side cache is used). The frontend status lines are printed to standard error. Under the resident design it also uses the same per-session observation journal and final edit check as a build, while still running no Actions.

| query | Content |
| --- | --- |
| `targets [//package]` | List the labels of the targets in the whole repository (or in that package) |
| `deps <label>` | Labels of the transitive dependencies (excluding the target itself) |
| `rdeps <label>` | Targets in the whole repository that (transitively) depend on the target |
| `show <label>` | The target dependencies and standard information; an ordinary target shows inputs, `OutputDecl` paths/forms, and canonical-path previews, a tree subpath shows its base/kind/path, and an alias shows its original Artifact and own canonical path rather than a synthetic command |
| `validate` | Static validation of the whole repository. Exit status 1 if there is a problem |

Problems detected by `validate`: undefined dependencies, using the output of a target that is not a dependency as an input, references to nonexistent outputs, package-local output/alias paths that equal an existing real file or directory or conflict under folding/ancestry, confinement violations, Action-local tree overlays, and dependency or alias cycles. Canonical input names are derived rather than accepted as remaps. Incremental builds apply these checks only to the required frozen package-local indices and each dynamic addition; `query validate` explicitly evaluates the whole repository. Packages whose `BUILD.u` fails to load (type errors, targets of a different package, duplicate labels) are also reported (other packages continue). The whole-repository query scans directories that contain `BUILD.u` to find packages (directories starting with `.` and `cantor-out` are excluded). See [package-local validation](../artifacts/canonical-paths.md#package-local-validation-without-eager-whole-graph-evaluation).

A query does not evaluate expansions: it names on standard error the targets in its result that have an expansion point (`targets`, `deps`, `show`), or all of them where an added target could change the answer (`rdeps`, `validate`).

## Concurrent execution

- A task is created per target. A task waits for the completion of the targets it depends on, and then runs the Action (it does not run it on a cache hit). Targets without dependencies run concurrently. The number of Actions running at the same time is determined by the number of workers (`-j N`) (the rest wait in the broker's queue).
- Progress lines are printed **in dependency order (closure order), not in completion order**. They are printed in order from the finished leading part. The output therefore has a fixed order regardless of execution speed.
- By default (stop at the first failure), no new Action is started after the first failure. Actions that are already running are waited for until they finish. Targets that were not started are not reported (`NotStarted`).
- Within the same build, **Actions with the same Action key and the same timeout run only once**. The target that requested it first runs it, and the other targets wait for its result and report it as `[cached]`. Failures are shared as well.

## Options

- `-k`, `--keep-going`: As described above.
- `--cache=rw|ro|off`: How the Action Cache is used. `rw` (default) reads and writes. `ro` only reads and does not write to the Action Cache. `off` neither reads nor writes. With `off`, a throwaway scratch store (under `<store>/scratch/`) is used and deleted at exit, so the existing cache is neither read nor changed. The plan-side cache (the `BUILD.u` bundle) is not affected. Even with `ro`, output blobs are written to the CAS (they are needed to pass data between Actions). [Cache usage](../../spec/caching/cache-usage.md)
- `--max-in-flight N`: The most jobs this build keeps in flight at the broker (default 64; `max-in-flight = "N"` in the settings). The limit in force is the lower of this and the broker's ([sharing](../distribution/broker.md#sharing-fairness-limits-and-reports-of-waiting)). Actions that wait for a free slot, and jobs that wait at the broker, are reported on standard error as `[waiting] ...` lines.
- `-j N`, `--jobs N`: The number of workers to start per required group, and the build-wide limit on concurrently running Actions (default: the number of CPUs, at most 8; 1 for a worker in a container). A Linux-container build starts target and host groups but does not double this limit. The broker and the workers are started as child processes ([broker](../distribution/broker.md)).
- `--platform <platform>`: The target platform (`macos-arm64`, `linux-arm64`, `linux-x86_64`). The default is the `platform` in the settings file, or, if absent, this machine's platform. An unsupported platform, or a platform for which there is no worker (currently any platform other than this machine's, except `linux-arm64` through a [container](../hermeticity/sandbox.md#linux-worker-on-macos-container) on macOS arm64), is a user error.
- `--env NAME=VALUE`: Specifies a configuration setting (`[env]`) per run.
- `--show-output`: Prints the stdout and stderr of the Actions of the built targets to standard error (the same on a cache hit). By default, the output of successful Actions is not shown.
- `--digest-only` (`build` only): Reports the digest of each default output without retrieving it; nothing under `cantor-out` is written ([direct execution](direct-execution.md#digest-only-reporting)).

## Settings files and the repository root

- The repository root is the ancestor directory (including the current directory itself) that contains `cantor.toml` and is closest to the current directory. If there is none, it is a user error. Commands can be run from any directory inside the root. A `:name` label is resolved relative to the package of the current directory (the path relative to the root).
- `cantor.toml` (repository settings) and `cantor.user.toml` (user/machine settings; optional, not committed) are read. The format is a small subset of TOML: comments (`#`), `platform = "..."`, `cache = "rw|ro|off"`, and the `[env]` table (`NAME = "value"`). The precedence is repository settings, user settings, command line, in that order, with later ones overriding earlier ones.
- The settings are passed to the `targets` of `BUILD.u` as `cantor.Configuration`. `BUILD.u` defines `targets : cantor.Configuration -> [cantor.TargetSpec]` and reads them with `cantor.Configuration.platform` and `cantor.Configuration.setting`. The Configuration supplies the default target platform of every Action. A rule may instead pin an Action to the build-tool host with the `host` selector (`|> onHost` in the command helpers).
- The `BUILD.u` bundle contains the function (`targets`) and the code it depends on. The build tool loads it with `Code.cache_` and applies the configuration. The configuration is not part of the bundle's cache key (the bundle is not rebuilt per configuration).

A successfully resolved pure alias may be reported with the distinct final target status `[alias]`, never `[ran]` or `[cached]`; it acquires no worker slot. Other final statuses and dependency ordering are unchanged.

## Action logs and test logs

- For each built ordinary target, the stdout and stderr of the Action are written to `cantor-out/<package>/<name>/action.log` (also for successful Actions and cache hits). The output of a failed Action is always included in `error:`. A pure alias has no Action log and no worker progress line.

## Default outputs and aliases

Default outputs retain the target-owned destination `cantor-out/<package>/<name>/<declared output path>`. An ordinary output is selected from `ActionResult` by its canonical `<package>/<declared path>` identity. Requesting an alias target follows its original `ArtifactRef` and materializes the exact same file or tree at the alias target's destination without running a copy command, storing an alias `ActionResult`, or creating an Action Cache entry. Only requested default outputs are retrieved. Subpaths retain their complete base-root-plus-subpath identity until resolution, and are never confused with a complete output whose declaration merely shares a string prefix.

### Direct-execution result UX

[Direct execution of self-contained application outputs](direct-execution.md#output-discovery-retrieval-and-invocation-ux)
keeps this destination mapping and extends ordinary result lines with the package-relative declaration, file/tree form,
and absolute retrieved path. `cantor build --digest-only <target>...` instead reports output forms and
immutable digests, skips materialization and target-owned Action-log writes, and explicitly states that no local
invocation (or freshness of pre-existing destinations) follows from that result. Neither mode identifies applications
from executable bits, retrieves dependency-only default outputs, or introduces a generic `run` command. Application
entry-point metadata remains typed rule/adapter information; `query show` exposes the ordinary default-output list.

## test

- `TargetSpec.test` (`Optional TestInfo`) is the test information. `TestInfo` holds the declaration (`ActionSpec`) of the Action that runs the test. Exit status 0 means success. The target's own output (`OutputRef`) can be used as an input and receives the normal canonical package-qualified path. An alias target has no test; a separate ordinary test target can consume it.
- `cantor test <label>...` builds the specified targets and then runs the test Actions. Specifying a target without test information is a user error (exit status 2).
- All specified tests are run even if one fails. The build stops at the first failure by default. With `-k`, the tests of targets whose build failed become `[not run]`.
- A test Action follows the same rule as other Actions: only successful ones are cached. A cache hit is shown as `[passed]  <label> (cached)`.
- Result lines: `[passed]`, `[FAILED]`, `[not run]`. The log is written to `cantor-out/<package>/<name>/test.log`, and the log of a failed test is also printed to standard error.
- Exit status: 1 if there is a build failure, otherwise 3 if there is a test failure, and 0 if everything succeeded.

## Exit status

| Value | Meaning |
| --- | --- |
| 0 | Success |
| 1 | Build failure (an Action failure, or an error during plan construction such as a `BUILD.u` error) |
| 2 | User error (arguments, unknown option, invalid label, undefined target, a package without `BUILD.u`) |
| 3 | Test failure (the build succeeded and a test failed) |
| 4 | Interruption (terminated by a signal) |

- A user error is represented by a failure of type `cantor.internal.UserError` (`cantor.internal.failUser`). Any other failure is treated as a build failure.

## launcher

The Unison runtime cannot specify the exit status of a process (an uncaught exception always ends with 1). Therefore `cantor` wraps the main program (`cantor-bin`) in a thin shell launcher (`tools/cantor-launcher.sh`).

- The main program writes the exit status to the file pointed to by the environment variable `CANTOR_EXIT_FILE`. The launcher reads that file and exits with the same value.
- If the file was not written (termination by a signal, or abnormal termination), the launcher returns 4 for termination by a signal (a status greater than 128), and otherwise returns the main program's exit status as it is.
- In development, `tools/dev.sh build` creates `.cantor-dev/bin/cantor` (the launcher) and `cantor-bin`.

## Not implemented

- Per-test timeout overrides, and sharding.
