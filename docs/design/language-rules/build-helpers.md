# Helpers that make a BUILD.u short

Implementation: `src/13_dsl.u` (`cantor.dsl.*`). Checked by the e2e case `hello-dsl`, whose three packages are the ones of `hello-basic`, `hello-test` and `hello-parallel` written with the helpers: the output of every step is the same as that of the original case.

The helpers are ordinary library functions that build the same `TargetSpec` / `ActionSpec` values as writing them out (the engine knows nothing about them), so a rule library can define its own in the same way. They exist because a `BUILD.u` is the first thing a user sees: spelling out a `TargetSpec` costs 15 lines per target.

## The vocabulary

| | |
| --- | --- |
| `here`, `package "hello"` | the package a BUILD.u belongs to (a value to pass to `target` and `src`); `here` is appended by the frontend to the file it compiles (at the end, so that line numbers do not change), `package` names one explicitly |
| `targets = targetsOf [a, b]` | the `targets` of a BUILD.u when it is just a list |
| `fetch here "n" url sha "file"`, `locked here "n" "aqua:o/t" "file"`, `lockedFile here "n" "aqua:o/t" "file"` | a pinned download, an executable tool or a non-executable archive pinned by `mise.lock` (`src/89_dsl_tools.u`, which needs `88_fetch.u`). `lockedOn` / `lockedFileOn` take a platform before `here`, for a BUILD.u that selects the entry with `Configuration.platform` |
| `function here "n" f input` | a pure `Text -> [Text]` Action: it reads `input` as Text and writes the returned lines to `out` (`src/89_dsl_tools.u`) |
| `target p "name" cmd` | the target `//hello:name` that runs `cmd`; the dependencies come from the inputs, the default outputs are the declared outputs |
| `sh "script"`, `cmd [argv]` | the command (shell script or argv) |
| `copy (src p "in.txt") "out.txt"` | `/bin/cp`, with the input and the output |
| `\|> needs other "path"` | an input that is an output of another target (and the dependency) |
| `\|> reads "name" ref`, `src p "file"` | an input under a name; a source file of the package |
| `\|> out "path"` | a declared (and default) output |
| `\|> after other` | a dependency that no input implies |
| `\|> env "K" "V"`, `timeout n`, `network` | environment, time limit, network policy (defaults: none, 60 s, off) |
| `\|> onHost` | build-tool host platform and base environment instead of the configuration's target |
| `\|> testedBy testCmd`, `outputOf p "name" "path"` | the test of the target, which takes the target's outputs |

## Before and after

`hello-basic` (3 targets), `hello-parallel` (3 targets, a diamond), `hello-test` (4 targets, 3 tests):

| package | lines written out | lines with the helpers |
| --- | --- | --- |
| hello (greeting, shout, other) | 53 | 12 |
| p (a, b, c) | 53 | 8 |
| t (pass, fail, broken, lib; tests) | 89 | 21 |
| tc (jq pinned by mise.lock, one use) | 35 | 15 |

```unison
greeting = target here "greeting" (copy (src here "input.txt") "greeting.txt")
shout =
  target here "shout"
    (sh "/usr/bin/tr a-z A-Z < greeting.txt > shout.txt" |> needs greeting "greeting.txt" |> out "shout.txt")
targets = targetsOf [greeting, shout]
```

The user-facing description is [Writing a BUILD.u](../../guide/build-files.md).

## Function declarations

`cantor.fn.action` stores both the function value and the digest of its serialized envelope in the plan-only `FunctionAction` constructor. This keeps `BUILD.u` evaluation pure and lets instantiation-cache hits retain enough information to publish into the currently selected execution store. The engine publishes only the selected dependency closure, deduplicated by the pure declaration digest. Since collecting serialized code needs IO, that declaration digest is not the executable object reference: publication replaces it with the content digest of the one packed value-plus-closure object. An existing packed object is the durable completion record. Dynamic expansions and test Actions use the same publication boundary. Query-only operations inspect the declaration without publishing it.

The first vertical slice keeps `cantor.fn.action : (Text -> [Text]) -> ArtifactRef -> ActionSpec`, `fnAction f a`, and `function pkg name f a`; the replacement byte-file ABI below is decided in `cantor-hpvk` and implemented by `cantor-mvu1`.

### Decided byte-file ABI

```unison
cantor.fn.action :
  (Map Text Bytes -> Either Text (Map Text Bytes))
  -> [(Text, cantor.ArtifactRef)]
  -> [Text]
  -> Text
  -> cantor.ActionSpec

cantor.dsl.fnAction :
  (Map Text Bytes -> Either Text (Map Text Bytes))
  -> [(Text, cantor.ArtifactRef)]
  -> [Text]
  -> cantor.ActionSpec

cantor.dsl.function :
  cantor.dsl.Pkg
  -> Text
  -> (Map Text Bytes -> Either Text (Map Text Bytes))
  -> [(Text, cantor.ArtifactRef)]
  -> [Text]
  -> cantor.TargetSpec
```

The list of input path/reference pairs fixes the paths visible to the function, and the output list declares them before execution. `Right outputs` succeeds only if every declared output has an entry; missing entries fail, and entries outside that set are ignored. `Left message` is value-level failure with `message` on diagnostic stderr and no successful outputs. These are regular-file bytes; typed values are decoded by ordinary wrapper functions rather than by making the core Action ABI generic. Directory inputs, executable outputs, symlinks, and streaming are not part of this ABI.

The function code does not choose the runtime identity: BUILD declarations are pure. Publication/resolution injects the identity of the detected UCM runtime, the code and value codecs, the ABI, and the Cantor executor into the erased argv. The mapping to the Action key and worker check is specified in [Function Actions](../execution/action-spec.md#function-actions-implementation).

## What is still boilerplate, and ideas

- The two `use` lines (`use lib.base` is needed for the base library; a prelude that imports both is possible).
- Rule-library level helpers (fetch + extract a toolchain, a tree of outputs, `cargo_workspace` of cantor-3ii) belong in libraries, written on top of these.
- Layout pitfall: an argument of `target` on the line after `shout = target p "shout"` does not parse; start a new line after `=`.
