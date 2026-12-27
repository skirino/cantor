# cantor-build

## Purpose

To build a build system that combines a small build engine with a build-plan library on a typed language. Build definitions, language rules, and the passing of metadata between targets are expressed in a simple programming model, while the language-specific meaning is kept out of the engine core.

For now, **Unison is verified as the first candidate**. The engine core and the execution worker are implemented in Unison, and content-addressed code / value transport is used for distributed execution. Haskell is the reference for comparing `Target<P>` and the DSL representation, and what is specific to Unison is confirmed in a PoC.

## Basic design principles

- The engine core knows nothing about language-specific target types or the meaning of a compiler.
- Language-dependent rules can be implemented as a Unison library or as an external process. The logical core / rule boundary is distinguished from the process boundary.
- Targets are evaluated and discovered only to the extent needed, starting from the query. We do not assume eager registration of all targets or a single huge build executable.
- Target discovery before the graph is frozen takes only source / config as input. The only way to add targets, graph edges, and Providers from the output of an Action is a verified dynamic graph expansion (additions only; the frozen part is not changed).
- Even locally, the build tool, the broker, and the worker are separate processes, and they use the same Action semantics and reference-based protocol as remote execution.
- The broker does not interpret serialized Unison objects. The bodies are placed in object storage.
- Deterministic / chaos execution such as Hermit is an optional experimental feature and is not a requirement of the basic build path.

## Spec map

Each document is the authoritative source for the entry point of its area and for what is common to the whole area. The details of individual points are written in the small specs reached from the entry point.

| Area | Spec | Main content |
| --- | --- | --- |
| Common model | [model](docs/spec/model/spec.md) | The relations among Target, Provider, metadata, Artifact, and Action |
| Build source | [build-sources](docs/spec/build-sources/spec.md) | Source layout, UCM, loading of definitions |
| Language rules | [language-rules](docs/spec/language-rules/spec.md) | Unison-based rules, external process + JSON, the boundary with the core |
| Planning | [planning](docs/spec/planning/spec.md) | Query resolution, lazy evaluation, discovery, graph freezing and validation |
| Caching | [caching](docs/spec/caching/spec.md) | compile / discovery / instantiation / Action / definition cache |
| Artifacts | [artifacts](docs/spec/artifacts/spec.md) | ArtifactTree, generators, external environments |
| Execution | [execution](docs/spec/execution/spec.md) | The common execution path, local execution, scheduling |
| Distribution | [distribution](docs/spec/distribution/spec.md) | Broker protocol, Unison objects, loading Function Action code, runtime compatibility |
| Storage | [storage](docs/spec/storage/spec.md) | CAS, opaque object store, GC |
| Hermeticity | [hermeticity](docs/spec/hermeticity/spec.md) | Prohibition of implicit inputs, toolchains, network, sandbox |
| Determinism | [determinism](docs/spec/determinism/spec.md) | Hermit, deterministic / chaos execution |

The [glossary](docs/spec/glossary.md) has the main terms with links to their authoritative specs.

## Using cantor

- [Installing cantor](docs/guide/installation.md): requirements, building the archive, pinning a version.
- [Writing a BUILD.u](docs/guide/build-files.md): targets, inputs and outputs, tests, fetched tools.
- [Commands](docs/guide/commands.md): labels, build, test, query, gc, options, exit status.
- [Settings](docs/guide/settings.md): `cantor.toml` and `cantor.user.toml`.
- [Remote cache and broker](docs/guide/remote.md): sharing results, running workers elsewhere.

## Development and background

- [design](docs/design/README.md): how to realise the spec (API shapes, types, backend candidates). It is examined after the spec is settled
- [Implementation status](docs/development/status.md): what works, what is not implemented, and what is simplified
- [Development workflow](docs/development/dev-workflow.md): test and build with `tools/dev.sh`
- [Development plan](docs/development/plan.md)
- [Verification plan](docs/development/verification.md)
- [Pain points felt with Bazel / Pants](docs/background/bazel-and-pants.md)

The order of implementation and the comparison with existing tools are managed separately from the spec.

## How to read the documents

In the specs, requirements and invariants that must be kept are distinguished from current implementation choices, unverified assumptions, and open questions. The types and APIs in conceptual examples do not represent the existing implementation.

In particular, the mechanism by which a fresh worker without UCM can load code it does not have, and the runtime performance on real workloads, are important unverified items. Writing down the intent of a design is distinguished from having confirmed that the corresponding mechanism exists.
