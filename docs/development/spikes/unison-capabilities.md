# Spike: Unison capabilities needed by the build tool / worker

A non-normative investigation record. Environment: UCM `release/2.0.2` (built 2026-11-22), `@unison/base` 8.2.1, macOS arm64. Items confirmed by running on a real machine, items whose existence was only confirmed, and unconfirmed items are distinguished.

## Conclusion

The approach of implementing the build tool, broker, and worker in Unison is **likely to be viable**. The necessary features are mostly present. However, there are the following gaps that the design must cover.

- Environment variables and cwd cannot be specified directly for a child process.
- There are no operations for symlink, hardlink, file copy, chmod (mode), or file lock.
- Evaluating `BUILD.u` in UCM takes about 1 second each time (about 0.6 seconds if the process is reused. For the breakdown, see [UCM evaluation time](#ucm-evaluation-time)).

## Confirmed items

| Item | Result | Content |
| --- | --- | --- |
| Process start | Works | `IO.Process.start : Text -> [Text] ->{IO} (Handle, Handle, Handle, Process)`. There are `wait`, `exitCode`, and `kill`. stdout, stderr, and the exit code could be obtained. |
| Environment variables and cwd | Workaround needed | `start` has no arguments for environment variables or cwd. They could be specified with `/usr/bin/env -i A=1 ...` and `sh -c 'cd dir && ...'`. |
| Concurrent reading of stdout and stderr | Works | stdout and stderr were read concurrently with `IO.concurrent.fork` and `Promise`. With a process that outputs 1MB to each, there was no deadlock. |
| File I/O | Works | `readFile`, `writeFile`, `appendFile`, `open` (Handle, stream), `exists`, `isDirectory`, `getSize`, `getTimestamp`. |
| directory | Works | `createDirectory`, `directoryContents`, `removeDirectory`, `renameDirectory`, `createTempDirectory`. |
| File attributes | Partial | `getPermissions` / `setPermissions` use `Permissions` (a tuple of Booleans). Fine-grained mode specification is not possible. |
| SHA-256 | Works | `crypto.hashBytes HashAlgorithm.Sha2_256`. Reading and hashing a 200MB file takes about 0.5 seconds excluding startup. It matched `shasum -a 256`. |
| Value serialization | Works | `Value.value`, `reflection.Value.serialize_v4`, `Value.deserialize`, `Value.load`. |
| Decoding without type definitions | Works | Data of a `structural type` was serialized and decoded in another codebase that has no type definition by writing the same declaration. Transferring the type definition was not necessary. |
| compile | Works | A `.uc` was created with `compile` and could be run with `ucm run.compiled`. Startup is 40 to 60 ms. |
| bundle | Works | A self-contained executable (about 24MB) could be built with `ucm bundle`. Startup is about 20 ms. |
| Starting as a child process of UCM | Works | A Unison program running in UCM started `ucm run.file` and `ucm run.compiled` as child processes and could read stdout. |
| Evaluating a file in UCM | Works | `ucm -C <codebase> run.file <file> <symbol>`. About 1 second each with a base-only codebase. |
| Fetching from Share | Works | `lib.install @unison/base`, `@unison/json`, `@unison/http`, `@unison/routes` succeeded. Installing http, json, and routes took several minutes (cause unconfirmed). |

## UCM evaluation time

Measured with a codebase with base installed (macOS arm64, approximate values from several measurements).

| Measurement | Time |
| --- | --- |
| Open the codebase and exit (`ucm -C <codebase> --exit`) | about 0.17 seconds |
| Evaluate a file that does nothing with `run.file` (does not use base) | about 0.45 seconds |
| Evaluate a small file that uses base with `run.file` | about 0.97 seconds |
| Evaluate the same file reusing the `ucm mcp` process (second time onward) | about 0.57 seconds |

- It is not only the startup cost. Reusing the process shortens it by about 0.4 seconds, but about 0.6 seconds remain. The remainder is thought to be the file's typecheck and execution time (the breakdown is unmeasured).
- The time varies with file size and the amount of libraries depended on. Measurement with a real `BUILD.u` has not been done.
- There was a measurement where `ucm version` took about 1.8 seconds. The cause is unknown (possibly a first-run effect).

## Items whose existence was only confirmed (execution unconfirmed)

- `@unison/json` (`Decoder`), `@unison/http` (client, server, websocket).
- The `TcpConnect` ability (TLS client).
- `ucm mcp` (an MCP server over stdin / stdout. There are tools that can execute code, such as `transcript-io`).

## Missing features

The following were not found in `@unison/base` and with `find.all`.

- Creating and reading symlinks. hardlink. file copy. `chmod` (mode specification). file lock.
- Specifying environment variables, cwd, and resource limits for a process.

The workaround is to start external commands (`cp`, `ln`, `chmod`, `tar`, `env`, `sh`) as processes. When handling a large number of small files in placing inputs (materialize), the number of process starts affects performance. They need to be handled in bulk with `cp -R` or `tar`.

## Implications for the design

- **Make Action objects data of a `structural type`**. They can be decoded without transferring type definitions to the worker. Changing a type's structure changes its hash, so this is managed with the Action protocol version. A `unique type` has a different hash for each declaration, so it is unsuitable for protocol types.
- **Compose sandbox execution from external commands**. Start macOS `sandbox-exec`, a Linux container, and so on with `IO.Process.start`. Environment variables and cwd are also specified by a wrapper.
- **The roughly 1 second of `BUILD.u` evaluation** leaves about 0.6 seconds even when the process is reused. Caching evaluation results by read set and definition hash ([instantiation cache](../../spec/caching/instantiation-cache.md)) and batching the evaluation of multiple targets become important. Starting a process per query is slow.
- **bundle** is promising as the worker's distribution format (fast startup, no UCM needed).

## Unconfirmed items

- Real operation of the HTTP server and client. Usability of JSON encode and decode.
- Incremental hashing of large files (per chunk) and memory usage.
- Concurrent execution of many started processes. timeout and sleep.
- That `Value.load` returns `Left` for a missing `term` (function) (code other than data).
- Evaluation time and the typecheck breakdown at the size of a real `BUILD.u`.
- Operation on Linux x86_64 (only macOS arm64 this time).
- Memory and GC behavior of a long-running program.

## Hints for reproduction

- `ucm -C <codebase> transcript.in-place <file>.md` can run while modifying the codebase. A transcript stops at the first failing stanza.
- `find` does not search `lib`. Use `find.all`.
- `-p` (project specification) cannot be attached to `run.file`.
