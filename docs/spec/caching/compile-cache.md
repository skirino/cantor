# compile cache

## Purpose and scope

This spec defines the requirements for reusing the compile results of BUILD-equivalent modules and rule libraries per independent module. It is a separate cache from target discovery, target instantiation, the Action Cache, and the worker's definition cache.

## Model

An entry of the compile cache is the [code bundle](../build-sources/ucm.md#loading-rule-code-code-bundle) of the definition closure of the requested target. The key covers everything that can change that closure: the source of the module (with the files it imports), the libraries it can use, and the version of cantor-build (including the UCM version). It may cover more than the closure itself, so that a change the closure does not depend on recompiles the module; it is never narrower. Using Unison's content-addressed code allows identity to be handled based on definition hashes rather than names, which may make the compile cache and the distribution of code simpler.

The compile cache per definition closure of the requested target is combined with query-driven evaluation, and reprocessing is done according to changes and cache state. Compiling / linking the whole repository into a single executable is not a precondition for execution.

## Requirements and constraints

A change to another package's build definitions, or to an unrelated subtree, must not be a reason for invalidating the compile cache of a module. A change to a library the module can use may invalidate it. A structure in which every change to repository-wide settings requires unconditional recompilation of all packages must also not be a mandatory path of a normal build.

Identity by Unison definition hash and compatibility of the language rules' Provider types are not the same problem. Even if different libraries have Provider types that look identical in name and shape, they are not necessarily type-compatible automatically. When passing `Target<P>` and a Provider between independent modules, compatibility must not be assumed solely on the basis of a cache hit by hash.

A short-lived CLI and a [resident engine](../planning/resident-engine.md) are separated for ordinary interactive use. Loaded code and compatible JIT-compiled code may survive in the engine across invocations, while the compiled definitions retain the compile cache identity defined above. Reusing an in-memory code image does not bypass validation of the settings, definitions, or snapshot used by the current build, and it is not a requirement to retain a UCM frontend process.

The measurable benefits of resident evaluation or JIT are not substitutes for a correct non-resident path. A resident code image can be discarded and reconstructed from compatible compiled definitions and original source inputs without changing evaluation results.
