# Local disk store implementation (first vertical slice)

Corresponding specs: [CAS](../../spec/storage/cas.md), [Action Cache identity](../../spec/caching/action-cache-identity.md) (the meaning of an entry). Implementation: `src/40_codec.u`, `src/50_store.u`. This is provisional (not final).

## Layout

```text
<root>/cas/<first 2 chars of digest>/<digest (hex)>            # immutable blob
<root>/action-cache/<first 2 chars of key>/<key (hex)>         # encoding of ActionResult
<root>/plan-cache/compile/<key (hex)>                          # BUILD.u bundle
<root>/plan-cache/instantiation/<key (hex)>                    # evaluation result of targets and the read set
<root>/plan-cache/discovery/<key (hex)>                      # targets of an external discovery and its read set
<root>/plan-cache/tmp/                                         # working directory for compile
<root>/unison-objects/<first 2 chars of digest>/<digest (hex)> # code closures of Function Actions
```

## Location

The store root is `CANTOR_STORE`, or, when that is unset or empty, `<cache>/cantor/store/<repository id>`, where `<cache>` is `XDG_CACHE_HOME` (if absolute) or `$HOME/.cache`, on macOS too.

The repository id is the SHA-256 of `cantor-store-v1`, a kind and canonical paths: in a git repository the main worktree (the first entry of `git worktree list`) and the Cantor root's path relative to its worktree; otherwise the Cantor root itself. `GIT_DIR`, `GIT_COMMON_DIR` and `GIT_WORK_TREE` are ignored. Linked worktrees therefore share a store; clones, other repositories and nested Cantor repositories do not. Sources, settings, queries and outputs stay those of the worktree the tool runs in, and cache entries are reused only as far as their keys and read sets match it.

Moving or renaming the repository selects a new, empty store. Neither the old one nor a `<repository>/.cantor/store` made by an earlier version is migrated or deleted: remove them by hand. `cantor gc` collects the store of the current repository only. A relative `CANTOR_STORE` is a usage error (build, test, query and gc alike): it would depend on the directory the tool is run in, and the path is handed to workers and sandboxes. The store argument of a manually started `cantor-worker` is resolved against its working directory.

## Rules

- **Writing**: Write to a temporary directory and place it with `rename`. Readers never see partial content.
- **CAS `get`**: Verifies the content digest. If it does not match, it fails as corruption.
- **Action Cache `lookup`**: It is a hit only if all outputs the entry points to (including stdout and stderr) are in the CAS. If even one is missing, it is a miss.
- **Action Cache `store`**: If the entry is complete, it does not write (first write wins). An incomplete entry with missing outputs is replaced.
- **Encoding**: An ActionResult is written in a format that arranges length-prefixed fields (the same encoding components as the canonical key material). A kind marker is placed at the start. `Value.load` does not check types, so it is not used for cache files.

## Retention and GC

Implementation: `src/56_gc.u`, command `cantor gc [--keep-days N] [--cas-grace-days N] [--dry-run]` (defaults 30 and 1). Corresponding spec: [retention and GC](../../spec/storage/retention-and-gc.md). It works on the local store only (`CANTOR_STORE`); the remote store has its own lifecycle (for R2, bucket lifecycle rules) and is not touched.

- **plan-cache/**: `compile/`, `instantiation/` and `discovery/` entries older than the limit are removed one by one (they reference nothing). Leftovers of interrupted runs (`plan-cache/tmp`, `sandbox`, `scratch`, older than a day) are removed too.
- **action-cache/**: entries older than the limit are removed. Age is the modification time; a hit rewrites the entry if it is more than a day old, so the age says when it was last used (LRU).
- **cas/**: the roots are the Action Cache entries that remain: everything such an entry refers to (outputs, the files of output trees, stdout, stderr) is kept. Any other blob is removed unless it is younger than the grace period (a build that is running now has put inputs and outputs that no entry refers to yet).
- **unison-objects/**: kept (no roots are defined for it yet).
- **Order and safety**: entries go first, blobs last, and a blob goes only if no remaining entry refers to it. An interruption (or an error such as a blob that cannot be removed) at any point therefore leaves a store in which every entry still has its blobs. A build that runs at the same time can at worst find that an entry it just wrote lost a blob that was unreferenced and older than the grace period at the moment of the mark: the lookup then treats the entry as incomplete (a miss), so the Action runs again; a result is never wrong.
- `--dry-run` prints what would be removed and changes nothing. The counts per store go to standard output, the bytes freed to standard error.
- Tests: `cantor.tests.gc` (including a blob that cannot be removed, in the middle of the sweep) and the e2e case `hello-gc`.

Not done: a setting that runs it by itself, a size-based limit (only age), GC of the remote store, `unison-objects/`.

## Known limitations

- Because it "checks for existence and then does `rename`", if multiple processes write the same key at the same time, first write wins is not strictly preserved. When multiple clients use the same store, mutual exclusion (a lock, or create-only writes via `link`) must be introduced.
- Whole files are read into memory. Large files need to be handled in pieces (not implemented).

## Concurrent builds in one repository (cantor-u1s)

Several builds may run at the same time against one store and one repository (`docs/spec/execution/local-execution.md`). What makes it safe, and how it is checked:

- The CAS and the Action Cache are written to a temporary name and renamed, and the first write of a key wins, so two builds that run the same Action produce one entry and neither sees a half-written file.
- `plan-cache/` entries are content-addressed and written the same way; two builds that compile the same `BUILD.u` both compile and both write the same entry.
- `cantor-out/` is filled from the CAS after the build; two builds that produce the same output write the same content.
- `tools/test/concurrent_builds_test.sh` (part of `tools/ci.sh`): four cold builds of one target at once; builds of overlapping target sets at once after removing the outputs and the store; then a build that must be fully cached and whose outputs equal those of a build that runs alone. Repeated five times without a failure.
- Not covered: two builds that write *different* content to the same output path of `cantor-out/` (for example with different `--platform`/`--env` values) race on that directory; the last one wins. Each build's own result is correct (it is printed from its own run); a build in one repository with other settings should use another output directory.
