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
<root>/staged/<digest (hex)>/, <digest (hex)>.used           # prepared tree inputs (see sandbox)
<root>/staged-idle/<key>/<slot>/item                          # clones lent to Actions and given back (macOS)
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

- **plan-cache/**: `compile/`, `instantiation/` and `discovery/` entries older than the limit are removed one by one (they reference nothing). Leftovers of interrupted runs (in `plan-cache/tmp`, `sandbox`, `scratch`, `file-staging`, `pack-staging` and `staged-tmp`, older than a day) are removed too: files at once, directories in the sweep, which stops while a build runs. A scratch store with a running build and a sandbox in quarantine are kept. Directories that earlier versions made beside these (`<root>/sandbox-<hex>`, ...) are removed by the same rule.
- **action-cache/**: entries older than the limit are removed. Age is the modification time; a hit rewrites the entry if it is more than a day old, so the age says when it was last used (LRU).
- **cas/**: the roots are the Action Cache entries that remain: everything such an entry refers to (outputs, the files of output trees, stdout, stderr) is kept. Any other blob is removed unless it is younger than the grace period (a build that is running now has put inputs and outputs that no entry refers to yet).
- **staged/**: prepared tree inputs not used for `--keep-days` are removed with their `.used` record and their clones in `staged-idle/`; emptied slots are removed at every run; they are written again from the CAS when needed. Not collected while a build runs. Where the file system has no copy-on-write clones (ext4), a prepared tree takes its size a second time.
- **unison-objects/**: objects older than the longer of the two limits are removed. A closure pack that a build publishes again is written anew if it is more than an hour old, so the age says when it was last published. No roots are needed: a build publishes a missing pack again.
- **While a build runs**: `cas/`, `staged/` and `unison-objects/` are not collected; `gc` says so. A build reuses a blob that is already there without writing it, and source files are blobs that no entry refers to, so their age says nothing about use. `cantor build`, `cantor test` and every job of a worker keep a marker in `<store>/running/` while they run; `gc` keeps one in `<store>/sweeping/` while it removes, looks at `running/` before each removal, and stops when it finds one. A build writes its marker first and then waits while `gc` sweeps, which is at most one removal. Markers are rewritten every 5 s and expire after 30 s, so those of killed processes do not last. A store that is never idle is therefore not collected.
- **Order and safety**: entries are removed first and blobs last, and only blobs that no remaining entry refers to. An interruption or error therefore leaves every entry with its blobs. A build that ran and ended while `gc` was looking for roots can lose a blob that its entry needs; the lookup then misses and the Action runs again, so no result is wrong.
- `--dry-run` prints what would be removed and changes nothing. The counts per store go to standard output, the bytes freed to standard error.
- Tests: `cantor.tests.gc` (including a blob that cannot be removed, in the middle of the sweep) and the e2e case `hello-gc`.

`cantor gc` also removes pinned discovery tools (`<store>/tools/<sha256>/`, [external discovery](../language-rules/external-rule-process.md)) that no discovery has used for `--keep-days` (by the mtime of their `used` file), and interrupted installations of them older than a day. Test: `cantor.tests.gcTools`.

`cantor gc` also removes what the launcher installed under `<cache>/cantor/closures` ([closure pin](../build-sources/packaging.md#closure-pin-closure-cantor-m5ds)), which belongs to the user, not to one repository: a release that no launcher has started for `--keep-days` (by the mtime of its `used` file) and that no running launcher holds (a process id in its `running/`), releases moved aside after a failed verification and codebases the frontend moved aside (same age), and interrupted installations (older than a day). A process id that was reused keeps a release longer, never shorter. A removal renames the directory first and looks for marks again, so a launcher that starts meanwhile either gets it back or installs it anew; one that marks between the two and verifies before the directory is back fails and has to be run again. Archives fetched for a `version` pin without `[closure]` (`<cache>/cantor/dist/`) are not collected. Tests: `cantor.tests.gcClosures`, `tools/test/package_test.sh`.

Not planned for now (decided 2026-12-30, cantor-pvyq):

- **Running it by itself.** Not collecting costs only disk space, and `gc` run by hand, or by cron or a CI runner, frees it. A process structure for it would also depend on how the [resident engine](../planning/resident-engine.md) turns out.
- **A size limit.** Entries are collected by age only.
- **Collecting the remote store.** It is left to the expiry rules of the storage service (for R2, [bucket lifecycle rules](cloudflare.md#expiry-of-the-remote-store)).

Reconsider when users report full disks, or when the resident engine is the default and could collect in idle time.

## Known limitations

- Because it "checks for existence and then does `rename`", if multiple processes write the same key at the same time, first write wins is not strictly preserved. When multiple clients use the same store, mutual exclusion (a lock, or create-only writes via `link`) must be introduced.
- Whole files are read into memory. Large files need to be handled in pieces (not implemented).

## Concurrent builds in one repository (cantor-u1s)

Several builds may run at the same time against one store and one repository (`docs/spec/execution/local-execution.md`). What makes it safe, and how it is checked:

- The CAS and the Action Cache are written to a temporary name and renamed, and the first write of a key wins, so two builds that run the same Action produce one entry and neither sees a half-written file.
- Outputs and logs under `cantor-out/` are made beside their destination and renamed into place (`cantor.internal.fs.replace`), so builds that write the same ones at once do not fail and each leaves a whole file or tree; the last one stays. A destination that cannot be renamed over (a directory) is moved aside first, so for a moment it does not exist.
- `plan-cache/` entries are content-addressed and written the same way; two builds that compile the same `BUILD.u` both compile and both write the same entry.
- `cantor-out/` is filled from the CAS after the build; two builds that produce the same output write the same content.
- `tools/test/concurrent_builds_test.sh` (part of `tools/ci.sh`): four cold builds of one target at once; builds of overlapping target sets at once after removing the outputs and the store; then a build that must be fully cached and whose outputs equal those of a build that runs alone. Repeated five times without a failure.
- Not covered: two builds that write *different* content to the same output path of `cantor-out/` (for example with different `--platform`/`--env` values) race on that directory; the last one wins. Each build's own result is correct (it is printed from its own run); a build in one repository with other settings should use another output directory.

## Large files

A regular file over 8 MiB is stored, and written to `cantor-out/`, without being read into the build tool or the worker: it is copied (a copy-on-write clone where the file system has them) into `file-staging/`, the copy is hashed by the host's SHA-256 command, and renamed to its object. The object's mode is 0644 and its time is the time of storing. Smaller files are read and written in memory.

With a remote store a large object is sent from its file as it goes (the digest is the payload hash of the request; the local object is checked against it first), and a response body over 8 MiB is written to a file in `file-staging/` as it arrives, checked, and renamed to its object.

An early output is stored from the snapshot file the same way. Still read whole: the inputs and outputs of Function Actions (the ABI passes bytes), which are [limited in size](../language-rules/build-helpers.md#function-declarations).

**Logs.** Of each of stdout and stderr the worker keeps the first 1 MiB and the last 9 MiB, with a line between them that says how many bytes were left out (`cantor.internal.log.drain`); the rest is not held in memory or stored. On macOS the same is applied to the files that the containment service writes, which themselves grow without a bound while the Action runs. A log is shown with U+FFFD for bytes that are not UTF-8. The output of a target discovery process is data and is read whole.

Measured (macOS arm64, one cold build of a target that copies a source file of random bytes to its output, peak RSS sampled every 0.1 s, the worker figure being the largest single worker process):

| File | build tool | worker | broker |
| --- | --- | --- | --- |
| 1 MiB | 340 MiB | 158 MiB | 100 MiB |
| 500 MiB | 346 MiB | 170 MiB | 100 MiB |

With a remote store (tools/test/s3_test_server.py on the same host), an Action that writes a 500 MiB output from a 250 MiB source file: build tool 382 MiB and worker 171 MiB for the build that runs and uploads it, build tool 381 MiB for a second build from an empty store that downloads it. Not measured: a real remote store.

On 2026-12-28, with files read whole (cantor-oiea, installed archive), 500 MiB took 2322 MiB in the build tool and 2171 MiB in the worker: about 4 times the size of the file.
