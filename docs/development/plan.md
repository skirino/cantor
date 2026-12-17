# Development plan

This document records the order for understanding and demonstrating the spec. The authoritative source of the specification is the [model spec](../spec/model/spec.md) and the area specs reachable from it; this plan must not be used as grounds for requirements that cannot be realized.

The PoC may keep the scale of the repository and language features small. On the other hand, adopting a central API that assumes eager registration of all targets would make later design changes large, so query-driven evaluation is kept in mind from the start. Action objects are data only, and the worker executes with its own code. Attempt the completion of the data type definitions needed for deserialization early.

## Stage 1: core IR and query-driven evaluation

- Define the language-independent `TargetSpec`, Artifact, and Action IR
- Confirm the boundary between `Target<P>` for Unison rules and language-specific adapters
- Evaluate only the targets needed by a single query
- Validate cycles, duplicate outputs, and undefined references over the dependency closure, and dump the graph
- Confirm that unrelated subtrees other than `//app:test` are not evaluated and that shared dependencies can be memoized
- Experiment with the path of source update, typecheck, definition resolution, and engine evaluation in UCM

## Stage 2: discovery and two rule implementation approaches

- Generate the same target with both a typed Unison rule and an external process + JSON
- Confirm that the core obtains the same normalized graph / Action IR
- Confirm that target additions by discovery complete before graph freezing and cannot modify the frozen part
- Confirm that targets / Providers can be added by dynamic graph expansion from the contents of an Action's output, and that the invariants of additions only, validation, and finiteness are kept
- Confirm the Unison rule path where a generator Action can expose `PythonLibraryInfo` and the like
- Confirm that `pythonLibrary` / `pythonTest` and the like treat hand-written and generator targets the same way
- Confirm invalidation with the discovery cache separated from the ordinary Action Cache

## Stage 3: local broker / worker and type definition completion

- Execute Actions with the build tool, a separate-process broker / worker, and a local disk object store
- Relay opaque object references through the broker
- Start a fresh worker without UCM / codebase
- Send the worker an Action object containing data types newly defined on the build tool side
- Confirm that the worker can complete the dependency closure of unknown types from storage, deserialize, and execute with its own code
- Measure that definition transfer decreases through the cache on the second run
- Confirm that the Action Cache key, which does not include the definition cache, is stable across runtimes

## Stage 4: remote execution / cache

- Connect to object storage and remote workers without changing the local protocol
- Store to and retrieve from the Action Cache and CAS from the input tree, command, and output specification
- Try worker crash, missing object, deserialization failure, retry, and cancellation
- If Cloudflare is adopted, connect to Workers / Durable Objects / R2
- Also consider a Unison worker on Cloudflare Containers, and measure the effects of cold start, cache locality, and ephemeral disk
- REAPI compatibility is not an initial mandatory scope

## Stage 5: external Python environment

- Build the environment ArtifactTree from `pyproject.toml + uv.lock`
- Compose validation and manifest generation as Actions
- Use the whole environment as input to subsequent builds / tests
- When the contents of the environment ArtifactTree or manifest are used for dynamic graph expansion, confirm that the invariants are kept

## Scaling up and measurement

Measure up to 10,000 to 100,000 targets, including I/O, not only functionality.

- Independent compile cache per package / module
- Time from source update to parse / typecheck
- Type definition completion and dependency completion time
- Time for target instantiation, dynamic graph expansion, and IR generation
- Comparison of new process / daemon and interpreter / JIT
- Time on hits of the discovery cache, instantiation cache, and Action Cache
- Amount of reprocessing on unrelated definition changes, and not loading unrelated subtrees
- Provider compatibility and error display between independent rule modules
- Operation count, latency, and throughput of R2 / local store for many small files
- GC and retention of objects / type definitions / caches
- Pipelining evaluation and execution

## Hermit experiments

- Compare stdout, stderr, exit status, and artifact digest on the same worker
- Compare across different workers / kernels / CPUs
- Confirm that unsupported syscalls and execution forms fail closed
- Measure execution overhead
- Confirm reproduction of problems found with chaos seeds
