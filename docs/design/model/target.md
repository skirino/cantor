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
  kind / kind version
  attributes
  dependencies
  declared artifacts
  actions
```

Undecided: whether `TargetSpec` holds a `TargetId`, or derives it from the label and configuration. In the spec, `TargetId = label + configuration`, which is distinct from the identity of the result.
