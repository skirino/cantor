# Build model

## Purpose and scope

This area defines the common vocabulary that composes a build plan and the representations handled by the language-independent core. The attributes of individual languages and the semantics of compilers are left to language rules / adapters and are not brought into the common representation of the core.

## Common vocabulary

| Term | Responsibility |
| --- | --- |
| Target | The unit of dependency resolution. In the core it is represented as `TargetSpec`, and in Unison typed rules it is handled as `Target<P>` with public information `P`. |
| Provider | The information a target exposes to consumers. It is composed as the `P` of `Target<P>` and can include values frozen at declaration time and references to Artifacts. |
| Standard public information | Public information interpreted by the engine core. Held by `TargetSpec` separately from `P`. The default output and test information. |
| Artifact | A reference to a file or group of files that is an input or output of an Action. A whole directory can be handled as an `ArtifactTree`. Even if the output content has not been produced, a declared Artifact can be referenced in the build plan. |
| configuration | The target platform of a build and the setting values the user passes. One build uses a single configuration ([configuration](../execution/platform.md)). |
| Action | The unit of processing described by an `ActionSpec` with a command, input Artifacts, declared outputs, and so on. It is defined at graph construction time and is not started directly from a language rule. |

`Target<P>` is the typed representation of a language-dependent rule, and the core does not interpret `P`. The typed rule and the external rule adapter connect to the core's common representation and `ActionSpec`, respectively. The information the core interprets is limited to the standard public information. The individual elements and the guarantees at conversion are defined in child specs.

## Small specs

- [Target and its common representation](target.md): shows `Target<P>` and `TargetSpec`, the standard public information, target identity, and the responsibilities of attributes / dependencies at declaration time.
- [Generic Action and Provider](provider-and-action.md): shows how to attach typed public information to any generic Action and compose rules as ordinary functions.
- [The three stages of metadata](metadata.md): separates information obtained at plan construction time, by graph queries, and by Action execution, and shows the boundary of information that can be returned to the plan.

For the two implementation approaches of language rules and their connection to the core, see [language rules and the core boundary](../language-rules/spec.md).
