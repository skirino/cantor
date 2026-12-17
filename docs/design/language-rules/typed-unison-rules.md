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

In the Unison implementation, we try a structure in which plan construction is limited to an ability equivalent to `Build`, and its handler permits only addition to the graph and memoization. This restriction is structuring within the language, not an OS security sandbox.

## Open questions (to be decided in the design)

- (Decided: [dynamic-expansion](dynamic-expansion.md). The content of an Artifact is passed as an argument of the expansion function.) The type signature of the operation that reads the JSON of a frozen Artifact.
- The type signatures of the operations that read sources / config, to be added to the `Build` ability (reading a file, listing a directory, checking existence), and how the handler records the read set.
- (Decided: [dynamic-expansion](dynamic-expansion.md).) The type that declares an expansion point.
- How the ability handler implements waiting when it tries to read an Artifact that is not yet frozen (interruption and resumption).
