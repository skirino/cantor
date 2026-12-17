# API shape of the generic Action and Provider

Corresponding spec: [Generic Action and Provider](../../spec/model/provider-and-action.md)

Requirement satisfied: language rules and build definitions are composed from ordinary functions, and language-specific wrappers are not made a special feature of the core.

The following is a **conceptual Haskell example** showing the shape of the API; it is not a final Unison type or syntax.

```haskell
runAction
  :: ActionSpec
  -> ProviderSpec p
  -> Plan (Target p)
```

`ActionSpec` has the command, input Artifacts, declared outputs, environment, cwd, platform, and cache policy. `ProviderSpec p` constructs `p` from declared inputs, outputs, and static values.

```haskell
pythonLibrary
  :: PythonLibrarySpec
  -> Plan (Target PythonLibraryInfo)
```

The consuming side combines the returned values directly.

```haskell
lib <- pythonLibrary spec

generated <- codeGenerator GeneratorSpec
  { inputSources = pythonSources (publicInfo lib)
  }
```

`pythonSources (publicInfo lib)` is a reference to public information, not an addition to the Action input.

## Test information (undecided)

The shape of the type for test information corresponding to [test declaration](../../spec/execution/build-results.md#test-declaration) is undecided. It has the command / arguments, inputs (data, runtime dependencies), environment variables, and timeout. The handling of environment variables and result files equivalent to `TEST_TMPDIR` and `XML_OUTPUT_FILE` that Bazel passes is also decided here.
