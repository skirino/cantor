# compile cache

## Purpose and scope

This spec defines the requirements for reusing the compile results of BUILD-equivalent modules and rule libraries per independent module. It is a separate cache from target discovery, target instantiation, the Action Cache, and the worker's definition cache.

## Model

An entry of the compile cache is the [code bundle](../build-sources/ucm.md#loading-rule-code-code-bundle) of the definition closure of the requested target. The key is built from the hash of the definition closure and the version of cantor-build (including the UCM version). The source module, the interface of the rule library, the Unison definition hash, and so on are reflected in the hash of the closure. Using Unison's content-addressed code allows identity to be handled based on definition hashes rather than names, which may make the compile cache and the distribution of type definitions simpler.

The compile cache per definition closure of the requested target is combined with query-driven evaluation, and reprocessing is done according to changes and cache state. Compiling / linking the whole repository into a single executable is not a precondition for execution.

## Requirements and constraints

A change to an unrelated module or subtree must not be a reason for invalidating the compile cache of that module. A structure in which every change to repository-wide settings requires unconditional recompilation of all packages must also not be a mandatory path of a normal build.

Identity by Unison definition hash and compatibility of the language rules' Provider types are not the same problem. Even if different libraries have Provider types that look identical in name and shape, they are not necessarily type-compatible automatically. When passing `Target<P>` and a Provider between independent modules, compatibility must not be assumed solely on the basis of a cache hit by hash.

A small build CLI and a long-lived evaluator / compiler may be separated. However, whether a short-lived CLI or a long-lived daemon is more suitable is not a settled design matter; it is compared on real workloads, including Unison's interpreter / JIT performance.

## Open questions

The type compatibility of `Target<P>` and Providers between independent rule modules, the necessary conversions, and error display are confirmed by experiments. Together with this, the time from a source update to parse / typecheck, the amount of reprocessing when an unrelated definition changes, new process / daemon, and differences in interpreter / JIT are measured. At present, it is not settled as a requirement that a long-lived daemon or JIT achieves sufficient performance.
