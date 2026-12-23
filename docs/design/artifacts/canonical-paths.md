# Canonical Artifact paths and pure graph aliases

Corresponding specs: [canonical repository-relative paths](../../spec/execution/action-semantics.md#canonical-repository-relative-paths),
[ArtifactTree](../../spec/artifacts/artifact-tree.md),
[output identity and path validation](../../spec/planning/graph-validation.md#output-identity-and-path-validation),
[graph freezing](../../spec/planning/graph-freezing.md),
[dynamic graph expansion](../../spec/planning/dynamic-graph.md),
[Action Cache identity](../../spec/caching/action-cache-identity.md),
[caller-owned targets and external Artifacts](../../spec/language-rules/spec.md#caller-owned-targets-and-external-artifacts), and
[build results](../../spec/execution/build-results.md).

Requirements satisfied: represent one sparse repository tree in the planning IR, resolved Action,
worker, and user-facing result path; rebind an Artifact without a copy Action; and keep validation
package-local while the graph is evaluated and extended lazily.

## Path domains and API ownership

The implementation uses three lexical path domains. `RepositoryPath`, `PackagePath`, and `TreePath`
below are documentation names for validated `Text` values, not new one-field `structural type`s:
structurally identical wrappers would be the same Unison type. Smart constructors and accessors in
the planning API enforce validation.

| Domain | Meaning | Owner |
| --- | --- | --- |
| `PackagePath` | A non-empty relative path declared by a target | The rule or adapter constructing that target |
| `RepositoryPath` | A normalized path relative to the single user repository root | Sources use the frontend's repository snapshot; generated paths are derived by the engine |
| `TreePath` | A non-empty path relative to an explicitly referenced tree root | The rule or adapter constructing a subpath reference |

`TargetSpec.label` supplies the declaring package. An Action does not receive a package argument and
cannot select a generated-output prefix. For a label `//a/b:t`, declaration `out/lib`, and subpath
`include/x.h`:

```text
package of //a/b:t                         = a/b
canonical(OutputRef //a/b:t "out/lib")    = a/b/out/lib
canonical(SubpathRef previous "include/x.h" FileSubpath)
                                           = a/b/out/lib/include/x.h
canonical(OutputRef //:t "out")           = out
```

There is no configuration or target-name component in a canonical Artifact path. A command uses the
same repository-relative spelling beneath its sandbox repository root. A declared `cwd`, when that
field is added to the common record, is also relative to that root rather than a worker-specific
absolute path.

The public construction API is explicit about which domain it accepts:

```text
Target.sourceRepo   : RepositoryPath -> ArtifactRef              -- core/low-level adapter form
Target.output       : Target p -> PackagePath -> ArtifactRef
Target.fileSubpath  : ArtifactRef -> TreePath -> ArtifactRef
Target.treeSubpath  : ArtifactRef -> TreePath -> ArtifactRef
Target.new          : Label -> [Label] -> ActionSpec
                       -> [PackagePath] -> Optional TestInfo -> p -> Target p
Target.alias        : Label -> ArtifactRef -> p -> Target p
Target.aliasAs      : Label -> PackagePath -> ArtifactRef -> p -> Target p
```

`Target.alias label original p` is the common case: `label`'s target name is the alias's one
package-relative output path. `aliasAs` permits a path with directories and is the primitive; the
rule still supplies only caller-owned target information. Both return a typed `Target p` whose
provider is the explicitly supplied `p`; an alias does not implicitly recompute or forward a
Provider. `Target.output` works uniformly for Action and alias targets. The package-aware DSL
`src : Pkg -> PackagePath -> ArtifactRef` explicitly prefixes its `Pkg` before calling `sourceRepo`;
there is no implicit caller context in an ordinary Unison function. Share-installed rules likewise
take the caller's package/label as arguments exactly as ordinary rules do; their installation
namespace never enters a path or label.

The engine-facing `ArtifactRef` becomes:

```text
ArtifactForm = RegularFile | Tree

OutputDecl
  path : PackagePath
  form : ArtifactForm

ArtifactRef
  = SourceRef RepositoryPath
  | OutputRef Label PackagePath
  | SubpathRef ArtifactRef TreePath SubpathKind

SubpathKind = FileSubpath | DirectorySubpath
```

`OutputRef.path` must name a complete declared Action output or alias output. Tree descendants are
no longer encoded by extending its text with `/...`; `SubpathRef` makes that operation, its intended
root form, and its tree base visible to validation, readiness, and key construction. `FileSubpath`
produces `RegularFile`; `DirectorySubpath` produces `Tree`. The base must statically denote a tree:
a source directory known to the snapshot, a generated `Tree` declaration, a tree alias, or another
`DirectorySubpath`. Resolution verifies the actual base and selected kinds before admitting the
Action, but a wrong or missing object does not change the frozen intended form.

`Target.fileSubpath` and `Target.treeSubpath` construct the corresponding kinds explicitly. A
shortcut named `subpath`, if retained, must take `SubpathKind`; it must not infer the kind from a
runtime digest. Ordinary Action output declarations carry `OutputDecl.form`, and collection fails if
the actual filesystem object has a different form. Function and built-in fetch declarations produce
only `RegularFile` outputs. An alias derives its frozen form from its original, recursively through
aliases and subpaths, without executing or fetching the Artifact.

## Target and Action records

The migrated records have the following logical fields; their concrete constructors may retain
separate compatibility constructors during the migration described below.

```text
TargetSpec
  label               : Label
  explicitFinalDeps   : [Label]
  production          : TargetProduction
  defaultOutputs      : [PackagePath]
  test                : Optional TestInfo

TargetProduction
  = ActionProduction ActionSpec                 -- zero or more declared ordinary outputs
  | AliasProduction PackagePath ArtifactRef     -- exactly one alias output, no Action

ActionSpec
  argv / FunctionAction declaration
  inputs              : [ArtifactRef]
  outputs             : [OutputDecl]            -- relative to TargetSpec.label's package
  earlyOutputs        : [PackagePath]           -- subset of RegularFile declarations only
  environment / cwd
  platform / network / timeout / execution policy

ResolvedAction
  argv / resolved FunctionAction identity
  inputs              : Map RepositoryPath ResolvedArtifact
  outputs             : [ResolvedOutput]
  earlyOutputs        : [RepositoryPath]
  declaringPackage    : Text                     -- validated package prefix; "" at repository root
  inputRoot           : Digest
  environment / cwd / platform / network / timeout / execution policy

ResolvedOutput
  path                : RepositoryPath
  form                : ArtifactForm

ResolvedArtifact
  digest              : Digest
  form                : ArtifactForm

ActionResult
  exitStatus
  outputs             : Map RepositoryPath ResolvedArtifact
  stdout / stderr / execution metadata
```

These are separate plan-time and resolved types, not different states of one value. A plan-time
value contains no content digest. `ResolvedAction` is the data-only Action object sent to a worker;
`ActionResult.outputs` and `defaultOutputs` retain paths so content digests alone are never treated
as Artifact identities. Function Actions use the same fields even though their erased argv and
closure transport differ. `resolveAction declaringLabel spec upstream` supplies the declaring owner
for package qualification of both ordinary and test Actions; it is not inferred from an input or
stored redundantly in the declaration. An alias target has no test Action in the first API; a rule
that needs a test declares a separate ordinary test target consuming the alias.

`defaultOutputs` names declarations owned by that target, not arbitrary repository paths. For an
ordinary target it is a subset of `ActionSpec.outputs`; for an alias it is exactly the alias path.
The current helpers continue to default an ordinary target's outputs to all its declared outputs and
an alias's default output to its single binding.

Input-derived dependencies and explicit final barriers remain distinguishable. Walking every
`ArtifactRef`, including the original of an `AliasProduction`, produces the original-producer edges;
`explicitFinalDeps` adds only final-success barriers. A Provider reference alone still adds no edge.
Dependency edges are unique, but Artifact **occurrences are preserved through tree-separation
validation**. `AliasProduction.original` is walked recursively just like an Action input. Two
occurrences of the same tree must still be rejected because the no-overlay rule explicitly covers
that case; only identical regular-file occurrences may subsequently coalesce into one input-map
entry. No occurrence may be deduplicated early enough to evade a tree or folded-path check. When
any distinct surviving references produce one canonical map key, resolution accepts the merge only
if their form and digest are identical; otherwise it fails before constructing the map.

## Resolution and Action identity

Resolution is a two-stage lookup over the frozen graph:

1. Resolve each `OutputRef` to its declaring target's production and package-qualify its declared
   path. For an `AliasProduction`, resolve the original recursively, but retain the alias's own
   canonical path. A `SubpathRef` appends its `TreePath` to the canonical base path and resolves only
   the selected content.
2. Wait for the required source snapshot or original output cell, obtain its exact immutable file or
   tree digest, and associate that digest with the canonical path computed in step 1.

For a file subpath, `ResolvedArtifact` is a regular file with the selected file digest. For a
directory subpath it is a tree containing only that directory's descendants, rooted at the combined
canonical path. It never contains unrelated members of the whole tree and never uses the whole
tree's digest. An alias to either result has exactly the same `ResolvedArtifact` at the alias path.
A root source symlink follows the source-snapshot rules only when its destination stays within the
repository. The declared source retains its canonical lexical path while resolving to the regular
file or tree content at that destination. Content-addressed path/manifest checks prevent a link
from silently escaping the selected tree. A generated output root and a selected tree-subpath root
may not be symlinks; aliases preserve the resolved original form and content and introduce no
additional filesystem link behavior. A symlink that escapes the repository, a dangling link, or a
selected/output link forbidden by those rules fails before Action submission and is not cached.
Missing subpaths and a tree input that would violate Action-local tree separation likewise fail
before submission.

The logical input root is a versioned sequence of `(RepositoryPath, form, digest)` sorted by raw
UTF-8 path bytes after folded-path uniqueness checks. Its digest commits to the complete sequence
with domain separation from file and tree manifests. The Action object carries both this digest and
the entries needed to retrieve the objects; the entries are not regenerated by examining a worker
filesystem. The Action key includes the input-root digest (equivalently, exactly the same canonical
sequence), fully package-qualified sorted `ResolvedOutput` paths **and forms**, canonical early
eligibility, and the existing command, environment, platform, executor, protocol, and policy fields.
Output form commits to the collection/result semantics. Timeout remains excluded.

Consequently, the same bytes at different canonical paths have different input roots. An alias
changes a consumer's path identity but not its resolved content digest. Changing an unrelated member
of a tree does not change a file or directory-subpath consumer's key. Generated outputs cannot share
an Action identity merely because their target-local declarations have the same spelling in
different packages. For an alias, only the consumer-visible alias path and exact selected/original
content enter its resolved input; the original producer label and original Artifact path are not
additional key material.

Alias bindings have no `ResolvedAction`, Action key, worker request, `ActionResult`, Action Cache
entry, log, or progress line implying execution. CAS content remains shared. An Action Cache hit for
an alias consumer needs only the consumer's declared outputs, not the original output as an
additional output of the alias.

## Alias scheduling, freezing, and expansion

Each output cell exposes Artifact readiness separately from final target success. An alias output
cell is a forwarding view of the original Artifact cell, including a regular file made ready by
early publication. No worker slot is acquired. The alias target's final outcome nevertheless waits
for final success of the original producing target and its explicit final dependencies. A consumer
using an early original through an alias follows the normal late-failure rule: its resolved Action
and valid cache entry are not rewritten, but target success, tests, materialization, and build
success remain gated on the original producer.

Final-only operations—dynamic expansion, Provider values obtained from generated content, and final
progress/reporting—wait for the original final result even if its forwarded digest is already ready.
Alias chains forward one immutable cell while retaining the transitive original-producer final
barriers; cycle validation rejects a chain that refers to itself or a graph cycle.

Freezing an alias freezes its declaring target and label, original `ArtifactRef`, package-relative
path, derived canonical path, and both readiness and final-success relationships. The original and
alias coexist at their own paths; neither declaration changes the other. Dynamic additions use the
same `TargetProduction` value. Before an added target becomes visible to execution, the engine
validates its labels, dependencies, cycles, canonical paths, and tree separation against both the
addition and the already-frozen package-local index. An expansion cannot replace an existing alias
or its path, and an early output cannot trigger the expansion.

## Package-local validation without eager whole-graph evaluation

The planner holds a `PackagePathIndex` for each package that has any evaluated declaration. It is a
folded-path trie containing frozen Action and alias output roots plus lazily inspected source-snapshot
nodes, implicit parents, and package boundaries. It is not a preloaded copy of every repository path
or a repository-wide target registry, and it does not force unrelated `BUILD.u` files or expansions.

Validation is incremental and atomic per discovery or expansion batch:

1. Validate label/package ownership, path syntax, confinement below the declaring package, exclusion
   of nested package directories, default-output declaration subsets, regular-file-only early
   eligibility, and static subpath-kind/base compatibility using the repository snapshot and frozen
   `OutputDecl`/alias forms.
2. For each output root, inspect the corresponding source path with `lstat`-style queries so a
   symlink, including a dangling symlink, counts as an existing path. Reject equality with every
   existing real file **or directory**, and reject traversal through a real file. An existing real
   directory may be a strict parent of a new output root. Undeclared source paths are included in
   these checks.
3. Compare the complete batch and frozen index under case/Unicode folding. Reject equal or
   ancestor/descendant output roots, including two aliases or an alias and an ordinary output.
   Folded trie nodes also reject ambiguous directory spellings such as `Src/a` and `src/b`; using
   the exact spelling of an existing real parent directory is permitted.
4. For each Action, derive every input canonical path and its static `ArtifactForm`. Verify
   reference/dependency validity and reject every equality or ancestry overlap between a declared
   tree input root (source directory, generated tree, tree alias, or `DirectorySubpath`) and any
   other input occurrence or own output. This includes repeated occurrences of the same tree and
   aliases of trees, so duplicate references are not normalized away before this pass. Actual
   missing/wrong-kind subpath content still fails resolution before submission.
5. Commit all declarations together only if all checks pass. Failed additions leave the frozen graph
   and index unchanged.

Only packages touched by the frozen closure need this index. Package confinement makes an output in
an unevaluated package irrelevant to those checks, while direct source-snapshot/package-boundary
lookups catch real paths and nested packages without evaluating their targets. The source lookups
used by validation—including existing entries, missing roots, ancestor listings, symlinks, and
package-boundary markers—enter the same snapshot/read-set accounting as other observed source state,
so a change invalidates the validation result instead of leaving it frozen unnoticed. A
whole-repository `query validate` explicitly evaluates the whole scope and therefore builds all
package indices; normal lazy builds do not.

The initial [resident engine design](../planning/resident-engine.md#immutable-per-session-views) rebuilds
these graph and package indices per session. It does not infer reusable graph validation from target
instantiation read sets: a separately specified identity would have to include the exact declaration scope
and every source/output, listing, ancestry, nested-package and folded-path observation. `cantor-bi7e` is
an independent optional follow-up for that possible extension, not a blocker for the fresh-per-session
resident implementation.

## Sparse worker realization

Every backend consumes the same `ResolvedAction.inputs` and canonical outputs. The worker creates an
attempt directory with separate areas:

```text
<attempt>/repository/       sparse virtual repository; command cwd is here unless cwd is declared
<attempt>/private/tmp/      Action temporary storage, not addressable as repository content
<attempt>/private/home/
<attempt>/private/early/    early-publication control/snapshot data
<attempt>/private/function/ Function closure store and child protocol streams
```

On macOS and native Linux, clone or copy each required CAS object to its canonical path below
`repository`; tree manifests create only their manifest entries. Parent directories are synthesized
from canonical prefixes and do not expose undeclared siblings. Inputs are made read-only or
protected by the existing platform sandbox, while output parents and the private area are writable.
Collection reads only the package-qualified declared output paths, checks each actual object against
its `OutputDecl.form`, and records those same paths and forms in `ActionResult`; the private area is
never collected. Early-publication requests contain a canonical output path resolved against
`repository/`; moving their control files to `private/early` does not make them relative to the
attempt root. Worker-side decoding revalidates traversal, folded collisions, forms, early subsets,
and output declarations. Aliases require no realization branch because they have already become
ordinary path/digest entries in the consumer's resolved map.

The Linux/container flow stages the sparse tree before entering bubblewrap and then read-only binds
the protected inputs at `/sandbox/<RepositoryPath>` (or binds a staged tree with equivalent
per-input protection), with `/sandbox` as the repository root. Private paths use a fixed location
outside that root. The macOS host container, Linux container worker, and external remote worker all
run this same worker logic: the container image and OS base directories stay in the base environment,
not in `ResolvedAction.inputs`, and no host repository or per-client source directory is mounted to
provide sources. Remote workers fetch only the listed CAS objects through their configured store;
the broker continues to transport an opaque Action object reference.

Function ABI maps retain canonical repository-relative keys. The parent builds the private byte map
from the same resolved entries, for regular-file inputs only, and maps returned package-relative
keys onto canonical outputs using the resolved `declaringPackage` (including the explicit empty
prefix for a root-package target) before writing. It does not try to recover a package by splitting
canonical output strings. Functions never choose input names or emit paths in
another package. This changes the observable input-map ABI, so the Function contract and runtime
identity advance together to `byte-file-map-v2` / `cantor-fn-runtime-v2`; a v1 function declaration
or worker cannot be silently reused. Moving the closure store, input stream, executable, and result
stream to `private/function` preserves the sealed-store and credential boundaries and keeps
protocol-only paths out of canonical Artifact identity. Isolated children, credentials, deadlines,
memory limits, and process containment retain their existing design.

This design fixes path and object flow, not the lowest-level write-protection optimization.
Read-only bind mounts, sandbox-profile denial, copy-on-write clones, and verified copies remain
interchangeable after platform tests. A backend may also cache verified CAS staging data, but only
if it creates an isolated sparse view per Action and proves that undeclared source entries cannot
leak through shared parent directories. These choices require no IR or Action-key changes.

## Results and migration sequencing

Default-output materialization keeps the existing user-visible destination:

```text
cantor-out/<package>/<target>/<declared output path>
```

An ordinary result uses the canonical path to select its digest from `ActionResult`, then writes to
that target-owned destination. An alias result follows the stored original `ArtifactRef`, obtains
exactly the same file or tree content, and materializes it under the alias target's destination;
there is still no copy Action or Action Cache entry. Only requested default outputs are fetched.
Logs retain their existing per-target paths, and aliases have no Action log.

A directly executable application uses these same declarations rather than adding dependency paths to its default
outputs. Its packaging Action incorporates dependency/environment content into target-owned output roots; the chosen
Python layout is a disjoint executable RegularFile and sibling runtime ArtifactTree beneath the user destination.
The entry-point role remains typed Provider information, not common-IR metadata. Local/remote/digest-only result UX
and the relocation contract are detailed in [direct execution](../execution/direct-execution.md#dependency-provided-runtime-files-and-canonical-paths).

Implementation is split so planning semantics can be tested independently of filesystem backends:

1. **IR and validation (`cantor-nclv`)**: add the three path domains, `OutputDecl`, typed
   `SubpathRef`, package-relative Action outputs, canonical resolved inputs/results,
   `TargetProduction`, alias constructors, package indices, and alias
   readiness/final-result/materialization behavior. Include output/subpath forms in frozen graph
   validation and Action-key encodings. Migrate both common and test Action resolution. Version
   persisted plans, discovery/instantiation/bundle records, Action objects/results, early events,
   Function ABI, and Action-key encodings together; reject old records explicitly rather than
   interpreting a former sandbox name as a canonical path.
2. **API migration (same stage)**: change Unison helpers to `[ArtifactRef]` inputs and derive command
   paths from references; replace `reads name ref` with `reads ref` (keeping the existing `needs target
   path` convenience); add `outFile`/`outTree`, `alias`, `fileSubpath`, and `treeSubpath` helpers. Change external
   `cantor.command` JSON inputs from
   `{"as": ..., ...}` to source/target/subpath objects without `as`. Reject legacy versions with a
   migration diagnostic and invalidate their plan/discovery cache entries rather than executing
   consumer-selected remaps. Update built-in fetch, toolchain, Function, expansion, tests, and user
   guides in the same migration.
3. **Sparse workers (`cantor-p583`)**: switch local macOS, bubblewrap, Linux-container, and remote
   workers to the resolved canonical input map and private attempt layout; verify isolation,
   output collection, Function staging, cache cross-package identity, tree disjointness, and
   user-facing alias materialization. The old `(sandbox path, ArtifactRef)` transport and per-input
   remap behavior is then deleted.

At each step, old cache entries are incompatible by protocol/key version and are not silently
reused. The unresolved write-protection and staging-cache optimizations above are deliberately
last: correctness tests must first prove identical sparse behavior with the simple clone/copy
implementation.
