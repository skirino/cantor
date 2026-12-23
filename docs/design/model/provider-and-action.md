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

`ActionSpec` has the command, input Artifacts, package-relative declared outputs, environment, cwd, platform, and cache policy. Canonical input paths are derived from Artifact ownership, never paired with a caller-selected sandbox name. `ProviderSpec p` constructs `p` from declared inputs, outputs, and static values. The concrete path and pure-alias API is in [Canonical Artifact paths and pure graph aliases](../artifacts/canonical-paths.md).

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

## Unison realization (`src/12_target.u`)

The Haskell shapes above are realized as ordinary Unison values; there is no `Plan` monad. `BUILD.u` evaluates under the `Build` ability only to read the repository ([typed rules](../language-rules/typed-unison-rules.md)).

```unison
unique type cantor.Target p = Target cantor.TargetSpec p

cantor.Target.new :                                  -- ordinary Action target
  Label -> [Label] -> ActionSpec -> [Text] -> Optional TestInfo -> p -> Target p
cantor.Target.aliasAs :                              -- pure graph binding; no copy Action
  Label -> Text -> ArtifactRef -> p -> Target p       -- label, package path, original, Provider
cantor.Target.info   : Target p -> p                  -- the public information (the Provider)
cantor.Target.output : Target p -> Text -> ArtifactRef -- a declared output or alias, to use as an input
cantor.Target.fileSubpath : ArtifactRef -> Text -> ArtifactRef -- regular file in a static tree base
cantor.Target.treeSubpath : ArtifactRef -> Text -> ArtifactRef -- directory tree in a static tree base
cantor.Target.erase  : Target p -> TargetSpec          -- what `targets` returns
```

- A **rule** is an ordinary function that returns a `Target P` (for example `greeter : Text -> Target GreeterInfo`); a rule that consumes one takes a `Target P` and reads `info`. `P` is any type, defined in `BUILD.u` or in a rule library. Passing a `Target Q` where a `Target P` is expected is a type error reported by UCM when `BUILD.u` is compiled (exit status 1, `UCM failed to compile BUILD.u`).
- The engine core does not see `P`: `targets : Configuration -> [TargetSpec]` returns `erase`d targets. `P` can be used to build the ActionSpec of a consumer; what enters an Action key is only the resulting ActionSpec content.
- **Dependencies follow inputs**: `Target.new` adds a dependency on every target whose output the Action (or its test) takes as an input (`ActionSpec.upstream`). `Target.aliasAs` likewise retains the original Artifact's producer edge; its output cell forwards readiness, including early publication, while final target success still waits for the original. Mentioning an Artifact in a Provider adds none ([spec](../../spec/model/provider-and-action.md#difference-between-referencing-metadata-and-an-execution-dependency)). `extraDeps` is for dependencies not implied by an input and remains a final-success barrier.
- `Target.new` takes the standard public information (package-relative default outputs, test information) as arguments, as `TargetSpec` does. An alias has one default output (its alias path), no Action or test, and uses its explicitly supplied `p`; it does not implicitly recompute or forward a Provider. The erased production is `ActionProduction` or `AliasProduction`.
- The e2e `hello-providers` shows a typed value (a word known at plan time) flowing into a consumer's command, the derived dependency, a rebuild when the value changes, and the compile error for a wrong type.
- A directly executable application can expose its entry point and required default-output roots as ordinary typed
  Provider information. This is an explicit rule/adapter contract, not a new kind of standard public information
  interpreted by the core or a property inferred from an executable Artifact. See
  [direct execution: explicit application contract](../execution/direct-execution.md#explicit-application-contract).

### Limits

- **Across packages** through an `EXPORTS.u` and `-- cantor-import:` ([package exports](../language-rules/package-exports.md)): a rule in package B can take a `Target P` that package A exports and read its typed information. A package that does not import another cannot name its values; dependencies by label (`deps`, `OutputRef`) work without it.
- Provider types shared through a rule library (types defined in a library installed with `[libs]`) are one definition for every package (one codebase); types of the repository are shared through EXPORTS.u. Look-alike types of independent libraries (the hash-identity question in the [spec](../../spec/model/provider-and-action.md#open-questions)) have not been tried.
- A list of targets with different `P` is not typed; `targets` erases first.

## Test information (undecided)

The shape of the type for test information corresponding to [test declaration](../../spec/execution/build-results.md#test-declaration) is undecided. It has the command / arguments, inputs (data, runtime dependencies), environment variables, and timeout. The handling of environment variables and result files equivalent to `TEST_TMPDIR` and `XML_OUTPUT_FILE` that Bazel passes is also decided here.
