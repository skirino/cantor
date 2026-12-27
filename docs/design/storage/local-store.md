# Local disk store implementation (first vertical slice)

Corresponding specs: [CAS](../../spec/storage/cas.md), [Action Cache identity](../../spec/caching/action-cache-identity.md) (the meaning of an entry). Implementation: `packages/cantor-internal/40_codec.u`, `packages/cantor-internal/50_store.u`. This is provisional (not final).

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

The repository id is the SHA-256 of `cantor-store-v1`, a kind, and canonical paths:

- in a git repository: the main worktree (first entry of `git worktree list`) and the Cantor root's path relative to its worktree;
- otherwise: the Cantor root.

`GIT_DIR`, `GIT_COMMON_DIR`, and `GIT_WORK_TREE` are ignored. So linked worktrees share a store, while clones, other repositories, and nested Cantor repositories do not. Sources, settings, queries, and outputs stay per worktree, and cache entries are reused only when keys and read sets match.

Moving or renaming the repository starts a new, empty store; the old one (and a `<repository>/.cantor/store` of earlier versions) is left for manual removal, and `cantor gc` collects only the current repository's store. A relative `CANTOR_STORE` is a usage error, since it would depend on the current directory and is handed to workers and sandboxes. A manually started `cantor-worker` resolves its store argument against its own working directory.

## Rules

- **Writing**: Write to a temporary directory and place it with `rename`. Readers never see partial content.
- **CAS `get`**: Verifies the content digest. If it does not match, it fails as corruption.
- **Action Cache `lookup`**: It is a hit only if all outputs the entry points to (including stdout and stderr) are in the CAS. If even one is missing, it is a miss.
- **Action Cache `store`**: If the entry is complete, it does not write (first write wins). An incomplete entry with missing outputs is replaced.
- **Encoding**: An ActionResult is written in a format that arranges length-prefixed fields (the same encoding components as the canonical key material). A kind marker is placed at the start. `Value.load` does not check types, so it is not used for cache files.

## Retention and GC

Implementation: `packages/cantor-internal/56_gc.u`, command `cantor gc [--keep-days N] [--cas-grace-days N] [--dry-run]` (defaults 30 and 1). Corresponding spec: [retention and GC](../../spec/storage/retention-and-gc.md). It works on the local store only (`CANTOR_STORE`); the remote store has its own lifecycle (for R2, bucket lifecycle rules) and is not touched.

- **plan-cache/**: `compile/`, `instantiation/` and `discovery/` entries older than the limit are removed one by one (they reference nothing). Leftovers of interrupted runs (`plan-cache/tmp`, `sandbox`, `scratch`, older than a day) are removed too.
- **action-cache/**: entries older than the limit are removed. Age is the modification time; a hit rewrites the entry if it is more than a day old, so the age says when it was last used (LRU).
- **cas/**: the roots are the Action Cache entries that remain: everything such an entry refers to (outputs, the files of output trees, stdout, stderr) is kept. Any other blob is removed unless it is younger than the grace period (a build that is running now has put inputs and outputs that no entry refers to yet).
- **unison-objects/**: kept (no roots are defined for it yet).
- **Order and safety**: entries are removed first and blobs last, and only blobs that no remaining entry refers to. An interruption or error therefore leaves every entry with its blobs. A concurrent build can at worst lose an unreferenced, old blob that an entry it just wrote needs; the lookup then misses and the Action runs again, so no result is wrong.
- `--dry-run` prints what would be removed and changes nothing. The counts per store go to standard output, the bytes freed to standard error.
- Tests: `cantor.tests.gc` (including a blob that cannot be removed, in the middle of the sweep) and the e2e case `hello-gc`.

`cantor gc` also removes pinned discovery tools (`<store>/tools/<sha256>/`, [external discovery](../language-rules/external-rule-process.md)) that no discovery has used for `--keep-days` (by the mtime of their `used` file), and interrupted installations of them older than a day. Test: `cantor.tests.gcTools`.

`cantor gc` also removes what the launcher installed under `<cache>/cantor/closures` ([closure pin](../build-sources/packaging.md#closure-pin-closure-cantor-m5ds)), which belongs to the user, not to one repository: a release that no launcher has started for `--keep-days` (by the mtime of its `used` file) and that no running launcher holds (a process id in its `running/`), releases moved aside after a failed verification and codebases the frontend moved aside (same age), and interrupted installations (older than a day). A process id that was reused keeps a release longer, never shorter. A removal renames the directory first and looks for marks again, so a launcher that starts meanwhile either gets it back or installs it anew; one that marks between the two and verifies before the directory is back fails and has to be run again. Archives fetched for a `version` pin without `[closure]` (`<cache>/cantor/dist/`) are not collected. Tests: `cantor.tests.gcClosures`, `tools/test/package_test.sh`.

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

## Large files

Files are read whole into memory where they are digested, stored and collected; no size limit is enforced. Measured on 2026-12-28 (cantor-oiea: macOS arm64, installed archive, one cold build of a target that copies a source file of random bytes to its output, peak RSS sampled every 0.1 s):

| File | build tool | worker | broker | wall time |
| --- | --- | --- | --- | --- |
| 1 MiB | 323 MiB | 171 MiB | 101 MiB | 4 s |
| 100 MiB | 869 MiB | 607 MiB | 101 MiB | 14 s |
| 500 MiB | 2322 MiB | 2171 MiB | 101 MiB | 33 s |

So the build tool and the worker each need about **4 times the size of the largest file** on top of their base, and Actions that run at once add up: on an 8 GiB machine a file of a few hundred MiB is already a risk. A remote store was not measured. Bounding it is cantor-89i5.
