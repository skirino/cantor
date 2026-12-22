# Structure of ActionSpec / ActionResult

Corresponding spec: [Action semantics and the boundary with REAPI](../../spec/execution/action-semantics.md)

Requirement satisfied: for external execution and the Action Cache, have a common Action representation for local / remote.

```text
ActionSpec
  command argv
  input root digest
  declared output paths / ArtifactTree
  environment / cwd
  platform / worker requirements
  network access policy
  timeout
  executor / tool identity
  execution / cache policy

ActionResult
  exit status
  output digests
  stdout / stderr reference
  execution metadata
```

## Unsorted issues

- The spec distinguishes the `ActionSpec` at plan time (inputs are Artifact references) from the value in which inputs are resolved to digests at execution time (the source of the Action key and the Action object). Decide whether these are separate types or names, or different states of the same type.
- Integration with the `ActionSpec` field list in [API shape of the generic Action and Provider](../model/provider-and-action.md).
- Sorting out the relationship with "Action IR" and "Action object".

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

## Representation of partial paths of an ArtifactTree (implementation)

No dedicated type is introduced. The `path` of `OutputRef label path` is extended into the declared output (tree) (for example, `lib/a.txt` inside the tree of output `out` is `OutputRef l "out/lib/a.txt"`).

- **Resolution**: If it is not the declared output itself, look for the tree output that starts with `<output>/`, and extract it from the manifest as a path inside that tree (`cantor.tree.subpath`, `src/52_tree.u`). For a file, it is the digest of that file (including the executable bit). For a directory, it is the digest of a tree consisting only of the files under it (paths relative to that directory).
- Only the digest of that part goes into the Action key. Even if an unrelated file in the tree changes, the key does not change (e2e `hello-subpaths`).
- If it does not exist, that Action fails (not cached). A symlink alone cannot be an input. If a symlink under the part points outside that part, it is an error.
- The execution-time dependency on the generating Action is the same as when the whole tree is the input (the dependency is declared in `deps`).

## Representation of paths inside the sandbox (undecided)

The concrete form of [input and output paths inside the sandbox](../../spec/execution/action-semantics.md#input-and-output-paths-inside-the-sandbox) is undecided. Decide the prefix of the namespace of generated outputs, how paths are assembled from the target and output name, and the shape of the type that declares inputs as (path, Artifact) pairs. In Bazel, generated outputs are placed at `bazel-out/<configuration>/bin/<package>/<name>`. Whether a toolchain works at an arbitrary path inside the sandbox (relocatable) is checked in [Obtaining toolchains](../hermeticity/toolchain.md).

## Realizing input protection (undecided)

How to realize [input protection](../../spec/execution/action-semantics.md#input-protection-and-writable-locations) is undecided. Compare read-only mounts, copy-on-write, copy on write, and so on, for each platform (Linux, macOS).

## List of pinned environment variables (undecided)

Decide the list of variables pinned by [the environment an Action sees](../../spec/hermeticity/input-isolation.md#the-environment-an-action-sees) (`TMPDIR`, `HOME`, etc.) and their values.

## Case and Unicode of paths (undecided)

Implementation: `src/41_pathrules.u`. Realisation of the [rules for paths and labels](../../spec/artifacts/paths.md):

- **Fold**: a path is compared by its *folded* form: every code point is decomposed canonically (NFD), then the text is lower-cased. The decomposition table (862 entries: Latin, Greek, Cyrillic, Latin Extended Additional, Greek Extended, Hiragana, Katakana) is generated from the Unicode database with Python's `unicodedata` and embedded as one text; Hangul syllables are decomposed by the algorithm. Other scripts compare as they are, and the order of several combining marks is not normalised (documented limits; extend the table when a case needs it).
- **Collision**: two different spellings with the same fold. Every directory prefix counts too (`Src/a.c` and `src/b.c` name the directory in two spellings). The same path twice is not a collision. The error is a user error that names both paths.
- **Where it is checked**: the declared inputs (destination paths) and outputs of an Action when it is resolved (`cantor.engine.resolveRecording`), the inputs again in the worker (`cantor.worker.materialize`), the files of a directory that is stored as a tree (a directory output or a source directory: `cantor.tree.put`), and the listing that `cantor.Build.listDir` returns.
- **Round trip**: nothing normalises a name: the bytes that the file system returns are stored in the manifests and written back as they are. On APFS the names are preserved as created, so NFC and NFD names survive (`test/e2e/hello-paths`: composed `é`, decomposed `ï` and `が`, an emoji, through a tree output and an input tree). Older HFS+ volumes, which store names decomposed, are not handled specially.
- **Not covered**: a name that the file system changes without our knowledge; collisions among files that two *different* inputs bring to the same directory through trees (only each tree is checked).


## Implementation in the first vertical slice (`src/10_types.u`, `src/30_actionkey.u`)

The first vertical slice adopted the following shapes. They are provisional (not final).

- Types that cross process or storage boundaries (`Digest`, `ActionSpec`, `ResolvedAction`, `ActionResult`, etc.) are `structural type`s. The hash is determined by structure alone, and they can be decoded with the same declaration in a different codebase (investigation: [Unison capabilities](../../development/spikes/unison-capabilities.md)). Types used only inside one process (`Label`, `Store`, etc.) are `unique type`s.
- **Caution**: a `structural type` with the same structure is **the same type even if the names differ** (the same hash). For example, all types that merely wrap one `Text` are the same type. If a type that should be distinguished is made `structural`, a mix-up of types cannot be detected, and UCM cannot tell the two apart either. In fact, `Label` and `Store` became the same type, and UCM rewrote and deleted the loaded `src/80_engine.u`.
- `ActionSpec` has argv, inputs (paths inside the sandbox and references to Artifacts), declared output paths, environment variables, platform, network, and timeout. An input reference is a source path, or a label and an output name. The platform text is a selector: `host` selects the build-tool host and is used for build-time tools; every other value selects the configuration's target, which preserves the existing `cantor.platform` spelling in rules. Validation of a public attribute belongs to its rule or adapter (the command helpers and external JSON accept `host` and `target`).
- During resolution (`src/80_engine.u`), a host selector becomes the detected host platform plus its base-environment identifier; a target Action gets those of the configuration. The full identifier is carried in `ResolvedAction`. `cantor.broker.Client.run` dispatches from that field rather than from a build-wide argument, so Actions with different platforms can share one client and dependency graph. The full identifier also enters the Action key.
- A local Linux-container build starts a host worker group in addition to its target container workers (`src/99_cli.u`). An external broker needs the corresponding host and target workers registered by its operator.
- `ResolvedAction` (the Action object) is the one in which inputs have been resolved to content digests. It has the Action protocol version.
- The Action key is the SHA-256 of the material of `ResolvedAction` excluding the timeout, arranged in canonical form. The canonical form is length-prefixed fields arranged in a fixed order. Inputs are sorted by path inside the sandbox, outputs by path, and environment variables by name. A nat is an 8-byte big-endian.
- `TargetSpec` has a label, dependency labels, an Action, and the path of the default output (standard public information). One target has one Action.

## Executable bit of files (implementation)

Of the file attributes, the **executable bit (owner's x)** is included in the digest. Timestamps and other modes are not (table above).

- The **file digest** is the content digest (32 bytes) with a 1-byte marker added only when the executable bit is set. The CAS is keyed by content only (the same content is one blob regardless of mode). The mode is carried with the digest (inputs, outputs, Action key). Therefore, changing the mode changes the key of the Actions that take that file as an input.
- When placing inputs, the worker grants execute permission if the digest has the executable bit. When collecting outputs, it looks at the actual executable bit of the file and adds the marker.
- Source files also have their actual executable bit examined. The executable bit is also restored for outputs extracted to the user's side (`cantor-out/`).
- `cantor.Digest.executable`, `isExecutable`, and `content` are the operations (`src/20_digest.u`).

## Implementation of ArtifactTree (directory)

This is provisional (not final). Implementation: `src/52_tree.u`, `src/54_acache.u`.

- **Output**: If a declared output path is a directory after execution, it is collected as a tree. If it is a file, it is as before.
- **Tree digest**: The digest of the manifest (a list of (path, file digest) arranged in path order, including the executable bit) with the tree marker (`2`) added. The manifest is stored in the CAS as a blob. The same set of files gives the same digest. If a file's content or executable bit differs, the digest differs too.
- **Input**: If the input digest is a tree, the worker restores the files from the manifest and places them at that path. A source directory (where the target of a `SourceRef` is a directory) is also treated as a tree. An input tree is read-only (the sandbox forbids writes to that path).
- **Cache**: If even one file of a tree referenced by a result is missing from the CAS, the cache result is a miss.
- **Extraction**: It is restored as a directory on the user's side (`cantor-out/`).
- **Symlink**: A symlink inside a tree becomes an entry of the manifest. Its digest is the link-target string (a CAS blob) with the symlink marker (`3`) added. The link target is a relative path and must not leave the tree (root) (anything that goes above the root with `..`, and absolute paths, are errors). It may point to a nonexistent target (dangling). Restoration runs `ln -s` with the same string. A symlink to a directory is not followed and is treated as a symlink, because toolchain trees (for example, a Rust archive) may contain symlinks.
- **Unsupported**: Empty directories do not enter the manifest (they disappear). The mode and timestamps of directories are not handled.

## Function Actions (implementation)

Implementation: `src/57_fn.u`, the Function Action case in `src/60_worker.u`, and the two internal subcommands in `src/62_broker.u`. The plan-time declaration and publication boundary are described in [Helpers that make a BUILD.u short](../language-rules/build-helpers.md#function-declarations).

### Byte-file ABI and runtime identity (decided)

The entry point is `Map Text Bytes -> Either Text (Map Text Bytes)`, with declared input path/reference pairs and output paths supplied alongside it. The full Unison signatures are in [Function declarations](../language-rules/build-helpers.md#function-declarations). Execution maps input paths to their exact regular-file bytes. `Right` succeeds when all declared paths are present; undeclared entries are ignored. `Left` writes its diagnostic to stderr and fails without outputs. The isolated child protocol serializes the input map and returned either as a strict length-prefixed byte stream rather than decoding input text or joining output lines. The parent worker filters returned paths against the declaration before any filesystem operation; missing declared outputs and malformed child results are unsuccessful Actions.

The erased Function Action becomes `[`"`cantor:fn`"`, runtimeId, closureDigest]`. Its `runtimeId` is one canonical atom:

```text
cantor-fn-runtime-v1,abi=byte-file-map-v1,ucm=<runtime-release>,value=v4,code=v4,cantor=<cantor-version>
```

`<runtime-release>` is the non-empty release token reported by `ucm version`, normalized to the same form used by the packaged `share/VERSION`; a token containing a comma or whitespace is rejected rather than ambiguously encoded. The plan/publication boundary obtains this trusted runtime metadata from its execution environment, not from the function or a BUILD value. A worker constructs its own identity from its pinned metadata and rejects a mismatch before loading repository code. Routing still uses the full platform identifier, which does not gain a UCM component. Only Function Action argv changes, so process Action keys and transport-pack representation changes remain independent of runtime upgrades.

- **Single-object closure transport**: `cantor.fn.publish` calls the v2 packed `cantor.uo.publishClosure` format. The pack contains the serialized function and a canonical, inner-digest-checked table of its complete code closure. Its whole-object content digest is the executable function reference; the earlier pure declaration ID never crosses the worker boundary. The loader fetches one remote object and the staged store contains one local object. The pack format and its strict decoder are described in [Definition loading](../distribution/definition-loading.md#the-store). Changing the pack encoder therefore changes Function Action object references and keys even when source semantics are unchanged; accepting that Function-only migration is the cost of keeping one object honestly content-addressed. Runtime identity above remains an independent ingredient.
- **No worker-process code loading**: Both closure loading and function application run in direct children of the worker, not in the worker itself. The ordinary Action timeout/cancellation runner is reused, so cancellation kills the child process group and timeout yields exit code 124 (cancellation yields 143). One absolute monotonic deadline covers both stages, including loader setup and output-pipe draining; the second stage gets only the time left by the first and no rounding can extend it. Cancellation is checked before each launch and takes precedence over a simultaneous normal exit. Commands run in their own process group (`setsid` where available, otherwise shell job control, whose successful setup is known before launch), which is also cleaned up after a normal return. A parent-tree walk remains the fallback on hosts that provide neither mechanism. On timeout or cancellation the worker stops waiting for the output-drain promises, so even a descendant that deliberately detached from the execution group cannot block completion by retaining a pipe. Those outstanding drains are cleaned up only when their pipe reaches EOF; detached teardown and its remaining resources are tracked by `cantor-o0el`. Linux's PID namespace supplies subtree containment.
- **Action-local closure staging**: `--stage-fn <source store> <destination store> <digest>` loads and validates the function from the source store, then publishes the loaded value and its closure into a fresh local store below the Action sandbox. It does not apply the function. The loader copies the verified pack bytes unchanged, so the destination digest equals the original digest without depending on code reserialization after `Code.cache_`. The source store is read-only to this child, including on a remote cache miss (`cantor.uo.getWithCaching false` bypasses the usual read-through cache write), and the fetched v2 bytes are validated by `cantor.uo.loadClosure` before being copied unchanged to the destination. Remote-store credentials are passed only when the worker's source store is remote. The loader may access the network only as needed by that remote store; repository function code is never applied in this stage.
- **Sealed execution**: `--run-fn <staged store> <digest> <input map> <result>` uses a local store with no remote configuration. The private input-map stream contains every declared path and its exact bytes; the result stream contains either the failure diagnostic or the returned map. Only the staged objects are visible, that store, the inputs and the input-map stream are read-only, the normal output area is writable, and external networking is disabled by the ordinary Action network policy. The staged closure is no broader than the closure of the function itself, so the final child does not need access to the worker's other CAS or Unison objects.
- **Memory**: Both children receive trusted `GHCRTS=-M1g`; Action-authored `GHCRTS` and store-transport variables are removed before these settings are appended. The pinned Unison runtime accepts that RTS setting, and it bounds each child's runtime heap to 1 GiB. An environment setting is used instead of `+RTS ... -RTS` arguments because the runtime does not remove the latter from `IO.getArgs`. The stages run sequentially. This is deliberately a runtime heap ceiling rather than an OS-specific total-address-space setting: `RLIMIT_AS` cannot reliably be lowered by the shell on supported macOS hosts. Native allocations and the fixed executable/runtime overhead are outside that ceiling; the worker and other Actions retain their own separate process allowances.
- **Executable discovery**: The child is the same executable as the worker, normally taken from the launcher's absolute `CANTOR_WORKER_BIN`. That setting is also what lets unit tests embedded in a UCM process select a built worker. A directly launched worker without the variable discovers its own executable through the parent's `/proc/<pid>/exe` on Linux or `ps -p <pid> -o comm=` on macOS. The executable and source store are explicit read-only additions to the sandbox; they are not Action inputs and never enter the Action key.

Both stages return through the existing ActionResult collection path. An absent or malformed closure, deserialization crash, heap exhaustion, timeout, or cancellation therefore does not kill the broker connection or prevent a later Action from using the same worker.
