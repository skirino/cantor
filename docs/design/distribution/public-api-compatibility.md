# Public API compatibility: design

Corresponding spec: [public Unison API compatibility](../../spec/distribution/public-api-compatibility.md).

Requirements satisfied: every name of the managed public surface is compared between releases without a hand-kept list; a smaller stability commitment is a separate file; source and value-exchange compatibility are tested, not inferred from hashes.

Not implemented (cantor-e3yu).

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
engine               -> cantor-types
```

`cantor-types` is published once per change and depended on by hash, by the engine as well as by the other packages. Its types are not re-created from source in another codebase. Apart from the data constructors of its types, it provides no functions, so that a fix or an addition to a function never touches it.

### Stable identity

- Every `type` and `ability` of `cantor-types` and of an interface package is declared with an explicit GUID (`unique[...]`). Without one, UCM 2.0.2 gives a `type`, `unique type` or `ability` a new GUID in each new codebase. With one, two new codebases give the same hashes (checked for a recursive type and an ability).
- A `structural type` is stable too, but any type of the same shape is the same type, and it is only as stable as the types it mentions.
- `api/<package>.txt` (see [report and baseline](#report-and-baseline)) records the hashes; CI fails when an existing one changes.
- Until the packages are split, the public types and abilities of `src/` carry GUIDs already, and `tools/test/public_types_test.py` (part of CI) compares their hashes with `api/cantor-type-hashes.txt`.

### Extension slot

```unison
unique[<guid>] type cantor.Value
  = Text Text | Nat Nat | Boolean Boolean | Bytes Bytes
  | List [cantor.Value]
  | Record [(Text, cantor.Value)]
```

The types (`src/10_types.u`):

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

### To settle before the first publication

Changing any of these later is an incompatible transition.

- Decide how `cantor-types` and `cantor-api` are published and how rule packages are loaded from a working tree before publication.

## Surface

For each managed dependency (`lib.base`, `lib.json`, cantor's rule API) the enumerator walks its namespace recursively, **excluding nested `lib` namespaces**. Names are relative to the dependency's root, so a new release under another path compares name by name.

Source: the UCM codebase API (`ucm headless`), run on the release codebase at release time.

| Declaration | Identity recorded |
|---|---|
| term | digest of its normalised type signature |
| data type, ability | full declaration hash |
| constructor, ability operation, record accessor | a term: name and signature |
| built-in referenced by a signature | its canonical reference (`##Nat`), no invented hash |

A declaration hash does not cover constructor names; they are terms of the namespace, so a rename shows as a removal and an addition.

**Normalised signature.** `getDefinition` returns a signature as tokens in which every referenced type carries its full hash. Drop whitespace and line breaks, replace each reference token by its hash, rename type variables by first occurrence, and hash the joined tokens. Implementation term hashes are never used.

## Report and baseline

`tools/api/report` writes one sorted line per name, `<kind> <name> <identity> <readable signature>`, to `api/<dependency>.txt`, committed with the release. The readable signature is for review only and is not compared.

`tools/api/diff <old> <new>` lists additions, removals and changes. A renamed or changed referenced type changes the identity of every signature that mentions it, and all of them are listed; the output groups them by the changed reference.

The report covers the whole surface. **Stability is a separate file**, `api/stable.txt`: names (or namespaces) with a commitment. A removal or change of a stable name fails the release check unless the change is recorded as a boundary; other differences are reported and do not fail.

## Incompatible transitions

A boundary is recorded in `api/boundaries.md` with the names, the releases and one of:

- **preserved API**: the old names keep their old types beside the new ones;
- **adapter**: functions between the old and new types, naming both by their library (`lib.old`, `lib.new`); renaming a new type to an old name does not do this;
- **version boundary**: consumers must change, and the release notes say what.

Libraries of different versions coexist under different names ([environments](../build-sources/managed-dependencies.md#codebase-layout-and-source-environments)) and are never unified by name.

## Old-consumer tests

| Test | Old side | New side | Shows |
|---|---|---|---|
| source compatibility | the consumer source of an earlier release, unchanged, in `test/compat/<release>/` | compiled and run against the new roots | supported use still compiles and behaves |
| value exchange | an endpoint compiled against the old roots | an endpoint compiled against the new roots, through the declared adapter | the two can exchange values |

Both run at release time. Neither says that an already compiled bundle, a serialised value or a protocol message is compatible; those have their own identities ([runtime compatibility](../../spec/distribution/runtime-compatibility.md)).

## Verified, and to be checked before implementation

Seen with UCM 2.0.2: the API returns signatures with full reference hashes and marks type variables, and full declaration hashes for types. Walking `lib.base` (9338 terms, 216 types) took 52 s on a loaded machine, without the per-term `getDefinition` calls.

Checked in [the signature spike](../../development/spikes/api-signatures.md) (cantor-0j2i): the order of abilities is canonical; the normalised tokens are the same for the same definitions in another codebase with other names; `getDefinition` over the whole of Base takes about 17 minutes. Not checked: how a UCM upgrade changes the tokens (a baseline must then be regenerated from the old release with the new UCM).

## Open questions

- Which names are in `api/stable.txt` at first. A proposal to decide: the types and functions a `BUILD.u` needs to declare targets (the rule API), and nothing of Base beyond that.
