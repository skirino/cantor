# Representation of Target

Corresponding spec: [Target and its common representation](../../spec/model/target.md)

Requirement satisfied: typed rules handle `Target<P>`, which has typed public information, and the core handles the common representation `TargetSpec`, which does not interpret `P`.

The following is a **conceptual Haskell notation** explaining the shape of the types; it is not a final Unison API.

```haskell
data Target p = Target
  { targetId   :: TargetId
  , publicInfo :: p
  }
```

Components of the core `TargetSpec`:

```text
TargetSpec
  label
  explicit final dependencies
  production
    ActionProduction: package-relative OutputDecl path/forms and one ActionSpec (zero or more outputs)
    AliasProduction: one package-relative alias path and its original ArtifactRef
  package-relative default outputs
  optional test information
```

An Action derives input dependencies and canonical input paths from `ArtifactRef`s; it has no arbitrary input destination fields. An `AliasProduction` forwards the original file/tree/subpath digest and original-producer readiness without becoming an Action or acquiring a cache identity. The concrete fields, typed constructors, scheduling, and validation are in [Canonical Artifact paths and pure graph aliases](../artifacts/canonical-paths.md).

`TargetSpec` holds the label only; the `TargetId` of the spec (label + configuration, distinct from the identity of the result) follows from it and the one configuration of a build.

`kind`, `kind_version` and `attributes` exist only in the JSON of the [external rule process](../language-rules/external-rule-process.md); its adapter turns them into the fields above.
