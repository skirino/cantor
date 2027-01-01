# Managed dependencies and release closure: design

Corresponding spec: [managed dependencies and release closure](../../spec/build-sources/managed-dependencies.md). The API report across releases is in [public API compatibility](../distribution/public-api-compatibility.md).

Requirements satisfied: the repository's version selects one complete closure; that closure is verified against something the repository vouches for; each repository resolves source names only from its managed surface and its own pins.

Implementation status (cantor-m5ds):

- **Stage 1**: environment branches in the frontend codebase, with `cantor/main` as the release branch (`cantor.internal.frontend.ensureEnvironment`).
  - The environment digest is the fingerprint of the library sources and pins; markers are in `<codebase>/cantor-env/`; managed libraries are listed in `cantor.internal.frontend.managedLibs`.
  - Compiles run as `transcript.fork` (a throwaway codebase copy), because `run.file` takes no branch and an in-place transcript locks the codebase. Copying occasionally races on SQLite's shared-memory file (3 of 48 concurrent runs), which is retried.
  - Pins are complete hashes read from `debug.dump-namespace`; `version` and `[libs]` follow the precedence below.
- **Stage 3, in part**: the closure record, `[closure]`, `cantor pin`, launcher verification ([packaging](packaging.md#closure-pin-closure-cantor-m5ds)), and UCM as a closure member (cantor-21yw).
- **Managed code roots** (cantor-mm9n): the record lists `managed lib.<name> <hash>` for each managed library and `source <hash>` for cantor's definitions (`tools/managed_hashes.py`, from the shipped codebase). When an environment is made in a pinned repository, the frontend compares them (the launcher names the record in `CANTOR_CLOSURE_RECORD`); a codebase that differs is moved aside to `codebase.rejected-*` and the next run restores the release's.
- **Stage 2**: the pins that sources may consult in the compile cache key (cantor-01zr, [consulted pins](#consulted-pins)).
- **Pinned base** (cantor-kzsn): `tools/dev.sh` installs the release `BASE_RELEASE` as `lib.base`, into a project made with `project.create-empty`, because `project.create` installs whatever release is the latest.

## Decisions at a glance

| Question | Decision | Alternative not taken |
|---|---|---|
| What vouches for a closure | the digest of the closure record, committed in the repository; the publisher's signature when the digest is first taken ([packaging](packaging.md#publisher-signatures-cantor-34kc)) | signatures alone, which would accept a replaced release of the same version |
| Where managed libraries come from | inside the release archive, in its codebase | fetched from Share on first use |
| UCM | a member of the closure, downloaded and cached like the archive | the `ucm` on `PATH` with a version check |
| Isolation of source resolution | one UCM project branch per dependency environment, in a codebase per closure | one codebase copy per repository |
| Internal and transitive libraries | removed from the environment branch | a check on the names used in source, which `use` clauses would evade |

## Closure record

A canonical text file, one per version and platform, published beside the archive:

```text
format 1
cantor <version>
platform <os>-<arch>
archive sha256:<digest>
ucm <release> sha256:<digest of the UCM archive for this platform>
managed lib.<name> <full namespace hash>    (one line per managed library)
source <full namespace hash of cantor's own definitions>
native <name> sha256:<digest>          # one line per native executable
runtime <Unison runtime identity>
format-version <name> <number>         # codec, action protocol, broker protocol, containment helper
```

Its SHA-256 is the **closure digest**. Every identity is listed separately: none is inferred from the version label.

## Selection and verification

```toml
version = "0.2.0"

[closure]
"macos-arm64" = "sha256:..."
"linux-x86_64" = "sha256:..."
```

- The repository's committed digest is the authenticated binding: a mirror or cache can supply bytes but cannot change which bytes are accepted. Republishing a version label with other content fails the check.
- A command (`cantor pin <version>`) fetches the records and writes the table. The first write verifies the publisher's signature of each record ([packaging](packaging.md#publisher-signatures-cantor-34kc)); review of the committed change is a further control.
- No entry for the running platform is an error. There is no fallback to another version, platform or host tool.
- The launcher verifies the record against the digest, then each member against the record. It installs into `~/.cache/cantor/closures/<closure digest>/` through a temporary directory and one rename, and records each member's digest.
- **Retained content** is verified before use: the launcher and native executables by digest on each start; the codebase by comparing the managed namespace hashes with the record when an environment is created from it. A mismatch is reported with the version and the member, the entry is moved aside, and it is fetched again from the same identities. A failed verification is never an ordinary cache miss that accepts other bytes.
- The engine checks the pin itself as it does today, so starting it directly cannot bypass the requirement.

Versions and platforms coexist because the directory is named by the closure digest. With all members cached, no network is needed.

## Codebase layout and source environments

```text
closures/<closure digest>/release/     pristine codebase from the archive, never written by UCM
closures/<closure digest>/work/        writable copy
  cantor/release                        managed surface: cantor's rule API, lib.base, lib.json
  cantor/store-<hash of release+hash>   one user library as installed, complete
  cantor/env-<environment digest>       what one repository sees
```

**Environment digest**: SHA-256 of the closure digest and the sorted user pins (release, full namespace hash). Repositories with the same pins share a branch, which is safe because the branch is a function of exactly those inputs.

Creating an environment:

1. For each user pin that has no store branch: create it from `cantor/release`, `lib.install` the release, and compare the **complete** namespace hash with the pin. This is the only step that uses the network.
2. Branch `env-…` from `cantor/release`; `fork` each pinned library from its store branch to `lib.<user>_<project>_<version>` (the hash is unchanged); delete that library's nested `lib`; delete internal namespaces.
3. Write a completion marker outside the codebase. A branch without a marker is deleted and built again.

A branch whose marker exists but which is gone (deleted by hand, or collected while a build wanted it) is made again when the compile in it fails: UCM would otherwise create it empty. The 20 most recently used environments are kept; older branches and their markers are deleted when a new one is made. Store branches are not collected, so that another environment needs no network.

Steps run under a lock per codebase. A running build holds a branch whose content no later build changes, so changing pins cannot affect it.

**Names.** Managed libraries are `lib.base` and `lib.json`. A user library is `lib.<user>_<project>_<version>`, which depends only on the pin; two pins that map to one name are a usage error when the settings are read. A user's own `@unison/base` pin is a second library under its own name beside the managed one.

**Ambiguity** is left to UCM: an ambiguous short name fails to compile, and the error is shown with a hint to qualify it with one of the two `lib.` names. Nothing chooses by order.

**What is not exposed.** A library's nested `lib` is removed, so its dependencies keep their definitions but lose their names. A type of a nested library that appears in a public signature cannot then be written by name; that is correct for internal types, and a managed API that intends to expose one must alias it in `cantor/release`.

## Pins of user libraries

A pin is the complete namespace hash (`namespaceHash` in the UCM codebase API). An abbreviated hash, such as `history` prints, is refused with the line to write instead.

## Settings precedence

`version`, `[closure]` and `[libs]` are read from `cantor.toml` only. A different value in `cantor.user.toml` is an error. A local experiment names its overrides on the command line (`--experimental-lib release=hash`); the build prints the effective environment digest, uses it in cache keys, and says that exact reproduction is not claimed.

## Cache identity and invalidation

- A code bundle depends on the closure, the `BUILD.u` sources and the libraries it can have resolved. Its cache entry is found under the closure's sources and the [consulted pins](#consulted-pins), so an added or changed library that cannot have been consulted does not invalidate it.
- The environment is established and checked before the cache is consulted, in every mode. A hit cannot make an unpinned definition visible.
- Resident evaluation uses the same identities: the closure digest and environment digest are part of a retained image's key ([resident engine](../planning/resident-engine.md)).

## Consulted pins

The pins in a compile cache key are chosen before compiling, from what is written. A definition is referred to by a suffix of its name, so a library none of whose names is written cannot take part in the typecheck, whether as a term, a type or an ability.

- The names of a pinned library are listed from an environment (`find.all.verbose`) once per release and hash, and kept beside the environment markers.
- The sources scanned are the file that is compiled (`BUILD.u` with the exports it imports) and the libraries of the repository. Comments and literals are not told apart.
- A pin is consulted if a written name is a suffix of one of its names, or its `lib.` name is written. All pins are consulted if a definition is written by hash, or the names cannot be listed.
- The names are those of the pin's current content, so an update that introduces a name already written, which may make it ambiguous, changes the key.

The choice errs towards consulting: a name of the source that a library happens to share costs a recompile. Reading the consulted libraries from the compiled closure was not taken: the dependencies of compiled code omit what is used only as a type, and the walk of the codebase API that would find it is costly.

[Package exports](../language-rules/package-exports.md) are names within one repository and do not change with this design.

## Public names of cantor

`BUILD.u` can name every definition of cantor outside `cantor.internal`: the types and helpers of the rule vocabulary, and the two names the appended driver needs (`cantor.frontend.write`, `cantor.frontend.Package`). The environment branch deletes `cantor.internal` and the unit tests (`cantor.test`, `cantor.tests`), so a new definition is public unless it is put there. No list of names is kept; the [API report](../distribution/public-api-compatibility.md#report-and-baseline) shows what a release adds or removes.

## Verified with UCM 2.0.2

Run with the network denied, on a copy of the development codebase (macOS arm64):

- `branch` creates an isolated branch at once; a definition added in one branch does not resolve in a sibling.
- `fork /other-branch:lib.x lib.y` copies a library under a chosen name with the same namespace hash.
- A transitive dependency **is** reachable by its full name (`lib.unison_json_1_4_2.lib.unison_base_4_0_0...`) until it is removed; after `delete.namespace.force lib.unison_json_1_4_2.lib` it does not resolve, and the library still runs.

Two versions of json coexist under their `lib.` names, and a short name of both is an ambiguity error that lists the two (`libs-pin` 08, 09). Not verified: concurrent creation of environments, growth of a codebase with many branches, and obtaining a UCM archive by digest.

## Stages

| Stage | Content | Issue |
|---|---|---|
| 1 | environment branches, complete hashes, precedence | cantor-s3lw |
| 2 | consulted pins in the compile cache key | cantor-01zr |
| 3 | closure record, `[closure]`, managed UCM, launcher verification | cantor-m5ds |
| 4 | garbage collection of installed closures ([local store](../storage/local-store.md#retention-and-gc)) | cantor-zl05 |
| 5 | publisher signatures | cantor-34kc |

## Open questions

- Credentials for private Share projects.
