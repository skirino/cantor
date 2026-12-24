# Public API compatibility: design

Corresponding spec: [public Unison API compatibility](../../spec/distribution/public-api-compatibility.md).

Requirements satisfied: every name of the managed public surface is compared between releases without a hand-kept list; a smaller stability commitment is a separate file; source and value-exchange compatibility are tested, not inferred from hashes.

Not implemented (cantor-e3yu).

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

To be checked (cantor-0j2i): whether the order of abilities in a signature is canonical; whether the normalised tokens are the same for the same definitions in another codebase with other names; structural against unique types; the cost of `getDefinition` for the whole of Base; and how a UCM upgrade changes the tokens (a baseline must then be regenerated from the old release with the new UCM).

## Open questions

- Which names are in `api/stable.txt` at first. A proposal to decide: the types and functions a `BUILD.u` needs to declare targets (the rule API), and nothing of Base beyond that.
