# Sub-Actions

Corresponding spec: [sub-Actions](../../spec/execution/action-semantics.md#sub-actions), [scheduling](../../spec/execution/scheduling.md#sub-actions), [broker protocol](../../spec/distribution/broker-protocol.md#sub-action-requests).

## Declaration

`cantor.ActionSpec.allowingSubActions` adds the extra item `("subActions", true)` to the ActionSpec, so the type does not change. The engine turns it into the requirement token `sub-actions` of the resolved Action; a sub-Action carries `sub-action`. Both are tokens that every worker offers (`cantor.internal.capability.builtin`): they enter the key through the requirements, rules cannot name them, and they do not restrict which worker gets the job.

## The command's side

The Action gets these variables:

| variable | content |
| --- | --- |
| `CANTOR_SUB_ACTION` | path of the helper, a shell script |
| `CANTOR_SUB_ACTION_CONTROL` | directory in which requests and replies are exchanged |
| `CANTOR_SUB_ACTION_REPOSITORY`, `_REPOSITORY_REAL` | the repository root of the sandbox, as given and with links resolved |
| `CANTOR_SUB_ACTION_TMP`, `_TMP_REAL` | the temporary area |

A wrapper writes a request file and runs `sh "$CANTOR_SUB_ACTION" <request file> [marker]`:

```json
{ "argv": ["cc", "-c", "a.c"], "env": {"LANG": "C"},
  "inputs": ["a.c", "a.h"], "outputs": ["a.o"], "outputTrees": [], "earlyOutputs": [], "timeout": 600 }
```

Only `argv` is required; the default timeout is 600 seconds. Relative paths are relative to the directory the helper is run in, which is also the directory the sub-Action starts in. The sub-Action's stdout and stderr go to those of the helper, and the helper exits with its status. It exits 125 when the request cannot be answered.

The helper is a script and not `cantor-worker` itself, whose start alone takes about 0.1 s, paid by every call, hits included. It only copies the request and the current directory into the control directory and waits for the reply. It has no `#!` line that could serve every Action (without `host-commands` the sandbox hides `/bin/sh`): the caller runs it with its own `sh`, and needs `mktemp`, `realpath`, `cat`, `sleep` and `rm` on `PATH`, as the shell tool bundle has.

`earlyOutputs` are files of `outputs` under the repository root; the Action is then a `ResolvedEarlyAction`, and its command publishes them as [early outputs](early-outputs.md) are published. When all of them have arrived, the worker of the asking Action has put them in place and the helper makes the file `marker`. They are not written again at the end, since something may be reading them. A result from the Action Cache makes no marker.

The worker rewrites paths: inputs and outputs become relative to the repository root, or `@tmp/<path>` in the temporary area; in `argv` and `env` values the two directories become `@CANTOR_ROOT@` and `@CANTOR_TMP@`, so that they do not change the key. The worker that runs the sub-Action puts its own directories back. The directory to start in travels as the environment entry `cantor.cwd`.

Files that a sub-Action writes (depfiles, debug information) can name its own sandbox paths, which on macOS differ between attempts. A wrapper should pass the compiler's path-prefix mapping options with the placeholders.

## The worker

One thread per attempt polls the control directory and runs each request in a thread of its own:

1. Check the paths: inside the sandbox, no symbolic link on the way to a produced input or an output, no output overlapping a declared input.
2. A declared input keeps its digest; any other file is stored in the CAS as it is now.
3. Put the Action object in the CAS and ask the build tool with its reference.
4. On status 0, place the outputs in the sandbox. Nothing is written after the outer command has ended.

The first request that cannot be answered marks the attempt: its command's status becomes non-zero (if it was 0) and the reason is added to stderr, so nothing is cached. A sub-Action whose own run ends in a timeout, a containment failure or a missing output is an error response, not a compilation result.

A sub-Action does not take the store's sweep gate (`cantor gc` waits for the outer Action, which already holds it).

## The build tool

`cantor.internal.broker.Client.runAsking` gets each request with a function that has a worker run it. The CLI looks the key up in the Action Cache, else runs it and stores a successful result; the worker asking never reads or writes the cache for it. It prints `[sub-actions] <first output of the outer Action>: N ran, M cached`, and the logs of failed ones.

Identical sub-Actions of one build run once (`cantor.internal.broker.SubShare`, one table per build). Requests share if they agree on the Action key, timeout, requirements and early outputs. The first one looks up the cache and runs; the others get the early outputs published so far and later ones, then the result, and count as cached. A successful attempt stays in the table; a failed one is given to those waiting and removed. After an attempt without a result (an exception: cancellation, timeout, a lost worker) a waiting request starts over, unless it has been told of an early output. Waiting takes no job slot, so it cannot keep the attempt it waits for from running.

Separate builds that ask for the same sub-Action at the same time each run it.

## Broker: the lent slot

Messages (protocol version 11):

```text
worker -> broker -> client   sub id subId request
client -> broker -> worker   sub-early id subId event          (any number, before the reply)
client -> broker -> worker   sub-reply id subId response
client -> broker             submit ... used parent exempt
```

- While a worker has a job that is not itself a sub-job, the broker may give it one queued job asked for by that job, in addition: the **lent slot**. An idle worker is preferred, because it is offered the queued job first.
- One sub-job per asking job is not counted against the client's in-flight limit (`exempt`).

With these two, a sub-Action never waits for a slot that only the Action waiting for it could free, even with one worker and `-j 1`. There is therefore no time in which an outer Action has sub-Actions waiting for a worker and none running, and neither the outer timeout nor the lease needs to be suspended.

When the outer job ends or loses its worker, the broker answers its queued sub-jobs with an error and cancels those running. A lent job is not leased; the liveness of the worker's connection covers it. Its `early` frames are passed on to its client like those of a leased job.
