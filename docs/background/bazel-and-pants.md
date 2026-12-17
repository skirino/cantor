# Pain points felt with Bazel / Pants

This document is background material recording the design motivation of cantor-build, and is not a complete feature comparison with Bazel / Pants. The authoritative source of conventions is each [spec](../spec/planning/spec.md).

The central complaint is not that "generated source files cannot be used at all". It is that **it is hard to attach the necessary Provider directly to the output of a generic Action and pass its public information as an ordinary value to later build definitions**.

## The gap between generic Actions and language-specific Providers

- With Bazel's standard `genrule`, the outputs can be passed to consumers as a group of files, but to freely construct and return a language-specific Provider such as `PyInfo`, a custom Starlark rule that registers Actions and returns the Provider is needed.
- Pants 2.33's standard `shell_command` generates its output as a `FileSourceField`. To consume it as Python sources, something like `experimental_wrap_as_python_sources` has to be inserted, and if no wrapper fits the use, a plugin-side change is needed.
- As a result, boilerplate arises: "a generic Action is enough for the generator, but a custom rule or wrapper has to be added just to match the consumer of the language rule". The problem is not the execution speed of the processing but the abstraction and expressiveness for constructing targets and Providers.

## Limits of the metadata that macros / build definitions can refer to

- A Bazel macro can declare targets, but cannot read the Providers of dependencies after analysis. `native.existing_rule()` and the like are mainly a mechanism for reading attributes at declaration time within the same package, and are not a mechanism for passing the analysis results of arbitrary other packages as ordinary values.
- Pants BUILD macros are a lightweight mechanism for declaring targets, and the design leaves complex metadata processing to plugins that use the engine's typed rules API.
- In either case, even if the build definition side finds the metadata it wants, it is hard to assemble arbitrary Actions or language-specific Providers from it as functions in the same world.

## Separation of the worlds of rule authors and build writers

Bazel can write both macros and rules in Starlark, but the information and operations available in loading / analysis / execution are separate. In Pants too, BUILD macros and engine plugins have different roles.

For this reason, in addition to knowledge of language rules and custom rules, extension methods that fit each system's phases, fields, Providers, and intrinsic APIs are needed.

In the present concept, no language-specific privileged features are brought into the core, and language-dependent processing is separated as ordinary rule libraries. Unison rules are written as ordinary functions in the same language as the build definitions, and where an external process is suitable, it is handled as a versioned JSON adapter that connects to the same core.

## What is not treated as a pain point

- In Bazel, `py_library.srcs` accepts generated source files, and files that can be statically specified can be passed from `genrule`.
- In Pants 2.33, we confirmed that importing generated Python sources via `shell_command -> experimental_wrap_as_python_sources -> python_tests` works.
- Therefore, the issue is not whether generated sources are possible or regenerating files, but **whether language-specific meaning can be given to the result of an arbitrary Action, and whether the necessary public information can be constructed and referenced directly**.
- Phase separation and the division of responsibilities of the rule API have advantages for dependency tracking, incremental evaluation, and parallelization. This concept does not deny all of them, but aims to reconcile them in a different form through `Target<P>`, the frozen partial graph (added by dynamic expansion), and query-rooted lazy evaluation.

References:

- [Bazel rules](https://bazel.build/extending/rules)
- [Bazel native module](https://bazel.build/rules/lib/toplevel/native)
- [Pants macros](https://www.pantsbuild.org/stable/docs/writing-plugins/macros)
- [Pants `experimental_wrap_as_python_sources`](https://www.pantsbuild.org/stable/reference/targets/experimental_wrap_as_python_sources)
