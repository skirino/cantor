# Structure of ActionSpec / ActionResult

Corresponding spec: [Action semantics and the boundary with REAPI](../../spec/execution/action-semantics.md)

Requirement satisfied: for external execution and the Action Cache, have a common Action representation for local / remote.

```text
ActionSpec
  command argv
  input Artifact references
  package-relative output declarations (path and RegularFile / Tree form)
  environment / cwd
  platform / worker requirements
  network access policy
  timeout
  executor / tool identity
  execution / cache policy

ResolvedAction / Action object
  input-root digest and canonical path / resolved-content entries
  canonical package-qualified output paths

ActionResult
  exit status
  canonical output paths and digests
  stdout / stderr reference
  execution metadata
```

## Type boundaries and canonical paths (decided)

The plan-time `ActionSpec` and execution-time `ResolvedAction` are separate types. The former holds
Artifact references and package-relative output declarations; the latter is the data-only Action
object with canonical repository-relative paths, immutable input digests, and the input-root digest.
The stable Action-key encoding commits to the resolved semantic fields, independently of Unison
object transport. [Canonical Artifact paths and pure graph aliases](../artifacts/canonical-paths.md)
defines the field ownership, pure alias `TargetProduction`, key material, validation, worker flow,
result paths, and migration.

## Output attributes and digest (decided)

The attributes included in the digest and their normalization are as follows.

| Attribute | In the digest | Handling |
| --- | --- | --- |
| Content | Included | |
| Executable bit (owner's x) | Included | See "Executable bit of files" below |
| Symlink (inside a tree) | Included | See "ArtifactTree" below. Only relative paths that stay inside the tree. |
| mtime, atime, owner, group | Not included | On restore, they become the restore time. |
| Mode other than the executable bit | Not included | On restore, we want files to be equivalent to `0644`/`0755` (independent of umask) (currently only the executable bit is set). |
| Empty directories, directory mode | Not included | Empty directories disappear. |
| The declared output itself is a symlink | Error | It is rejected, rather than followed to collect its content. |

The spec only states, in [Output verification](../../spec/execution/action-semantics.md), that a missing declared output is a failure and that undeclared outputs are not collected.

## File, tree, and subpath identity (decided)

`OutputRef label path` names exactly one declared Action output or pure alias output. Each ordinary
output is an `OutputDecl path form` with `RegularFile` or `Tree`; actual collection fails on a form
mismatch. A reference to `lib/a.txt` inside tree output `out` is
`SubpathRef (OutputRef l "out") "lib/a.txt" FileSubpath`, not an `OutputRef` with an extended
string. `DirectorySubpath` declares a tree root statically. Sources, generated files, trees, aliases,
and subpaths all resolve to a canonical repository path plus an exact file/tree digest; only the
selected subpath digest enters a consumer's input root. The base and intended subpath form are
validated at graph freezing from `OutputDecl` and alias forms; a missing/wrong actual object still
fails before submission. See [path domains and resolution](../artifacts/canonical-paths.md).

- Extraction uses the selected base manifest (`cantor.internal.tree.subpath`, `packages/cantor-internal/52_tree.u`). A file part
  includes its executable bit; a directory part is a tree consisting only of descendants of that
  directory. A tree alias retains the original root digest.
- The execution-time dependency remains on the producer of the whole base tree. An alias additionally
  retains its original producer dependency and forwards output-cell readiness without an Action.
- A missing part fails before Action submission and is not cached. A root `SourceRef` symlink follows the source-file/directory rules above and must remain inside the repository; a symlink selected as a tree subpath is rejected rather than silently escaping the selected content.
  A symlink under the part must remain within that part. Declared `DirectorySubpath` roots participate
  in graph-time tree-input separation; actual wrong-kind content receives the corresponding resolution error.

Every Action command sees sources at their repository-relative paths and generated Artifacts at
`<declaring package>/<declared path>` beneath the sandbox repository root. There is no `bazel-out`-like
namespace and no caller-selected input mapping. [Worker realization](../artifacts/canonical-paths.md#sparse-worker-realization)
creates only those entries and synthesizes parent directories without exposing undeclared siblings.
Toolchain relocation to these paths is discussed in [Obtaining toolchains](../hermeticity/toolchain.md).

## Realizing input protection

[Input protection](../../spec/execution/action-semantics.md#input-protection-and-writable-locations) is realized by the sandbox, which forbids writes to input paths, over inputs that are copied or cloned from the CAS into the sandbox. See [sandbox](../hermeticity/sandbox.md).

## Pinned environment variables

The variables that [the environment an Action sees](../../spec/hermeticity/input-isolation.md#the-environment-an-action-sees) pins are `TMPDIR`, `HOME` and `PWD` (the working directory); their values per platform are in [sandbox](../hermeticity/sandbox.md). `PATH` is not set.

## Case and Unicode of paths

Implementation: `packages/cantor-internal/21_pathrules.u`. Realisation of the [rules for paths and labels](../../spec/artifacts/paths.md):

- **Fold**: a path is compared by its *folded* form: every code point is decomposed canonically (NFD), then the text is lower-cased. The decomposition table (862 entries: Latin, Greek, Cyrillic, Latin Extended Additional, Greek Extended, Hiragana, Katakana) is generated from the Unicode database with Python's `unicodedata` and embedded as one text; Hangul syllables are decomposed by the algorithm. Other scripts compare as they are, and the order of several combining marks is not normalised (documented limits; extend the table when a case needs it).
- **Collision**: two different spellings with the same fold. Every directory prefix counts too (`Src/a.c` and `src/b.c` name the directory in two spellings). The same path twice is not a collision. The error is a user error that names both paths.
- **Where it is checked**: package-local generated/alias output declarations against the source snapshot and the frozen declaration trie (`packages/cantor-internal/80_engine.u`); canonical inputs and known tree roots again when an Action is resolved (`cantor.internal.engine.resolveRecording`); resolved entries in the worker (`cantor.internal.worker.materialize`); files of a directory stored as a tree (`cantor.internal.tree.put`); and listings returned by `cantor.Build.listDir`. Dynamic additions validate against both their batch and the frozen package index before commit.
- **Round trip**: nothing normalises a name: the bytes that the file system returns are stored in the manifests and written back as they are. On APFS the names are preserved as created, so NFC and NFD names survive (`test/e2e/hello-paths`: composed `é`, decomposed `ï` and `が`, an emoji, through a tree output and an input tree). Older HFS+ volumes, which store names decomposed, are not handled specially.
- **Tree overlays**: the initial model rejects every equality/ancestry overlap between an input tree root and another input occurrence or own output, rather than merging separate trees and then trying to diagnose collisions. The static form comes from source-snapshot inspection, `OutputDecl`, alias forwarding, and `DirectorySubpath`; repeated occurrences of one tree are retained for this check rather than deduplicated away. Case/folding conflicts wholly inside each resolved tree are still checked before placement; a filesystem that changes names independently remains outside the model.


## Implementation in the first vertical slice (`packages/cantor-types/00_types.u`, `packages/cantor-internal/10_types.u`, `packages/cantor-internal/30_actionkey.u`)

The first vertical slice adopted the following shapes. They are provisional (not final).

- Types that cross process or storage boundaries (`Digest`, `ActionSpec`, `ResolvedAction`, `ActionResult`, etc.) are `structural type`s. The hash is determined by structure alone, and they can be decoded with the same declaration in a different codebase (investigation: [Unison capabilities](../../development/spikes/unison-capabilities.md)). Types used only inside one process (`Label`, `Store`, etc.) are `unique type`s.
- **Caution**: a `structural type` with the same structure is **the same type even if the names differ** (the same hash). For example, all types that merely wrap one `Text` are the same type. If a type that should be distinguished is made `structural`, a mix-up of types cannot be detected, and UCM cannot tell the two apart either. In fact, `Label` and `Store` became the same type, and UCM rewrote and deleted the loaded `packages/cantor-internal/80_engine.u`.
- `ActionSpec` has argv, `[ArtifactRef]` inputs, package-relative `OutputDecl` paths/forms, environment variables, platform, network, and timeout. An input reference is a source path, an exact declared output or alias of a label, or an explicit file/directory tree subpath; no input includes a sandbox destination. `TargetSpec.production` distinguishes an ordinary Action from a pure alias. The platform text remains a selector: `host` selects the build-tool host and is used for build-time tools; every other value selects the configuration's target, which preserves the existing `cantor.platform` spelling in rules. Validation of a public attribute belongs to its rule or adapter (the command helpers and external JSON accept `host` and `target`).
- During resolution (`packages/cantor-internal/80_engine.u`), a host selector becomes the detected host platform plus its base-environment identifier; a target Action gets those of the configuration. The full identifier is carried in `ResolvedAction`. `cantor.internal.broker.Client.run` dispatches from that field rather than from a build-wide argument, so Actions with different platforms can share one client and dependency graph. The full identifier also enters the Action key.
- A local Linux-container build starts a host worker group in addition to its target container workers (`packages/cantor-internal/99_cli.u`). An external broker needs the corresponding host and target workers registered by its operator.
- `ResolvedAction` (the Action object) resolves inputs to `(canonical repository path, file/tree digest)` entries, qualifies declarations to canonical output paths, and has the Action protocol version. Subpaths and aliases preserve the exact selected/original content digest, with the alias or subpath canonical path retained separately.
- **Timeout** (default 600 s in the command helpers, Function Actions and external discovery answers): the worker takes one monotonic deadline, counted from receiving the job (`cantor.internal.worker.executeSince`). Child processes (commands, Function stages, the built-in fetch) are run with that deadline and are contained and torn down when it passes (exit 124). Stages that run in the worker (obtaining the inputs, collecting outputs and storing them) run in a thread that is given up on and killed at the deadline (`cantor.internal.proc.within`). Two limits are not the Action's deadline: the Action object, which holds the timeout, is obtained within a fixed 60 s; and an attempt that has already failed may take 10 s past the deadline to store its stdout and stderr (kept only locally if that fails). The time spent on the Action object counts against the deadline.
- The Action key is the SHA-256 of stable semantic `ResolvedAction` material excluding the timeout, arranged in canonical length-prefixed fields in a fixed order. Inputs are sorted by canonical repository path, output paths/forms and early eligibility are package-qualified and sorted, and environment variables are sorted by name. A nat is an 8-byte big-endian. Alias bindings themselves have no Action key or cache entry.
- `TargetSpec` has a label, final dependency labels, a `TargetProduction`, and default output declaration paths. `ActionProduction` has one Action; `AliasProduction` has one original Artifact and one package-owned alias path, and no executable Action.

## Executable bit of files (implementation)

Of the file attributes, the **executable bit (owner's x)** is included in the digest. Timestamps and other modes are not (table above).

- The **file digest** is the content digest (32 bytes) with a 1-byte marker added only when the executable bit is set. The CAS is keyed by content only (the same content is one blob regardless of mode). The mode is carried with the digest (inputs, outputs, Action key). Therefore, changing the mode changes the key of the Actions that take that file as an input.
- When placing inputs, the worker grants execute permission if the digest has the executable bit. When collecting outputs, it looks at the actual executable bit of the file and adds the marker.
- Source files also have their actual executable bit examined. The executable bit is also restored for outputs extracted to the user's side (`cantor-out/`).
- `cantor.internal.Digest.executable`, `isExecutable`, and `content` are the operations (`packages/cantor-internal/20_digest.u`).

## Implementation of ArtifactTree (directory)

This is provisional (not final). Implementation: `packages/cantor-internal/52_tree.u`, `packages/cantor-internal/54_acache.u`.

- **Output**: `OutputDecl.form` determines collection. A `RegularFile` declaration must have a regular file at the declared path and is collected as before; a `Tree` declaration must have a directory and is collected as a tree. A missing root, different actual kind, or symlink root is an unsuccessful Action rather than implicit reclassification.
- **Tree digest**: The digest of the manifest (a list of (path, file digest) arranged in path order, including the executable bit) with the tree marker (`2`) added. The manifest is stored in the CAS as a blob. The same set of files gives the same digest. If a file's content or executable bit differs, the digest differs too.
- **Input**: If the input digest is a tree, the worker restores the files from the manifest and places them at that path. A source directory (where the target of a `SourceRef` is a directory) is also treated as a tree. An input tree is read-only (the sandbox forbids writes to that path).
- **Cache**: If even one file of a tree referenced by a result is missing from the CAS, the cache result is a miss.
- **Extraction**: It is restored as a directory on the user's side (`cantor-out/`).
- **Symlink**: A symlink inside a tree becomes an entry of the manifest. Its digest is the link-target string (a CAS blob) with the symlink marker (`3`) added. The link target is a relative path and must not leave the tree (root) (anything that goes above the root with `..`, and absolute paths, are errors). It may point to a nonexistent target (dangling). Restoration runs `ln -s` with the same string. A symlink to a directory is not followed and is treated as a symlink, because toolchain trees (for example, a Rust archive) may contain symlinks.
- **Unsupported**: Empty directories do not enter the manifest (they disappear). The mode and timestamps of directories are not handled.

## Function Actions (implementation)

Implementation: `packages/cantor-internal/57_fn.u`, the Function Action case in `packages/cantor-internal/60_worker.u`, and the two internal subcommands in `packages/cantor-internal/62_broker.u`. The plan-time declaration and publication boundary are described in [Helpers that make a BUILD.u short](../language-rules/build-helpers.md#function-declarations).

### Byte-file ABI and runtime identity (decided)

The entry point is `[(Text, Bytes)] -> Either Text [(Text, Bytes)]`, with Artifact references and package-relative output paths supplied alongside it. The full Unison signatures are in [Function declarations](../language-rules/build-helpers.md#function-declarations). Execution resolves the references, then maps their **canonical repository-relative paths** to exact regular-file bytes; there is no caller-selected input name. `Right` succeeds when every package-relative declared path is present; undeclared entries are ignored. `Left` writes its diagnostic to stderr and fails without outputs. The isolated child protocol serializes the canonical inputs and returned either as a strict length-prefixed byte stream rather than decoding input text or joining output lines. The parent worker uses the resolved declaring-package prefix (empty at the repository root), rather than splitting canonical output strings, to package-qualify and filter returned paths against the declaration before any filesystem operation; missing declared outputs and malformed child results are unsuccessful Actions. Function protocol streams and the staged store live outside the sparse repository tree in the attempt's private area. The ABI is `byte-file-list-v3` with `cantor-fn-runtime-v3`; declarations and workers of earlier ABIs are rejected rather than silently reinterpreted.

The erased Function Action becomes `[`"`cantor:fn`"`, runtimeId, closureDigest]`. Its `runtimeId` is one canonical atom:

```text
cantor-fn-runtime-v3,abi=byte-file-list-v3,ucm=<runtime-release>,value=v4,code=v4,cantor=<cantor-version>
```

`<runtime-release>` is the non-empty release token reported by `ucm version`, normalized to the same form used by the packaged `share/VERSION`; a token containing a comma or whitespace is rejected rather than ambiguously encoded. The plan/publication boundary obtains this trusted runtime metadata from its execution environment, not from the function or a BUILD value. A worker constructs its own identity from its pinned metadata and rejects a mismatch before loading repository code. Routing still uses the full platform identifier, which does not gain a UCM component. Only Function Action argv changes, so process Action keys and transport-pack representation changes remain independent of runtime upgrades.

- **Single-object closure transport**: `cantor.internal.fn.publish` calls the v2 packed `cantor.internal.uo.publishClosure` format. The pack contains the serialized function and a canonical, inner-digest-checked table of its complete code closure. Its whole-object content digest is the executable function reference; the earlier pure declaration ID never crosses the worker boundary. The loader fetches one remote object and the staged store contains one local object. The pack format and its strict decoder are described in [Definition loading](../distribution/definition-loading.md#the-store). Changing the pack encoder therefore changes Function Action object references and keys even when source semantics are unchanged; accepting that Function-only migration is the cost of keeping one object honestly content-addressed. Runtime identity above remains an independent ingredient.
- **No worker-process code loading**: Both closure loading and function application run in per-Action child processes, never in the worker itself. The ordinary Action timeout/cancellation runner is reused, so timeout yields exit code 124 and cancellation yields 143. One absolute monotonic deadline covers both stages, including loader setup and output collection; the second stage gets only the time left by the first and no rounding can extend it. Cancellation is checked before each launch and takes precedence over a simultaneous normal exit. Both children receive recursive descendant containment after normal return as well as abnormal termination; on macOS this is the per-child launchd coalition and independent recovery service in [macOS containment](macos-containment.md), and on Linux it is the PID namespace. There is no silent fallback to parent-tree walks or process groups for contained macOS execution after `cantor-o0el`. On timeout or cancellation the worker stops waiting for output-drain completion, so even a detached pipe owner cannot block completion beyond teardown. Those outstanding drains end only at EOF; the output contract does not require partially read bytes from an unfinished stream.
- **Action-local closure staging**: `--stage-fn <source store> <destination store> <digest>` loads and validates the function from the source store, then publishes the loaded value and its closure into a fresh local store below the Action sandbox. It does not apply the function. The loader copies the verified pack bytes unchanged, so the destination digest equals the original digest without depending on code reserialization after `Code.cache_`. The source store is read-only to this child, including on a remote cache miss (`cantor.internal.uo.getWithCaching false` bypasses the usual read-through cache write), and the fetched v2 bytes are validated by `cantor.internal.uo.loadClosure` before being copied unchanged to the destination. Remote-store credentials are passed only when the worker's source store is remote. The loader may access the network only as needed by that remote store; repository function code is never applied in this stage.
- **Sealed execution**: `--run-fn <staged store> <digest> <input map> <result>` uses a local store with no remote configuration. The private input-map stream contains every declared path and its exact bytes; the result stream contains either the failure diagnostic or the returned map. Only the staged objects are visible, that store, the inputs and the input-map stream are read-only, the normal output area is writable, and external networking is disabled by the ordinary Action network policy. The staged closure is no broader than the closure of the function itself, so the final child does not need access to the worker's other CAS or Unison objects.
- **Memory**: Both children receive trusted `GHCRTS=-M1g`; Action-authored `GHCRTS` and store-transport variables are removed before these settings are appended. The pinned Unison runtime accepts that RTS setting, and it bounds each child's runtime heap to 1 GiB. An environment setting is used instead of `+RTS ... -RTS` arguments because the runtime does not remove the latter from `IO.getArgs`. The stages run sequentially. This is deliberately a runtime heap ceiling rather than an OS-specific total-address-space setting: `RLIMIT_AS` cannot reliably be lowered by the shell on supported macOS hosts. Native allocations and the fixed executable/runtime overhead are outside that ceiling; the worker and other Actions retain their own separate process allowances.
- **Executable discovery**: The child is the same executable as the worker, normally taken from the launcher's absolute `CANTOR_WORKER_BIN`. That setting is also what lets unit tests embedded in a UCM process select a built worker. A directly launched worker without the variable discovers its own executable through the parent's `/proc/<pid>/exe` on Linux or `ps -p <pid> -o comm=` on macOS. The executable and source store are explicit read-only additions to the sandbox; they are not Action inputs and never enter the Action key.

Both stages return through the existing ActionResult collection path. An absent or malformed closure, deserialization crash, heap exhaustion, timeout, or cancellation therefore does not kill the broker connection or prevent a later Action from using the same worker.
