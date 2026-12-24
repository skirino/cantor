# UCM and the execution runtime

## Purpose and scope

This spec separates the responsibilities of the frontend (UCM) needed to parse / typecheck / compile Unison source from those of the runtime needed to execute a compiled program, and defines which executing parties need UCM. It also requires that dynamic loading of Unison source not be treated as the same mechanism as the existing definition transport to workers.

## Model

A UCM-equivalent frontend is needed to parse / typecheck / compile Unison source. In this spec, UCM is positioned as the **compiler that turns source into code**. UCM compiles Unison build definitions (the `BUILD.u` equivalent, Unison rule libraries) into a [code bundle](#loading-rule-code-code-bundle), which the build tool loads into its own process and evaluates.

| Executing party | UCM |
| --- | --- |
| Build tool (when compiling Unison-source build definitions; when there is no code bundle cache, or the source has changed) | Required. Used as a compiler in a separate process |
| Build tool (when evaluating a cached code bundle) | Not needed |
| Build tool (when targets are obtained only from external discovery JSON) | Not needed |
| Execution worker | Not needed |
| Execution of a compiled program | Not needed |

UCM is an explicit component of the build tool, and the build tool accesses the frontend through an explicit interface (adapter). It does not start UCM for each evaluation or query the UCM codebase.

For the concrete execution format and the way of connecting to the frontend, see [design: how UCM and the execution runtime are realized](../../design/build-sources/ucm-runtime.md).

## Requirements and constraints

- A worker must not access UCM or the UCM codebase implicitly, and must be able to operate without UCM. This constraint applies to workers; it does not forbid the build tool from using UCM as a frontend.
- It is preferable that the build tool manages starting the UCM it uses, preparing the project / codebase, and importing the source, so that users are not made aware of UCM operations or of its existence. However, this does not prevent users from using UCM directly (for rule library development and debugging). This preference must not be used as a reason to blur the explicit boundary with the frontend.
- Selecting the necessary source such as `BUILD.u`, and parsing / typechecking / compiling it into a code bundle, is the responsibility of the source frontend (UCM). In contrast, fetching from storage serialized values and the code they refer to, and deserializing them in the worker, is the responsibility of the definition transport. Even when the latter is used, it is not assumed that package resolution or typechecking of unprocessed Unison source is performed automatically. The details of the definition transport are left to [definition loading](../distribution/definition-loading.md).
- The choices of execution format are subject to verification and are not treated as a settled execution base.
- Source typechecking uses the repository's logical dependency environment in [managed dependencies](managed-dependencies.md). Base and JSON are deliberately available without repeated user declarations, whereas an internal transitive dependency such as HTTP is not implicitly source-visible. A shared UCM codebase is reusable storage only; names and dependency definitions installed for one repository must not leak into another repository's source resolution.

## Loading rule code (code bundle)

- UCM turns the definitions of the requested target, and the closure of the definitions it depends on (including rule libraries), into a **code bundle**. A code bundle is serialized code that the build tool can load into its own process.
- The build tool loads the code bundle into its own process and evaluates the target in it. Evaluation is not split off into a separate process. Therefore Provider values can be passed between targets while remaining typed.
- The unit of a code bundle is limited to the closure of the definitions of the requested target. Unrelated definitions are not included ([lazy evaluation](../planning/lazy-evaluation.md)).
- A code bundle is cached with the hash of the definition closure and the [cantor-build version](../caching/spec.md#plan-side-caches-and-the-cantor-build-version) (including the UCM version) as the key ([compile cache](../caching/compile-cache.md)). It is not invalidated by changes to unrelated definitions.
- When loading a code bundle, the expected type is declared. It **must be checked, before loading**, that it matches the actual type. If the types do not match, it is an error. This is because a type mix-up is not detected automatically at execution time.
- The operations that the loaded code can perform are limited by its type to the [`Build` ability](../language-rules/typed-unison-rules.md). This is a constraint within the language, not an OS sandbox.
- A worker does not load code bundles. What it receives is Action objects and, for a [Function Action](../execution/action-semantics.md#function-actions), the code closure of the function ([definition loading](../distribution/definition-loading.md)).

The concrete format and the method of type checking are decided in the [design](../../design/build-sources/ucm-runtime.md).

## UCM version

The UCM version used by the build tool is pinned together with the cantor-build version. This is to avoid the evaluation result of the same `BUILD.u` changing because of a version difference. The repository selects the [cantor-build version](settings.md#pinning-the-cantor-build-version), whose locked release closure records the associated UCM and runtime identities; users do not manage those versions independently or select a substitute from their environment.

## Open questions

- The starting point of a code bundle (per target or per package). To be decided together with the requirements for source layout and lazy loading.
- The size, loading time and memory of a code bundle containing thousands of definitions.
- Compatibility of code bundles across major versions (within the same UCM version the cache keys are separate, so this is not a problem).
- How far loading of unknown code and deserialization without UCM can be built from ordinary Unison libraries is an unverified assumption on the definition transport side, and is not to be substituted by the conclusions about the source frontend.
