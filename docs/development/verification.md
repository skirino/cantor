# Verification plan

This non-normative document summarizes the order in which key design assumptions are verified and what is recorded. Individual requirements are authoritatively defined in the [spec](../spec/model/spec.md), and the implementation order in the [development plan](plan.md).

"Described in the design", "implemented", and "confirmed effective on a real workload" are distinguished. In particular, adopting a structure close to Unison's official model is not in itself evidence that the necessary runtime operations or performance can be achieved.

## Priority demonstrations

### 1. Query-driven evaluation and the graph boundary

Targets:

- [lazy evaluation](../spec/planning/lazy-evaluation.md)
- [target discovery](../spec/planning/target-discovery.md)
- [graph freezing](../spec/planning/graph-freezing.md)
- [dynamic graph expansion](../spec/planning/dynamic-graph.md)

Add unrelated subtrees and targets, and confirm that a single target build does not load / evaluate them. Record the number of evaluations of shared dependencies, the re-evaluation range on source / config changes, and the start order of discovery and ordinary Actions.

When an Action tries to return a new target or Provider without going through dynamic graph expansion, confirm that it can be treated as a violation of the convention without changing the graph. When going through expansion, confirm that the invariants of additions only, validation, and finiteness are kept. Discovery from sources or explicit settings is confirmed separately.

### 2. Two rule implementation approaches

Targets:

- [typed Unison rule](../spec/language-rules/typed-unison-rules.md)
- [external rule process](../spec/language-rules/external-rule-process.md)

Define the same target with both approaches, and compare the core-side graph / Action IR and execution results. Confirm that language-specific attribute validation stays in the adapter and that a Unison rule can attach language-specific Providers to a generator Action.

Also try the case where separate rule libraries use Provider types that look like the same name and shape, and record the hash differences, the need for conversion, and the error display. Do not judge compatibility by type name alone.

### 3. Definition completion for a fresh worker

Targets:

- [definition load / cache](../spec/distribution/definition-loading.md)
- [runtime compatibility](../spec/distribution/runtime-compatibility.md)

**Result (cantor-5yi):** the premise turned out to be wrong for data: a data value needs no type definitions to be deserialized, only code that a value refers to needs filling in. See [the spike](spikes/definition-completion.md) and the [design](../design/distribution/definition-loading.md). What follows is the original plan, kept for the parts that still apply (the cached/fresh comparison for code).

Use a worker that has only the common bootstrap and no UCM / codebase. Send an Action object containing data types newly defined on the build tool side, and confirm everything through detection of unknown type hashes, recursive fetching of dependencies, storage, deserialization, and execution by the worker's own code.

Record at least the following separately.

- The publish procedure for the root value and the dependency closure
- How to enumerate missing hashes
- Behavior on differences in runtime / codec version
- The decrease in definition transfer on the second run
- The error content of fetch failure, missing dependencies, and deserialization failure

Do not assume that storage integration is complete with existing APIs such as `Value.load` alone. Whether it can be realized with the existing `Remote` and the like, or a thin custom implementation is needed, is also decided here.

### 4. Execution path shared by local and remote

Targets:

- [local execution](../spec/execution/local-execution.md)
- [broker protocol](../spec/distribution/broker-protocol.md)
- [hermeticity](../spec/hermeticity/spec.md)

Run the build tool / broker / worker as separate processes locally, and confirm that the worker does not refer to the build tool's memory or UCM. Then change the endpoint and storage adapter, run the same Action remotely, and compare that the Action semantics do not change.

Cause worker crash, missing object, cancel, timeout, and duplicate requests, and record the observed behavior. While the detailed retry / dedup / lease semantics are undecided, do not promote verification results to requirements on one's own.

### 5. Cache identity and storage

Targets:

- [Action Cache identity](../spec/caching/action-cache-identity.md)
- [CAS](../spec/storage/cas.md)
- [retention / GC](../spec/storage/retention-and-gc.md)

Confirm that the same Action content yields the same key regardless of the state of the runtime or the definition cache, and conversely that differences in command / input / toolchain and the like appear in the key. Do not confuse codec changes of serialized Unison objects with long-term Action Cache identity.

For the CAS, verify the client-side content digest, the tree / archive of small files, and the separation from the action-cache. Do not treat an ETag as a content digest. For many small files, record the number of requests, latency, and throughput, not only total bytes.

### 6. External Python environment

Targets:

- [external dependencies](../spec/artifacts/external-dependencies.md)

Build the environment ArtifactTree from `pyproject.toml + uv.lock + pinned toolchain`, and pass it to the validation / manifest Actions and subsequent builds / tests. When file names or manifest contents in the environment are reflected in targets / graph edges, confirm that the invariants of dynamic graph expansion are kept.

The opt-in `test/e2e/python-uv-env` case pins the uv archive for `Configuration.platform` with `mise.lock`, extracts it in a non-network Action, and uses `uv sync --locked` to install `six` into an exact uv-managed CPython prefix. The prefix itself is the output ArtifactTree; the consumer maps it under another name and invokes its Python with no host Python, uv, network access, or external cache. Cold and cached steps verify both forms. Run it with `CANTOR_E2E_SLOW=1 tools/test/e2e.sh python-uv-env`.

### 7. Deterministic / chaos execution

Targets:

- [Hermit](../spec/determinism/hermit.md)

Compare stdout, stderr, exit status, and artifact digest on the same worker and on different workers. Record whether unsupported syscalls and execution forms can be detected as failures, the overhead, and reproduction with chaos seeds.

Distinguish the results of native, deterministic, and chaos, and do not take success under a fixed schedule as evidence of the absence of races.

### 8. Verification items for recent decisions

Confirm the following items together with the relevant demonstrations.

- Whether tools installed with mise (a design candidate) run at an arbitrary path inside the sandbox (whether they are relocatable). Verification of lockfile completeness, and the effect of using the GitHub API ([toolchain acquisition](../design/hermeticity/toolchain.md)).
- On macOS, whether collisions of paths differing only in case and differences in Unicode normalization form are detected or absorbed ([path and label rules](../spec/artifacts/paths.md)).
- When building for Linux x86_64 from a macOS arm64 build tool, whether discovery runs in a local container ([target discovery](../spec/planning/target-discovery.md)).
- Whether, among workers with different base environments (libc versions), the Action keys differ and the broker dispatches only to compatible workers ([supported platforms](../spec/execution/platform.md)).
- Whether no writes to the Action Cache happen with the cache usage modes (read-only, off) ([cache usage](../spec/caching/cache-usage.md)).
- The decision of reuse of the discovery cache and instantiation cache by the read set (it is not invalidated by changes to unrelated files and is invalidated by changes to files that were read).
- Whether Actions with the same Action key share an attempt within the same build as long as it satisfies their execution requirements ([scheduling](../spec/execution/scheduling.md)).

## Recording scale and performance

Increase step by step up to 10,000 to 100,000 targets, and measure the following separately from functional verification.

| Area | Main measurement targets |
| --- | --- |
| Source / compile | Ingestion targets, parse / typecheck time, effect of the independent compile cache |
| Target instantiation | Graph / IR generation, dynamic graph expansion, reprocessing on unrelated changes, time on cache hit |
| Runtime | Short-lived CLI / daemon, interpreter / JIT, definition load time |
| Execution | Cache hit, worker cold start, parallelism, effect of Action splitting |
| Storage | Object count, request count, bulking, latency, cache locality |

Attach the repository layout, target count, cache state, worker / runtime version, and backend used to each measurement. The fact that an initial small PoC works must not be taken as a guarantee that it scales for large repositories.

## Reflecting after verification

When verification reveals a difference from the spec or refutes an unverified assumption, do not update only the plan document as a success; review the requirements, assumptions, and open questions of the relevant spec. Time-dependent records such as execution procedures and measured values are not brought into the spec in bulk, and are left in this area or on the experiment record side.
