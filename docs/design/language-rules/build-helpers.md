# Helpers that make a BUILD.u short

Implementation: `src/13_dsl.u` (`cantor.dsl.*`). Checked by the e2e case `hello-dsl`, whose three packages are the ones of `hello-basic`, `hello-test` and `hello-parallel` written with the helpers: the output of every step is the same as that of the original case.

The helpers are ordinary library functions that build the same `TargetSpec` / `ActionSpec` values as writing them out (the engine knows nothing about them), so a rule library can define its own in the same way. They exist because a `BUILD.u` is the first thing a user sees: spelling out a `TargetSpec` costs 15 lines per target.

## The vocabulary

| | |
| --- | --- |
| `here`, `package "hello"` | the package a BUILD.u belongs to (a value to pass to `target` and `src`); `here` is appended by the frontend to the file it compiles (at the end, so that line numbers do not change), `package` names one explicitly |
| `targets = targetsOf [a, b]` | the `targets` of a BUILD.u when it is just a list |
| `fetch here "n" url sha "file"`, `locked here "n" "aqua:o/t" "file"` | a pinned download, a tool pinned by `mise.lock` (`src/89_dsl_tools.u`, which needs `88_fetch.u`) |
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

`cantor.fn.action` stores both the function value and the digest of its serialized envelope in the plan-only `FunctionAction` constructor. This keeps `BUILD.u` evaluation pure and lets instantiation-cache hits retain enough information to publish into the currently selected execution store. The engine publishes only the selected dependency closure, deduplicated by envelope digest, and erases each declaration to the ordinary data Action `['cantor:fn', digest]` before input resolution and broker dispatch. Code definitions are written before the envelope; an envelope already present in the remote store is the durable completion record, so later builds do not walk or upload the closure again. Dynamic expansions and test Actions use the same publication boundary. Query-only operations inspect the declaration without publishing it.

## What is still boilerplate, and ideas

- The two `use` lines (`use lib.base` is needed for the base library; a prelude that imports both is possible).
- Rule-library level helpers (fetch + extract a toolchain, a tree of outputs, `cargo_workspace` of cantor-3ii) belong in libraries, written on top of these.
- Layout pitfall: an argument of `target` on the line after `shout = target p "shout"` does not parse; start a new line after `=`.
