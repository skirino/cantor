# Action semantics and the boundary with REAPI

## Purpose and scope

Defines the Action representation commonly required for local / remote external execution, and the execution semantics that must be maintained even when REAPI is not required.

## ActionSpec / ActionResult

For external execution and the Action Cache, `ActionSpec` must be able to represent at least the following: command argv, inputs (references to Artifacts), declared output paths or ArtifactTrees, environment / cwd, platform / worker requirements, network access policy, timeout, executor / tool identity, and execution policy ([ExecutionPolicy](../determinism/execution-policy.md)). `ActionResult` must be able to represent at least the exit status, output digests, references to stdout / stderr, and execution metadata.

Which `ActionSpec` items go into the Action key and which do not is defined in [Items included in the key](../caching/action-cache-identity.md).

The platform and other worker requirements describe the environment needed to execute the Action. They are resolved independently for each Action and matched against worker capabilities as defined in [execution requirements and worker capabilities](worker-capabilities.md). A target ISA for an Artifact does not by itself become an execution requirement of the Action that produces it.

## Declaration at plan time and resolution at execution time

`ActionSpec` is a **declaration** obtained at graph freezing. Inputs are expressed as references to Artifacts and do not hold the content digests of the inputs.

Immediately before an Action is executed, all of its input Artifacts must have immutable, retrievable digests. They ordinarily come from final successful execution or an Action Cache hit, but a declared [early output](#early-output-publication) can become ready while its producer is still running. At that point the inputs are resolved to content digests, yielding the input root digest.

- The **Action key** is the digest of the canonical representation of the `ActionSpec` with inputs resolved to content digests. It can be computed only after every actual input is determined, and is not computed at graph freezing. Early input readiness does not require other outputs or completion of the producing Action.
- The **Action object** (the data passed to the worker) represents the resolved `ActionSpec`. It includes the information the worker needs to fetch the inputs (such as the input root digest).

For the field layout and how the types are divided, see [design: Structure of ActionSpec / ActionResult](../../design/execution/action-spec.md).

An Action object is data that represents an `ActionSpec` and contains no functions or code. The meaning of execution is given by the worker-side implementation, and differences in it are expressed by the Action protocol version and the executor / tool identity. For a [Function Action](#function-actions) the Action object is still data only, but it names by digest a code closure that the worker fetches and runs.

What is passed to the broker is not the inline payload of the whole ActionSpec but the Action object reference on object storage plus control information such as routing. The representation of `ActionSpec` / `ActionResult` and the broker's [`BrokerEnvelope`](../distribution/broker-protocol.md) are treated as separate layers.

The [Action Cache key](../caching/action-cache-identity.md) is the Action key above and uses a stable canonical representation intended for long-term storage. The object references and definition hashes used to distribute code are not treated as identical to the long-term Action identity.

## Function Actions

A plan may declare a Unison function as its Action. The build tool publishes the function and its complete code closure as one content-addressed object, but the resolved Action object remains data: it contains only that closure object's content digest and its declared inputs and outputs. Loading the closure requires only that object, not a request for each definition.

- The code of a Function Action is **trusted**, in the same way as the commands that process Actions run, whether it comes from the repository or from a rule library. Keeping malicious code out is the responsibility of other layers ([threat model](../hermeticity/spec.md#threat-model)). The isolation below is therefore not containment of malicious code: it keeps undeclared inputs out of the result and keeps a failing function from taking down the worker.
- The worker executes every Function Action in a separate child process. Loading or deserializing the function's code must not occur in the worker process either. A crash, fatal runtime error, or exhausted memory allowance in either the loader or the function's execution child is an unsuccessful Action, not a worker crash, and the worker remains able to serve subsequent Actions.
- Before the function runs, its required closure is staged into an Action-local object store. The function execution child sees only that store, its declared inputs, and its writable execution area. The staged store and inputs are read-only, it receives no remote-store credentials, and external network access remains disabled by its Action network policy. Only the loader may use the configured store connection and may not apply the loaded function.
- Timeout and cancellation cover closure staging and execution together, including output collection. Each child has the [descendant containment](#action-process-containment) required of every process Action. A detached descendant must not be able to keep the Action waiting for output collection beyond timeout or cancellation. The memory allowance applies independently to each child.
- A timeout, cancellation, crash, or memory-limit failure produces no cacheable successful ActionResult. The mechanism used to establish the memory ceiling is an execution-runtime concern and does not change the function's declaration or input identity.
- The function receives each declared regular-file input as its exact bytes at the declared path. No UTF-8 decoding, newline conversion, or other content normalization is part of the function boundary. A successful function returns output byte sequences by path. Every declared output must be present; a missing declared output is an unsuccessful Action. Returned entries outside the declared output set are ignored rather than collected. Directory/tree inputs, executable-output declarations, symlinks, and streaming files require separately specified forms.
- A function can report an expected failure as a value with a diagnostic message. This is an unsuccessful Action with no successful partial output set, like a raised exception, deserialization failure, crash, timeout, cancellation, or memory-limit failure. None of these failures produces a cacheable successful ActionResult.
- Function Action identity includes its entry-point contract and every runtime and value/code serialization ingredient that can change the execution of the same declared function. This identity is specific to Function Actions and does not invalidate unrelated process Actions or change platform routing. A worker that cannot execute the requested identity must fail explicitly rather than interpret the function with a different runtime or serialization contract.
- The entry-point type restricts the public declaration API. Neither it, serialized values nor code closures are a type or effect security boundary. The isolation requirements above apply regardless of whether the function's inputs and results are text or bytes.

## timeout

Every Action has a timeout. A default timeout is also applied to Actions for which the rule does not specify one. The default value is decided in the [design](../../design/execution/action-spec.md). A rule can override the default per Action.

- The timeout covers everything a worker does for an attempt, from receiving the job to returning the result: obtaining the Action object, inputs, toolchain, and code, preparing the execution environment, execution, collecting outputs, and storing them. A hang during a transfer therefore ends in a timeout too. Waiting for a worker is not included. The value must allow for these times, which vary with the size of inputs and outputs, what the worker already has, and the network.
- An Action that reaches its timeout is a failure. As with ordinary failures, it is [not cached](../caching/action-cache-identity.md).
- The timeout is [not included in the Action key](../caching/action-cache-identity.md#items-in-the-key).

## Action process containment

Every child launched to execute an Action must have per-attempt containment that covers its recursive descendants, not just the direct child and processes remaining in its original execution group.

- Normal return, timeout, and cancellation must terminate all of the child's remaining descendants before the worker deletes or reuses the Action sandbox. This includes descendants whose intermediate parent has exited, whose session or process group has changed, and which ignore an initial graceful-termination signal. This applies independently to both Function Action children.
- Containment is scoped to one Action child. Concurrent Actions and unrelated host processes must not be signalled because of PID reuse, name matching, a shared process group, or ancestry that has already disappeared.
- Losing a worker must not abandon recursive cleanup. Containment ownership must therefore be recoverable independently of that worker and of the direct child's original parent. A worker without functioning containment cannot claim support for contained process execution, and there is no silent process-group-only fallback.
- Timeout and cancellation remain Action failures with their existing result codes. They must not wait indefinitely for stdout/stderr EOF from a descendant retained pipe. Containment completion and output-drain completion are separate observations.
- These guarantees describe containment of processes created by the Action. They do not by themselves protect against a cooperating process outside the Action with equivalent host-user privileges.

See [design: macOS per-Action containment](../../design/execution/macos-containment.md) for one execution mechanism and its compatibility boundary.

## Canonical repository-relative paths

The repository-visible part of an Action sandbox is a sparse virtual repository tree. It contains exactly the Action's explicitly declared input Artifacts, at the canonical paths below, together with its declared output locations. Repository files that are not inputs, including undeclared siblings of an input, are not available to the Action. The paths affect command arguments and tool lookup, and also enter the [Action key](../caching/action-cache-identity.md) through the digest of the input root.

- **Source Artifacts** appear at their repository-relative paths.
- **Generated Artifacts**, including alias Artifacts, appear at `<declaring package>/<declared output path>`. The declaring target is the target that owns that output, not a package named by a consumer.
- An **ArtifactTree** appears at its tree root, with its contents beneath that root.
- Directories needed to reach those paths are not a copy of the repository directory hierarchy: they expose no undeclared entries. Ordinary source and generated files may consequently share a directory, subject to [graph validation](../planning/graph-validation.md); there is no separate source and generated-file namespace.
- The sandbox path does not include the configuration, because one build uses a single configuration. Where outputs that are retrieved to the user's machine (materialized) are placed is decided in the design of the [build results](build-results.md).

An output path is relative to its declaring package. It must remain within that package, including targets constructed by caller-invoked rule-library functions, and must not enter a nested package. A target may therefore create output directories below existing real directories in its package, but cannot output through `..`, an absolute path, or a path that escapes into its parent or a nested package. [Output identity and collision rules](../planning/graph-validation.md#output-identity-and-path-validation) apply equally to files, directories, and alias Artifacts.

Every path in an Action is canonical; an Action declaration does not assign arbitrary sandbox paths to its inputs. In the exceptional case where a different repository-relative path is needed, the graph declares a pure **alias Artifact**. An alias binds an existing Artifact to a new generated path owned by the alias's declaring target and preserves the Artifact's file or tree form and exact resolved content. Its consumers depend on and input the alias as an ordinary Artifact. It retains the dependency on the original Artifact, introduces no executable copy step, and does not change or remove the original Artifact's own path. Alias paths have the same package ownership, uniqueness, folding, and dependency validation as other generated paths.

### ArtifactTree input separation

Initially, an ArtifactTree cannot be overlaid with other Action paths. Its input root must not equal, or be an ancestor or descendant of, any other declared input path or any output declared by that Action. This restriction applies independently to every tree input, including another occurrence of the same ArtifactTree. It prevents tree-on-tree, tree-on-file, and file-on-tree overlays and prevents an Action from writing inside one of its input trees.

Canonical path, ownership, and input tree-root separation are declared properties and are graph-validation errors. Content-dependent input failures, such as a missing tree subpath or a case/Unicode folding collision within resolved tree content, are reported before the Action starts, and the Action is not executed.

## Input protection and writable locations

Action inputs are treated as **read-only**. Even if an Action modifies its inputs, it must not affect the CAS, the inputs of other Actions, or the Action Cache.

- An Action may write only to its own temporary area and to the declared output paths.
- For a tool that tries to write intermediate files next to the input sources (for example, generating `.pyc`), the rule configures it so that it can write to the temporary area or to a declared output. Writes to the input location either fail or are isolated so that they affect nothing else.
- Reducing copies by sharing a disk on the same host ([local execution](local-execution.md)) must not weaken this protection either.
- The temporary area is independent for each Action and is discarded after the Action ends. The contents of the temporary area do not become outputs.

The means of realization (read-only mounts, copy-on-write, etc.) are decided in the [design](../../design/execution/action-spec.md).

## Output verification

After an Action runs, the worker collects the declared outputs and reflects them in the ActionResult. This is handled the same way as in Bazel.

- **When a declared output is missing**: the Action is a failure even if the exit status is 0. The failure is [not cached](../caching/action-cache-identity.md). The report includes the paths of the missing outputs.
- **When an undeclared output is produced**: it is not collected. It is not included in the ActionResult and is discarded together with the temporary area for execution. It does not become an input of subsequent Actions, and it is not an error.
- When a declared output is an ArtifactTree, all files created beneath it are the output.

Among the attributes of output files (execute permission, symlinks, mtime, etc.), which are included in the digest and how they are normalized is decided in the [design](../../design/execution/action-spec.md). That worker-specific paths and timestamps do not leak into the output digest is a subject of verification for [hermeticity](../hermeticity/input-isolation.md).

## Early output publication

An Action declaration may identify a subset of its declared regular-file outputs as eligible for **early publication**. By default no output is eligible. An ArtifactTree, Function Action output, and output of a built-in fetch is published only with its final result. Early eligibility is part of the [Action key](../caching/action-cache-identity.md#early-outputs).

Publication is optional: an eligible output that is not published early is collected on final success as usual. Early publication is permitted only after the complete output is finished and its exact immutable digest and full representation are retrievable from the CAS by dependent workers. File existence, observed size stability, or stdout text is not by itself proof of readiness.

Once an early event has been accepted, its `(declared output path, digest)` binding cannot be replaced. The producer must leave the published output unchanged through final collection. Final collection must include all declared outputs and recalculate every early output's digest. Missing early output content, changed executable mode, changed bytes, or any other different final digest makes the Action unsuccessful rather than creating a second version. Duplicate publication, including a repeated request for the same path, and publication outside the declared eligible set are invalid.

An early event makes only that Artifact ready for actual dependent Action inputs. It is not an `ActionResult`, final target success, or a partial Action Cache entry. It neither publishes the remaining outputs nor implies that the producing Action will succeed. If the producer instead exits nonzero, times out, is cancelled, loses another required output, or fails final reconciliation, the producer has no successful cacheable result. Dependents continue to use the original immutable input snapshot and follow the late-failure behavior in [build results](build-results.md#results-before-final-action-success) and [scheduling](scheduling.md#abnormal-cases).

See [design: early outputs](../../design/execution/early-outputs.md) for execution forms and decisions about publication transport.

## Scope where REAPI is not required

REAPI compatibility is not required. A custom protocol that uses Unison's value / definition transport is the first candidate, and the design keeps open the option of adding a REAPI adapter later from a common Action IR if needed.

On the other hand, the following Action semantics are needed even without REAPI.

- Action identity and cache decisions
- Preparing the input CAS and collecting outputs
- retry, lease, cancellation, timeout
- Worker resources and the sandbox
- Result consistency and handling of abnormal cases

Listing these as required items is separate from deciding individual retry conditions or the point at which results become visible. Undecided abnormal cases remain in [scheduling](scheduling.md).

## Unverified assumptions and open questions

- Whether the Action Cache, input trees, and output collection can be operated consistently with this protocol will be confirmed in a PoC.
- Worker crash, missing object, deserialize failure, retry, and cancellation are subjects of verification, but detailed handling conventions are not fixed at this time.
- Whether existing Unison libraries such as `Remote` can be used as they are, or a thin implementation for the custom broker is needed, is undecided.
