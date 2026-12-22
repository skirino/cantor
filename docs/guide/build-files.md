# Writing a BUILD.u

A package is a directory with a `BUILD.u`. It is a Unison file that lists the targets of the package; `cantor build //hello:shout` builds one of them. The helpers below are ordinary functions (`src/13_dsl.u`, `src/89_dsl_tools.u`, design: [build helpers](../design/language-rules/build-helpers.md)): nothing in them is special to the engine, and you can always write a `TargetSpec` out by hand.

## A first package

`hello/BUILD.u`, with `hello/input.txt` next to it:

```unison
use lib.base
use cantor.dsl

greeting = target here "greeting" (copy (src here "input.txt") "greeting.txt")

shout = target here "shout" (sh "/usr/bin/tr a-z A-Z < greeting.txt > shout.txt" |> needs greeting "greeting.txt" |> out "shout.txt")

targets = targetsOf [greeting, shout]
```

- `here` is the package of this file (`hello`); the label of the first target is `//hello:greeting`.
- A target runs a command in a sandbox. It sees only what you gave it: `src here "input.txt"` is a file of the package, `needs greeting "greeting.txt"` is an output of another target (and makes `shout` depend on `greeting`). It may write only the outputs you declared with `out`.
- The result of a target is cached by its command and the content of its inputs; `cantor build` prints `[ran]` or `[cached]` per target, and the declared outputs are copied to `cantor-out/hello/shout/`.

## The vocabulary

| | |
| --- | --- |
| `target here "name" cmd` | a target running `cmd` |
| `sh "script"`, `cmd ["prog", "arg"]` | the command: a shell script or a program with arguments |
| `copy ref "out"` | copy an input to an output |
| `\|> out "path"` | declare an output (also what `cantor-out/` gets) |
| `src here "file"` | a file of the package as an input; `\|> reads "name" ref` puts any input under a name |
| `\|> needs other "path"` | an output of another target as an input of the same name |
| `\|> after other` | run after another target without using its outputs |
| `\|> env "K" "V"`, `\|> timeout 120`, `\|> network` | environment variable, time limit in seconds (default 60), network access (default none) |
| `\|> onHost` | run on the build-tool host instead of the configuration's target (for proc-macros, build scripts, and other build-time tools) |
| `\|> testedBy testCmd` | a test: `cantor test //pkg:name` runs `testCmd` (use `outputOf here "name" "path"` for the target's outputs) |
| `fetch here "name" url sha256 "file"` | a file downloaded and checked against its SHA-256 |
| `locked here "name" "aqua:owner/tool" "file"` | a tool pinned by `mise.lock` (see below), downloaded as an executable |
| `lockedFile here "name" "aqua:owner/tool" "file"` | a non-executable file such as an archive pinned by `mise.lock` |
| `lockedOn platform ...`, `lockedFileOn platform ...` | either form with the `mise.lock` platform selected explicitly, normally from `Configuration.platform` |
| `targets = targetsOf [a, b]` | the targets of the package |

## Tests

```unison
pass =
  target here "pass"
    (copy (src here "pass.sh") "prog.sh" |> testedBy (sh "/bin/sh prog.sh" |> reads "prog.sh" (outputOf here "pass" "prog.sh")))
```

`cantor test //t:pass` builds `prog.sh`, then runs the test command; the exit status is the result of the test, and a passing test is cached.

## Fetched tools

Pin a tool with `mise lock --platform macos-arm64,linux-x64` (a `mise.lock` at the root of the repository records a URL and a SHA-256 per platform), then:

```unison
jq : '{cantor.Build} cantor.TargetSpec
jq = do locked here "jq" "aqua:jqlang/jq" "jq"

version : '{cantor.Build} cantor.TargetSpec
version = do target here "version" (sh "./jq -r .version data.json > version.txt" |> needs (jq()) "jq" |> reads "data.json" (src here "data.json") |> out "version.txt")

targets _ = [jq(), version()]
```

Targets that read the lockfile are `'{cantor.Build}` computations (a `Build` operation reads a file of the repository, and the read is recorded, so editing `mise.lock` rebuilds what depends on it).

Use `lockedFile` for an archive rather than marking the archive itself executable. An ordinary non-network Action can then extract it into an ArtifactTree:

```unison
uvArchive : Text -> '{cantor.Build} cantor.TargetSpec
uvArchive platform = do lockedFileOn platform here "uv-archive" "aqua:astral-sh/uv" "uv.tar.gz"

uvTool : cantor.TargetSpec -> cantor.TargetSpec
uvTool archive =
  target here "uv-tool"
    (sh "/bin/mkdir -p uv && /usr/bin/tar -xzf uv.tar.gz -C uv --strip-components 1"
      |> needs archive "uv.tar.gz" |> out "uv")

targets config =
  archive = uvArchive (Configuration.platform config)
  [archive(), uvTool archive()]
```

The complete `test/e2e/python-uv-env` rule uses this pattern to run `uv sync --locked` into an exact managed CPython prefix. It publishes that prefix, including Python and locked packages, without retaining uv's cache or depending on a host interpreter.

## Pitfalls

- Start the arguments of a long `target` on a new line after the `=`; an argument on a line of its own after `shout = target here "shout"` does not parse:

  ```unison
  shout =
    target here "shout"
      (sh "..." |> needs greeting "greeting.txt")
  ```
- `where`, `use`, `do`, `let`, `type`, `ability` are keywords: they cannot be the name of a target value.
- The helpers run no code at build time: the command is data, and it runs in the sandbox, not in your BUILD.u.
