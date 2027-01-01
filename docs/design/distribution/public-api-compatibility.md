# Public API compatibility: design

Corresponding spec: [public Unison API compatibility](../../spec/distribution/public-api-compatibility.md).

Requirements satisfied: every name of the managed public surface is compared between releases without a hand-kept list; a smaller stability commitment is a separate file; source and value-exchange compatibility are tested, not inferred from hashes.

Implemented: the surface report, its baselines and the check (`tools/api/`) and the [old-consumer tests](#old-consumer-tests), part of CI.

## Shared vocabulary

Realizes [shared vocabulary and coexisting versions](../../spec/distribution/public-api-compatibility.md#shared-vocabulary-and-coexisting-versions) (cantor-ffuz depends on it). Basic items stay typed; each place that may grow has one extension slot.

### Packages

```text
cantor-types         shared vocabulary: types and abilities only
cantor-api           functions over them (today's cantor.dsl.* and accessors); updated freely, versions coexist
cantor-<lang>-types  interface definitions (Provider types)
cantor-<lang>-rules  rules of a language: functions only; updated freely, versions coexist

cantor-api           -> cantor-types
cantor-<lang>-types  -> cantor-types
cantor-<lang>-rules  -> cantor-types, cantor-api, cantor-<lang>-types
cantor-internal      -> cantor-types, cantor-api   (the engine)
```

`cantor-types` is published once per change and depended on by hash, by the engine (`cantor-internal`) as well as by the other packages. Its types are not re-created from source in another codebase. Apart from the data constructors of its types, it provides no functions, so that a fix or an addition to a function never touches it.

### Source layout

Each package published to Unison Share has its own directory, named after it. Git is the source of truth; Share is where releases are published.

```text
packages/
  cantor-types/
  cantor-api/
  cantor-internal/        the engine: cantor.internal
  cantor-python-types/
  cantor-python-rules/
  cantor-rust-types/
  cantor-rust-rules/
  cantor-cc-rules/        rules only: no interface package
    package.toml          direct dependencies
    *.u                   loaded in file-name order
    test/*.u              tests that need only the package's dependencies, if any
```

`package.toml` names the direct dependencies, other packages and Share libraries alike:

```toml
deps = ["cantor-types", "cantor-api", "cantor-python-types", "@unison/base"]
```

Publishing a package is described in [releasing packages](../../development/releasing-packages.md). `cantor-types` and `cantor-api` are released to Share like the other packages, and cantor's own release also ships them with the engine.

The one exception to git being the source of truth is `cantor-types` once published: others depend on the published definitions by hash (above).

### Dependency check

A package is compiled where only its dependencies exist, so a reference to anything else fails the typecheck. CI does this for every package, in dependency order:

1. Make an empty codebase branch.
2. Put only the packages and libraries in `deps` under `lib.`, as a user of the published package has them.
3. Load the package's `*.u` and `add` them. A failure is a dependency violation.
4. Run the tests of its `test/` directory, if it has one. Tests of the assembled whole, which need the engine, are in `test/unit/`.

`deps` alone does not stop someone from adding a dependency, so the check script has its own table of what each package may depend on:

| Package | cantor packages it may depend on |
|---|---|
| `cantor-types` | none |
| `cantor-api` | `cantor-types` |
| `cantor-internal` | `cantor-types`, `cantor-api` |
| `cantor-<lang>-types` | `cantor-types` |
| `cantor-<lang>-rules` | `cantor-types`, `cantor-api`, `cantor-<lang>-types` |

A dependency between rule packages is added to the table when one is needed.

Day-to-day development may still load all packages into one codebase in dependency order; the isolated check is for CI.

### The packages so far

`tools/packages.py` holds the table and the load order; `tools/dev.sh check-packages`, part of CI, does the check. The packages are `cantor-types`, `cantor-api`, `cantor-internal`, `cantor-python-types`, `cantor-python-rules`, `cantor-rust-types`, `cantor-rust-rules` and `cantor-cc-rules`; none has been released to Share. The engine is built from `cantor-types`, `cantor-api` and `cantor-internal`; a language's packages are used as [libraries of the repository](../build-sources/rule-libraries.md#libraries-of-the-repository) until they are published.

- A package holds its helpers in a private namespace of its own: `cantor.internal` (the engine), `cantor.api.internal`, `cantor.python.internal`, `cantor.rust.internal`, `cantor.cc.internal`. The environment of a `BUILD.u` removes these, and `tools/packages.py` rejects a definition in another package's namespace. The engine may use the helpers of `cantor-api`; a language's rules keep copies of what they need instead.
- `cantor.frontend.write`, the driver appended to a `BUILD.u`, belongs to the engine.

### Stable identity

- Every `type` and `ability` of `cantor-types` and of an interface package is declared with an explicit GUID (`unique[...]`; it has to start with a letter). Without one, UCM 2.0.2 gives a `type`, `unique type` or `ability` a new GUID in each new codebase. With one, two new codebases give the same hashes (checked for a recursive type and an ability).
- A `structural type` is stable too, but any type of the same shape is the same type, and it is only as stable as the types it mentions.
- `api/cantor-type-hashes.txt` records the hashes of the public types and abilities of `packages/`; `tools/test/public_types_test.py` (part of CI) fails when one differs.

### Extension slot

```unison
unique[<guid>] type cantor.Value
  = Text Text | Nat Nat | Boolean Boolean | Bytes Bytes
  | List [cantor.Value]
  | Record [(Text, cantor.Value)]
```

The types (`packages/cantor-types/00_types.u`):

```text
TargetSpec     label deps finalDeps production extra
  production = Action ActionSpec defaultOutputs (Optional TestInfo) | Alias path original
ActionSpec     execution inputs outputs earlyOutputs env platform network timeout extra
  execution  = Command argv | Function digest fn
TestInfo       action extra
Configuration  platform settings extra
```

- `TargetSpec`, `ActionSpec`, `TestInfo` and `Configuration` each end with `[(Text, cantor.Value)]`. An association list, not `Map`, so that nothing depends on `lib.base`'s definition.
- Rules and `BUILD.u` use functions of `cantor-api` that set and read an item, not the slot itself.
- The engine rejects a key it does not know, and a key given twice, naming the key and saying that a newer cantor-build is needed.
- An item that can change a result enters the Action key, encoded in key order. An absent item adds nothing, so existing keys do not change.

### Constructors as functions

`ActionSpec.command` / `earlyCommand`, `TargetSpec.ofAction` / `ofActionWithFinalDeps` / `ofAlias`, `TestInfo.testing` and `Configuration.of` fill the slot with nothing and belong to `cantor-api`; code that uses them keeps working when the types gain nothing but items.

### Plan-construction operations

`cantor.Build` keeps its typed operations and has one general operation:

```unison
request : Text -> cantor.Value -> cantor.Value
```

A later operation is a function in `cantor-api` that calls `request` with a new name; the handler fails on a name it does not know. A request that reads the source is recorded in the read set like the other reads.

## Surface

For each managed dependency (`lib.base`, `lib.json`, cantor's rule API) the enumerator walks its namespace recursively, **excluding nested `lib` namespaces**. Names are relative to the dependency's root, so a new release under another path compares name by name.

Source: the UCM codebase API (`ucm headless`, on a copy of the codebase), its namespace listing: it gives every child with its kind and, for a term, its signature as tokens in which every referenced declaration is a hash (the API's abbreviation, as for the declaration identities). Listing the whole of Base takes about half a minute; `getDefinition` per term, which gives the full hashes, took 17 minutes ([spike](../../development/spikes/api-signatures.md)) and is not used.

| Declaration | Identity recorded |
|---|---|
| data type, ability | declaration hash |
| term, constructor, ability operation, record accessor | digest of its normalised signature |
| built-in referenced by a signature | its canonical reference (`##Nat`), no invented hash |

A declaration hash does not cover constructor names; they are terms of the namespace, so a rename shows as a removal and an addition.

**Normalised signature.** Drop whitespace and line breaks, keep each reference as its hash, rename type variables by first occurrence, and hash the joined tokens. Implementation term hashes are never used.

## Report and baseline

`tools/api/report.py <codebase> <namespace>` writes one sorted line per name, `<kind> <name> <identity> <readable signature>`. The readable signature is for review only and is not compared. `api/report/<surface>.txt` holds the baselines of the surfaces `cantor` (without `internal`), `base` and `json` (the pinned releases): they are those of the last release, and only `tools/api/check.py --update` rewrites them. Until the first release they are provisional: they were last recorded with cantor-km7t.

`tools/api/check.py` reports every surface and prints additions, removals and changes against the baseline; the terms whose signature mentions a changed declaration are listed under it. `tools/api/check.py diff <old> <new>` compares two reports.

The report covers the whole surface. **Stability is a separate file**, `api/stable.txt`: names (or namespaces) with a commitment. A removal or change of a stable name fails the check unless `api/boundaries.md` records it; other differences are reported and do not fail. It lists the shared vocabulary and the `cantor.dsl` functions that declare targets (cantor-km7t); the other functions of `cantor-api`, the language rules and Base carry no commitment. A listed name that no surface has fails the check.

## Incompatible transitions

A boundary is recorded in `api/boundaries.md` with the names (in backticks, with their surface), the releases and one of:

- **preserved API**: the old names keep their old types beside the new ones;
- **adapter**: functions between the old and new types, naming both by their library (`lib.old`, `lib.new`); renaming a new type to an old name does not do this;
- **version boundary**: consumers must change, and the release notes say what.

Libraries of different versions coexist under different names ([environments](../build-sources/managed-dependencies.md#codebase-layout-and-source-environments)) and are never unified by name.

## Old-consumer tests

`tools/test/compat_test.py`, part of CI, runs every `test/compat/<release>/`:

| Test | Old side | New side | Shows |
|---|---|---|---|
| source compatibility | the repositories in `source/`, written for the release and not edited after it | built with the current roots (the runner of `tools/test/e2e.sh`); every `cantor.dsl` function of `api/stable.txt` is used by one of them | supported use still compiles and behaves |
| value exchange | `exchange/old.u`, compiled against `cantor-types` and `cantor-api` of the commit or tag in `roots` | `exchange/new.u`, compiled against the current ones, which runs the old rules | the two can exchange values |

The old side is built from git, in a branch of a throwaway copy of the codebase: neither copies of the sources nor a published release are needed. As a control the exchange is run again with another identity for `cantor.dsl.Pkg` on the old side, where it has to fail. An adapter or version boundary is exercised here when one is first declared; none is yet.

`test/compat/0.1.0` and the baselines in `api/report` are those of the release 0.1.0 (`roots` names its tag; [releasing cantor](../../development/releasing-cantor.md#one-release)). The sources are not edited. Neither test says that an already compiled bundle, a serialised value or a protocol message is compatible; those have their own identities ([runtime compatibility](../../spec/distribution/runtime-compatibility.md)).

## Verified, and to be checked before implementation

Seen with UCM 2.0.2: the API returns signatures with full reference hashes and marks type variables, and full declaration hashes for types. Walking `lib.base` (9338 terms, 216 types) took 52 s on a loaded machine, without the per-term `getDefinition` calls.

Checked in [the signature spike](../../development/spikes/api-signatures.md) (cantor-0j2i): the order of abilities is canonical; the normalised tokens are the same for the same definitions in another codebase with other names; `getDefinition` over the whole of Base takes about 17 minutes. Not checked: how a UCM upgrade changes the tokens (a baseline must then be regenerated from the old release with the new UCM).

## Open questions

- Whether language rules take on a commitment once they are released.
