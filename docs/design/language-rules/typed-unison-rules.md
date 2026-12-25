# API shape of typed rules

Corresponding spec: [Typed rules written in Unison](../../spec/language-rules/typed-unison-rules.md)

Requirement satisfied: language rules are composed as ordinary library functions, and the operations allowed during plan construction are limited to an ability equivalent to `Build`.

The following is a **conceptual Haskell example** showing the shape of the API; it is not a final Unison type or syntax. `Plan` conceptually represents the context of plan construction.

```haskell
pythonLibrary
  :: PythonLibrarySpec
  -> Plan (Target PythonLibraryInfo)

lib <- pythonLibrary spec

generated <- codeGenerator GeneratorSpec
  { inputSources = pythonSources (publicInfo lib)
  }
```

## Build ability

Implementation: `packages/cantor-internal/11_build.u` (the ability), `packages/cantor-internal/46_buildrun.u` (the handler and the read set).

```unison
ability cantor.Build where
  readFile : Text -> Optional Text        -- None if the file does not exist
  listDir  : Text -> Optional [Text]      -- sorted by bytes; None if it is not a directory
  provider : Text -> Text -> Nat -> Optional Text   -- label, type, version: the Provider declared by an external discovery, as JSON
  fail     : Text -> a                    -- stops the evaluation with a user error
  request  : Text -> cantor.Value -> cantor.Value   -- any later operation, by name
```

- `BUILD.u` defines `targets : Configuration ->{Build} [TargetSpec]`; the build tool handles the ability against the repository and records every read as the read set (a file with its content digest, a listing with its result, a missing path). Existence checks are `None` results.
- A later operation is a `request` with a new name, so that adding one does not change the ability. The handler rejects a name it does not know; none is defined yet.
- **Additions to the graph** are the values that `targets` returns, not an operation. **Memoization** is the instantiation cache validated by the read set, not an operation.
- **The content of Artifacts for dynamic expansion** is not an operation either: the expansion function receives it as an argument ([dynamic-expansion](dynamic-expansion.md)).
- Paths are relative to the repository root; absolute paths, `..` and symbolic links that lead outside the repository are errors.
- This restriction is structuring within the language, not an OS security sandbox.

## Open questions (to be decided in the design)

- Whether "addition to the graph" should become an operation of the ability (it is a returned value now). Not needed until the returned form causes trouble.
