# Spike: approach to integrating the UCM frontend

A non-normative investigation record. The environment is the same as [Investigation of Unison capabilities](unison-capabilities.md) (UCM `release/2.0.2`, macOS arm64). Compares methods by which a Unison program (the build tool) evaluates Unison sources such as `BUILD.u`.

## Conclusion

- There is **no** API by which a Unison program, at run time, operates on its own codebase (parse sources, typecheck, edit the codebase). No API for parse, typecheck, or the codebase was found in `@unison/base`. The source frontend exists only in UCM.
- The reflection APIs usable at run time handle **compiled code** (`Code.lookup`, `Code.cache_`, `Code.serialize`, `Value.dependencies`, `Value.load`, and so on).
- Therefore the form uses UCM. The approaches are as in the table below. UCM is used as a compiler that turns sources into code. In the real-scale measurement (below), the **approach of loading code into the build tool's process (D)** was advantageous in evaluation time and in passing Provider values.

## Comparison of approaches

| Approach | Content | Time per evaluation | Assessment |
| --- | --- | --- | --- |
| A. Start UCM for each evaluation | Start `ucm run.file <file> <symbol>` as a child process. | about 1 second | Simple but slow. |
| B. Reuse UCM | Keep `ucm mcp` (JSON-RPC over stdin / stdout) resident and evaluate with `transcript-io`. | about 0.6 seconds | The effect of reuse is limited. The result must be extracted from the transcript (markdown). |
| C. Use UCM as a compiler | Create a `.uc` with `ucm compile` and cache it. Start it with `unisonrt` (`ucm run.compiled`) for each evaluation. | Compile is about 0.5 seconds (only when the source changes). Evaluation is about 0.07 seconds | **Recommended**. Any builtin can be used. |
| D. Load code directly | Serialize the `Code` that UCM created with `Code.serialize 4`, and the build tool's process loads it with `Code.cache_` and executes it in the process. | Executes inside the process (measurement not done) | Operation confirmed. UCM is needed only when creating code. |
| E. Codebase server and LSP | Use the HTTP API of `ucm headless` or LSP. | Unmeasured | Centered on definition lookup and typecheck diagnostics. Evaluation unconfirmed. |

## Confirmed findings

- **D: transporting code works**. A program running in UCM serialized a function value (`Text -> Spec3`) and the code it depends on (3 definitions). In another codebase (without that function's definition), `Value.load` first returned one missing definition, and after loading the code with `Code.cache_`, the function could be executed. The same held when executed as a compiled `.uc`, and the UCM codebase was not needed (about 0.05 seconds).
- **D: beware of the serialization version**. `Code.serialize_v3` fails with `could not serialize foreign operation` when the dependent code contains some builtins (foreign operations; confirmed examples are `Char_Class_not` (`Text.split`), `Text_toUtf8`, `Bytes_toBase16`). **`Code.serialize 4` (the form that specifies the version) succeeds**. 83 definitions (about 36KB) using `Text.split`, `toUtf8`, `toBase16`, hash, and `Map` were serialized, and loaded and executed in another codebase without the definitions (the result's SHA-256 matched `shasum`). The consumer compiled to `.uc` also worked without UCM (about 0.07 seconds).
- **C: compile can handle any builtin**. A program using the same `Text.split`, `toUtf8`, `toBase16`, hash, and `Map` as above could be `compile`d, and the `.uc` (about 133KB) ran in about 0.07 seconds. The compile itself is about 0.5 seconds.
- **Starting the UCM process**: That a Unison program starts UCM as a child process and reads stdout was confirmed to work.

## Comparison of D and C (real-scale measurement)

The function to evaluate uses `@unison/json` (parse and `Decoder`) and `@unison/http` (`HttpRequest` and `Headers`). The dependent code is 289 definitions. macOS arm64, UCM `release/2.0.2`.

| Item | D (load code) | C (compile `.uc`) |
| --- | --- | --- |
| Preparation in UCM (typecheck and code creation) | about 3.0 seconds (including closure collection and serialization) | about 1.6 seconds for compile |
| Artifact size | bundle about 140KB (consumer program about 44KB) | `.uc` about 660KB |
| Evaluation startup | 0.11 seconds (loading the bundle and one evaluation. Including process start) | 0.13 seconds (one evaluation. Per process) |
| 1000 evaluations | 0.15 seconds (about 40 μs each. Within the same process) | 0.16 seconds (within the same process. If processes are separated, 0.13 seconds × 1000) |
| Type checking | The type to load is declared by the caller and is not checked at run time (below) | The whole program is typechecked |
| Across UCM versions | A bundle made by 2.0.2 could be loaded and run by 2.0.1 | A 2.0.2 `.uc` cannot be run by 2.0.1 (rejected if the version differs) |

- As the number of definitions grows, the bundle grows roughly linearly (about 36KB for 83, about 140KB for 289; about 0.5KB per definition). The time for thousands of definitions has not been measured.
- With C, the per-process startup (about 0.13 seconds) is incurred once per target. Multiple targets must be evaluated together in one process (batch). With D, loading happens once and the per-evaluation cost is small.
- **Type safety of D**: Even when the type to load was declared as a type different from the actual one, `Value.load` succeeded and returned a wrong value (declared as `Nat`, read a `TSpec`, and `18446744073709551615` was returned). A type mix-up is not detected at run time. As a countermeasure, the bundle must include a hash or version mark of the expected type and it must be checked before loading.
- **Version pinning for C**: A `.uc` can be run only by the UCM version that compiled it. This fits the policy of pinning the UCM version ([pinning the cantor-build version](../../spec/build-sources/settings.md#pinning-the-cantor-build-version)).
- **Version compatibility for D**: Serialization (`Code.serialize 4`) was compatible between 2.0.1 and 2.0.2. Compatibility across major versions is unconfirmed.

## Recommended structure

**Make D (load code) the main approach, and use UCM as a compiler that creates code**. C is the alternative if a problem is found with D.

```text
sources (BUILD.u, rule libraries)
  ↓ typecheck with UCM, serialize the code of the definition closure (cached by definition hash and UCM version)
code bundle (Code.serialize 4)
  ↓ the build tool's process loads it with Code.cache_ (no UCM)
evaluate in the process (Provider values are passed between targets, still typed)
```

- Evaluation is done inside the build tool's process. It is not split into a separate process. This matches the implicit assumption of the spec ([`Build` ability](../../spec/language-rules/typed-unison-rules.md)) that plan construction is inside the build tool.
- UCM is used only to create the bundle when the sources change (about 3 seconds, cacheable). It is not used for each evaluation.
- Because the bundle is made by definition hash, the cache key can be "the hash of that target's definition closure". Changes to unrelated definitions do not invalidate the cache.
- The `Build` ability handler is held on the build tool side. Recording the read set is done by the handler.
- Dynamic expansion makes the expansion function a bundle and loads it in the same way.
- To avoid type mix-ups, the bundle includes a mark of the expected type, which is checked before loading.

## Unconfirmed items and concerns

- **Scale of D**: The bundle size, and the time and memory of `Code.cache_`, for thousands of definitions are unmeasured (about 0.05 seconds for 289).
- **Type mark for D**: The method of including a mark of the expected type in the bundle and checking it before loading is not implemented (only the demonstration of the type mix-up).
- **Version compatibility for D**: Serialization compatibility across major versions is unconfirmed (2.0.1 and 2.0.2 are compatible).
- **Unit when C is the alternative**: A `.uc` is a whole program. Compiling per package would duplicate the rule library code.
- **Codebase management**: Creating a bundle needs a codebase (project) containing the rule libraries. The location and version pinning (the relation to Unison Share) relate to the open questions in [obtaining rule libraries](../../spec/build-sources/rule-libraries.md).
- **How to pass evaluation inputs**: How to pass the target name, the configuration, and the contents of files to be read. With D, they can be passed as function arguments.
- **Inputs to bundle creation**: Which definitions UCM takes as the bundle's starting points from the `BUILD.u` source (per target or per package).
- **Details of approach E and `ucm mcp` evaluation**: Unmeasured.
