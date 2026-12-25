> **This document is a historical record.** The first connection (a pipe) without a broker has been replaced by a configuration that uses the broker. For the current configuration, see [broker implementation](../distribution/broker.md). The "Findings from the implementation" below (buffering and deadlock, specifying environment variables and cwd, timeout) are still valid.

# Connection between the build tool and the worker (first vertical slice)

Corresponding specs: [local execution](../../spec/execution/local-execution.md), [broker protocol](../../spec/distribution/broker-protocol.md). Implementation: `packages/cantor-internal/60_worker.u`. This is provisional (not final).

## Temporary deviation

In the first vertical slice, **there is no broker**: the build tool starts the worker as a child process and connects to it directly through standard input and output (pipes). With only one worker, neither routing nor leases are needed. The spec says that the broker is used even locally, so this is a **temporary deviation**. The broker is added in the next stage.

To keep the deviation small, the following points follow the spec.

- The build tool and the worker are separate processes. The worker's executable (`cantor-worker`) is created with `ucm bundle`.
- Only a **reference** to the Action object (a digest on the CAS) is sent. The worker obtains the Action object and the inputs from the CAS. It also stores outputs in the CAS and returns a reference (digest) to the ActionResult.
- The worker does not refer to the build tool's memory.

## Communication

- **framing**: an 8-byte big-endian length + the body.
- **request**: a kind marker (`cantor-run-v1`) and the digest of the Action object.
- **response**: `ok` + ActionResult, or `error` + a message.
- The worker processes request-response pairs in order and exits when stdin is closed. The startup argument is the store root.

## Findings from the implementation

- **buffering**: Standard output and the child process's stdin are buffered by default. Unless `Handle.setBuffering ... NoBuffering` is set, the other side keeps waiting for a response.
- **deadlock**: If a large frame is written entirely before reading, the pipe buffer fills up and both sides stop. Writing and reading must be done in separate threads (confirmed by a test). The current protocol uses only small frames, so this is not a problem.
- **Environment variables and cwd for the child process**: `IO.Process.start` cannot specify them. They are specified with `/usr/bin/env -i K=V ... /bin/sh -c 'cd "$1"; shift; exec "$@"' sh <dir> <argv>`. `argv[0]` is an absolute path (because `PATH` is not set).
- **timeout**: A separate thread checks for termination every 50 ms and `kill`s the process when the time is exceeded. The exit status is 124.

## Not implemented

- The sandbox (read-only inputs, network blocking, blocking of host files).
- The location of the temporary area (`<store root>/sandbox/`) and cleanup (running `rm -rf` as a process).
