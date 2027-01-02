# Commands

Run `cantor` anywhere inside a repository: the root is the closest directory, upwards, that has a `cantor.toml` (it may be empty).

```text
cantor build [options] <label or pattern>...
cantor test  [options] <label or pattern>...
cantor query targets [pattern] | deps <label> | rdeps <label> | show <label> | host [pattern] | validate
cantor fingerprint [--platform P] [--env NAME=VALUE] <label|pattern>...
cantor gc [--keep-days N] [--cas-grace-days N] [--dry-run]
cantor pin <version>        # installed releases only, see installation.md
cantor engine status|stop|kill|serve
cantor volunteer start|stop|status
cantor cache withdraw <name>
cantor version
```

## Labels and patterns

| | |
| --- | --- |
| `//hello:shout` | the target `shout` of the package in `hello/` |
| `:shout` | a target of the package of the current directory |
| `//hello:all` | every target of a package (`query targets` also takes `//hello`) |
| `//hello/...`, `//...` | every target of the packages below a directory |

## build

Builds the targets and what they depend on. One line per target: `[ran]`, `[cached]`, `[alias]`, `[failed]`, `[skipped]`. Outputs are copied to `cantor-out/<package>/<name>/`, with the command's output in `action.log` there.

## test

Builds, then runs the test of each selected target: `[passed]`, `[FAILED]`, `[not run]`. A pattern selects the tests among what it matches; naming a target that has no test is an error. The log is `cantor-out/<package>/<name>/test.log`. A passing test is cached like any other result.

## Options of build and test

| | |
| --- | --- |
| `-k`, `--keep-going` | after a failure, go on with what does not depend on it |
| `-j N`, `--jobs N` | workers, and commands run at once (default: the number of CPUs, at most 8; 1 in a container) |
| `--show-output` | print the output of the commands, also of cached ones |
| `--env NAME=VALUE` | set a configuration setting for this run |
| `--platform P` | the target platform; see [platforms](#platforms) |
| `--cache=rw\|ro\|off` | read and write the result cache (default), only read it, or neither |
| `--local-cache=…`, `--remote-cache=…` | the same for one of the two caches |
| `--broker HOST:PORT` | use a running broker instead of starting workers; `local` to start them although the settings name a broker ([remote](remote.md)) |
| `--max-in-flight N` | most jobs this build keeps at the broker (default 64) |
| `--worker-wait SECONDS` | how long jobs wait at a broker (`--broker`) for a compatible worker before they fail; without it the broker decides |
| `--digest-only` (build) | report the digests of the outputs, write nothing to `cantor-out/` |
| `--test-arg ARG` (test) | append an argument to the test command; repeatable |
| `--test-filter F` (test) | set `CANTOR_TEST_FILTER=F` for the test; what it selects is up to the test program |
| `--experimental-lib RELEASE=#HASH` | try another pin of a rule library for this run |
| `--no-resident` | run in this process instead of the [resident engine](#resident-engine); also of `query` |

`--test-arg` and `--test-filter` are part of the cache key: each combination is run and cached on its own.

## query

Reads the build files without running any command. `targets` lists labels (of a `//package`, `//dir/...` or the whole repository), `deps` and `rdeps` follow dependencies, `show` describes one target, and `validate` checks the whole repository.

`query host` lists what depends on the machine that runs it: targets and tests that declare `host-commands`, `host-shell` or `network`. `forbid` in [`cantor.toml`](settings.md) turns a choice of them into errors.

## fingerprint

`cantor fingerprint` tells whether what a target builds may differ between two source trees, without building it. It prints one line per target, `<fingerprint>  <label>`, sorted by label:

```sh
cantor fingerprint //app:image > fingerprint.new
cmp -s fingerprint.deployed fingerprint.new || deploy
```

- The value changes when a source the target reads, a command, an environment variable or anything else in its [Action keys](../spec/caching/action-cache-identity.md#items-in-the-key) changes, directly or in a dependency. Comments, tests and unrelated targets do not change it.
- Different values mean that the outputs may differ, not that they do.
- Nothing is built, except what a [graph expansion](../spec/planning/dynamic-graph.md) needs to know which targets exist.
- Compare values taken on the same kind of machine: the OS version of a macOS host is part of them, and a target with host-pinned Actions also depends on the host platform.
- If any value cannot be determined, the command fails and prints none.

To compare two commits, run it on each checkout; `cantor` does not take revisions.

## gc

Frees space in the local store: results not used for `--keep-days` days (default 30) and the files nothing else needs. `--dry-run` only reports. It never runs by itself: on a machine that builds unattended, such as a self-hosted CI runner, run it regularly (for example from cron). While a build uses the store, `gc` leaves the stored files alone and says so, so run it when the machine is idle.

## Resident engine

`build`, `test` and `query` run in a background process of the checkout, the engine, which starts on demand and keeps local workers between commands. Results are the same without it: `--no-resident` or `CANTOR_NO_RESIDENT=1`, for example in CI.

- `cantor engine status` shows it.
- `cantor engine stop` lets running builds end and then ends it; `cantor engine kill` does not wait.
- `cantor engine serve` runs one in the foreground.

## Volunteer workers

Offers this machine to a shared [broker](remote.md#external-broker) as Linux workers in containers (docker is needed):

```sh
cantor volunteer start --jobs 4 --cpus 8 --memory 16g --broker host:port
cantor volunteer status
cantor volunteer stop                 # waits for running jobs; --drain-seconds S, default 300
```

The remote cache and the tokens that the owner of the service gave you are taken from the environment (`CANTOR_REMOTE_STORE`, `CANTOR_WORKER_TOKEN`, `CANTOR_S3_ACCESS_KEY`, ...; see [remote](remote.md)). The images are those of the [settings](settings.md) `linux-base-image` and `linux-worker-image` when run inside a repository, else of `CANTOR_LINUX_BASE_IMAGE` and `CANTOR_LINUX_WORKER_IMAGE`. Details and what remains exposed: [design](../design/execution/volunteer-workers.md).

The service can take back what a volunteer's workers returned: `cantor cache withdraw <name>` removes the cached results recorded for that name. It needs the remote cache and write access to it.

## Platforms

Without `--platform` (or `platform` in the settings) the target is this machine's platform. With an [external broker](remote.md#external-broker) any supported platform can be built. With local workers, another platform can be built only for `linux-arm64` on a macOS arm64 machine, in a container (docker, for example with colima). The two images are named by digest in the [settings](settings.md) (`linux-base-image`, `linux-worker-image`), or built from a checkout of this repository with `tools/linux-worker/build.sh`. The local store must be under your home directory, which is what the VM sees.

## Exit status

0 success, 1 build failure, 2 wrong arguments, label or settings, 3 a test failed, 4 interrupted.

Details: [commands and exit status](../design/execution/cli.md).
