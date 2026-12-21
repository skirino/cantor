# Commands and exit status (implementation)

Corresponding specs: [User-facing commands](../../spec/execution/commands.md), [Build artifacts and result reporting](../../spec/execution/build-results.md). Implementation: `src/99_cli.u`, `scripts/cantor-launcher.sh`. This is provisional (not final).

## Commands

```text
cantor build [-k|--keep-going] <//package:name>...
cantor test  [-k|--keep-going] <//package:name>...
cantor gc [--keep-days N] [--cas-grace-days N] [--dry-run]
cantor query targets [//package] | deps <label> | rdeps <label> | show <label> | validate
cantor version
```

- Multiple targets can be specified. The closure of their dependencies is built together, in dependency order.
- By default, the build stops at the first failure. With `-k` (`--keep-going`), parts that do not depend on the failure continue, and targets that depend on a failed target become `[skipped]`.
- Progress is printed to standard output per target as `[ran]`, `[cached]`, `[failed]`, `[skipped]`. The details of a failure (command, exit status, stdout, stderr) are printed to standard error as `error: ...`.

## gc

Frees space in the local store ([local store](../storage/local-store.md#retention-and-gc)): Action Cache and plan-cache entries older than `--keep-days` (default 30) go, then the blobs that no remaining entry needs and that are older than `--cas-grace-days` (default 1). `--dry-run` only reports. Exit status 0; 2 for a bad option.

## query

This is a [read-only query](../../spec/planning/graph-validation.md). It does not run Actions and does not start workers. `BUILD.u` is compiled and loaded through the same path as in a normal build (the plan-side cache is used). The frontend status lines are printed to standard error.

| query | Content |
| --- | --- |
| `targets [//package]` | List the labels of the targets in the whole repository (or in that package) |
| `deps <label>` | Labels of the transitive dependencies (excluding the target itself) |
| `rdeps <label>` | Targets in the whole repository that (transitively) depend on the target |
| `show <label>` | The content of the target (dependencies, command, inputs, outputs, default output, whether it has a test) |
| `validate` | Static validation of the whole repository. Exit status 1 if there is a problem |

Problems detected by `validate`: undefined dependencies, using the output of a target that is not a dependency as an input, references to nonexistent outputs, placing different Artifacts at the same input path, paths that leave the sandbox, duplicate declarations of the same output, dependency cycles. Packages whose `BUILD.u` fails to load (type errors, targets of a different package, duplicate labels) are also reported (other packages continue). A whole-repository query scans directories that contain `BUILD.u` to find packages (directories starting with `.` and `cantor-out` are excluded).

Dynamic expansion does not exist yet, so the display for the case where a query result is partial is not implemented.

## Concurrent execution

- A task is created per target. A task waits for the completion of the targets it depends on, and then runs the Action (it does not run it on a cache hit). Targets without dependencies run concurrently. The number of Actions running at the same time is determined by the number of workers (`-j N`) (the rest wait in the broker's queue).
- Progress lines are printed **in dependency order (closure order), not in completion order**. They are printed in order from the finished leading part. The output therefore has a fixed order regardless of execution speed.
- By default (stop at the first failure), no new Action is started after the first failure. Actions that are already running are waited for until they finish. Targets that were not started are not reported (`NotStarted`).
- Within the same build, **Actions with the same Action key run only once**. The target that requested it first runs it, and the other targets wait for its result and report it as `[cached]`. Failures are shared as well.

## Options

- `-k`, `--keep-going`: As described above.
- `--cache=rw|ro|off`: How the Action Cache is used. `rw` (default) reads and writes. `ro` only reads and does not write to the Action Cache. `off` neither reads nor writes. With `off`, a throwaway scratch store (under `<store>/scratch/`) is used and deleted at exit, so the existing cache is neither read nor changed. The plan-side cache (the `BUILD.u` bundle) is not affected. Even with `ro`, output blobs are written to the CAS (they are needed to pass data between Actions). [Cache usage](../../spec/caching/cache-usage.md)
- `--max-in-flight N`: The most jobs this build keeps in flight at the broker (default 64; `max-in-flight = "N"` in the settings). The limit in force is the lower of this and the broker's ([sharing](../distribution/broker.md#sharing-fairness-limits-and-reports-of-waiting)). Actions that wait for a free slot, and jobs that wait at the broker, are reported on standard error as `[waiting] ...` lines.
- `-j N`, `--jobs N`: The number of workers to start per required group, and the build-wide limit on concurrently running Actions (default: the number of CPUs, at most 8; 1 for a worker in a container). A Linux-container build starts target and host groups but does not double this limit. The broker and the workers are started as child processes ([broker](../distribution/broker.md)).
- `--platform <platform>`: The target platform (`macos-arm64`, `linux-x86_64`). The default is the `platform` in the settings file, or, if absent, this machine's platform. An unsupported platform, or a platform for which there is no worker (currently, any platform other than this machine's), is a user error.
- `--env NAME=VALUE`: Specifies a configuration setting (`[env]`) per run.
- `--show-output`: Prints the stdout and stderr of the Actions of the built targets to standard error (the same on a cache hit). By default, the output of successful Actions is not shown.

## Settings files and the repository root

- The repository root is the ancestor directory (including the current directory itself) that contains `cantor.toml` and is closest to the current directory. If there is none, it is a user error. Commands can be run from any directory inside the root. A `:name` label is resolved relative to the package of the current directory (the path relative to the root).
- `cantor.toml` (repository settings) and `cantor.user.toml` (user/machine settings; optional, not committed) are read. The format is a small subset of TOML: comments (`#`), `platform = "..."`, `cache = "rw|ro|off"`, and the `[env]` table (`NAME = "value"`). The precedence is repository settings, user settings, command line, in that order, with later ones overriding earlier ones.
- The settings are passed to the `targets` of `BUILD.u` as `cantor.Configuration`. `BUILD.u` defines `targets : cantor.Configuration -> [cantor.TargetSpec]` and reads them with `cantor.Configuration.platform` and `cantor.Configuration.setting`. The Configuration supplies the default target platform of every Action. A rule may instead pin an Action to the build-tool host with the `host` selector (`|> onHost` in the command helpers).
- The `BUILD.u` bundle contains the function (`targets`) and the code it depends on. The build tool loads it with `Code.cache_` and applies the configuration. The configuration is not part of the bundle's cache key (the bundle is not rebuilt per configuration).

## Action logs and test logs

- For each built target, the stdout and stderr of the Action are written to `cantor-out/<package>/<name>/action.log` (also for successful Actions and cache hits). The output of a failed Action is always included in `error:`.

## test

- The fifth field of `TargetSpec` (`Optional TestInfo`) is the test information. `TestInfo` holds the declaration (`ActionSpec`) of the Action that runs the test. Exit status 0 means success. The target's own output (`OutputRef`) can be used as an input.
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

- A user error is represented by a failure of type `cantor.UserError` (`cantor.failUser`). Any other failure is treated as a build failure.

## launcher

The Unison runtime cannot specify the exit status of a process (an uncaught exception always ends with 1). Therefore `cantor` wraps the main program (`cantor-bin`) in a thin shell launcher (`scripts/cantor-launcher.sh`).

- The main program writes the exit status to the file pointed to by the environment variable `CANTOR_EXIT_FILE`. The launcher reads that file and exits with the same value.
- If the file was not written (termination by a signal, or abnormal termination), the launcher returns 4 for termination by a signal (a status greater than 128), and otherwise returns the main program's exit status as it is.
- In development, `scripts/dev.sh build` creates `.cantor-dev/bin/cantor` (the launcher) and `cantor-bin`.

## Not implemented

- Attempting to cancel running Actions on interruption (Ctrl-C).
- Specifying a set of targets such as `//...` (`test //...` selecting only targets with test information). This requires interpreting patterns.
- Per-test timeout overrides, and sharding.
