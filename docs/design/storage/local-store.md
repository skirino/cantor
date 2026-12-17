# Local disk store implementation (first vertical slice)

Corresponding specs: [CAS](../../spec/storage/cas.md), [Action Cache identity](../../spec/caching/action-cache-identity.md) (the meaning of an entry). Implementation: `src/40_codec.u`, `src/50_store.u`. This is provisional (not final).

## Layout

```text
<root>/cas/<first 2 chars of digest>/<digest (hex)>            # immutable blob
<root>/action-cache/<first 2 chars of key>/<key (hex)>         # encoding of ActionResult
<root>/plan-cache/compile/<key (hex)>                          # BUILD.u bundle
<root>/plan-cache/instantiation/<key (hex)>                    # evaluation result of targets and the read set
<root>/plan-cache/tmp/                                         # working directory for compile
```

## Rules

- **Writing**: Write to a temporary directory and place it with `rename`. Readers never see partial content.
- **CAS `get`**: Verifies the content digest. If it does not match, it fails as corruption.
- **Action Cache `lookup`**: It is a hit only if all outputs the entry points to (including stdout and stderr) are in the CAS. If even one is missing, it is a miss.
- **Action Cache `store`**: If the entry is complete, it does not write (first write wins). An incomplete entry with missing outputs is replaced.
- **Encoding**: An ActionResult is written in a format that arranges length-prefixed fields (the same encoding components as the canonical key material). A kind marker is placed at the start. `Value.load` does not check types, so it is not used for cache files.

## Known limitations

- Because it "checks for existence and then does `rename`", if multiple processes write the same key at the same time, first write wins is not strictly preserved. When multiple clients use the same store, mutual exclusion (a lock, or create-only writes via `link`) must be introduced.
- Whole files are read into memory. Large files need to be handled in pieces (not implemented).
