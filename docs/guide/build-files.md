# Writing a BUILD.u

A package is a directory with a `BUILD.u`. It is a Unison file that lists the targets of the package; `cantor build //hello:shout` builds one of them. The helpers below are ordinary functions (`packages/cantor-api/13_dsl.u`, `packages/cantor-api/89_dsl_tools.u`, design: [build helpers](../design/language-rules/build-helpers.md)): nothing in them is special to the engine, and you can always write a `TargetSpec` out by hand.

## The shell and the coreutils

Commands run with tools that are inputs of the build, not with what happens to be on the machine. The standard shell tool bundle (`sh`, `bash`, the coreutils commands, and GNU `grep`, `sed`, `gawk`, `find`, `xargs`, `tar`, `gzip`, `xz`) is pinned by the repository. Add the tools to `mise.toml` and run `mise lock --platform macos-arm64,linux-arm64,linux-x64`:

```toml
[tools]
"conda:findutils" = "4.10.0"
"conda:gawk" = "5.4.2"
"conda:grep" = "3.12"
"conda:gzip" = "1.14"
"conda:sed" = "4.10"
"conda:tar" = "1.35"
"conda:xz" = "5.8.5"

[tools."github:robxu9/bash-static"]
version = "5.2.015-1.2.3-2"

[tools."github:uutils/coreutils"]
version = "0.12.0"

# Linux: the static (musl) builds, which do not depend on the worker's C library
[tools."github:uutils/coreutils".platforms]
linux-x64 = { asset_pattern = "coreutils-*-x86_64-unknown-linux-musl.tar.gz" }
linux-arm64 = { asset_pattern = "coreutils-*-aarch64-unknown-linux-musl.tar.gz" }
```

and return the bundle's targets from the `BUILD.u` at the root of the repository:

```unison
use lib.base
use cantor.dsl

targets : cantor.Configuration ->{cantor.Build} [cantor.TargetSpec]
targets config = match cantor.dsl.shellTools config here with (specs, _) -> specs
```

The other packages name it `rootTools`.

## A first package

`hello/BUILD.u`, with `hello/input.txt` next to it:

```unison
use lib.base
use cantor.dsl

greeting = target here "greeting" (copy rootTools here (src here "input.txt") "greeting.txt")

shout = target here "shout" (sh rootTools "tr a-z A-Z < hello/greeting.txt > hello/shout.txt" |> needs greeting "greeting.txt" |> outFile "shout.txt")

targets = targetsOf [greeting, shout]
```

- `here` is the package of this file (`hello`); the label of the first target is `//hello:greeting`.
- A target runs a command in a sparse sandbox. It sees only declared inputs at canonical repository-relative paths: `src here "input.txt"` appears as `hello/input.txt`, and `needs greeting "greeting.txt"` makes `hello/greeting.txt` available (and makes `shout` depend on `greeting`). Commands use those full paths. Output declarations are package-relative (`shout.txt`), so the command writes `hello/shout.txt`; declare a regular file with `outFile` or a directory tree with `outTree`. There is no option to place an input under another name—use an alias target (below) for exceptional rebinding.
- The result of a target is cached by its command and the content of its inputs; `cantor build` prints `[ran]` or `[cached]` per target, and the declared outputs are copied to `cantor-out/hello/shout/`.

## The vocabulary

| | |
| --- | --- |
| `target here "name" cmd` | a target running `cmd` |
| `sh rootTools "script"` | a script of the bundle's shell, with the bundle's commands as its `PATH` |
| `cmd ["prog", "arg"]`, `tool rootTools "name"` | a program with arguments; the path of a command of the bundle |
| `copy rootTools here ref "out"` | copy an input to an output |
| `\|> outFile "path"`, `\|> outTree "path"` | declare a package-relative regular-file or tree output (also what `cantor-out/` gets); the actual kind must match |
| `src here "file"` | a file of the package as an input; `\|> reads ref` adds any Artifact without renaming it |
| `\|> needs other "path"` | a complete output of another target as an input at its canonical path |
| `fileSubpath ref "file"`, `treeSubpath ref "dir"` | a declared file or directory inside a tree input, at the base root plus the tree-relative path |
| `alias here "name" ref`, `aliasAs here "name" "path" ref` | rebind a file/tree/subpath at a package-owned path without a copy Action |
| `\|> after other` | run after another target without using its outputs |
| `\|> env "K" "V"`, `\|> timeout 120`, `\|> network` | environment variable, time limit in seconds (default 60), network access (default none) |
| `\|> onHost` | run on the build-tool host instead of the configuration's target (for proc-macros, build scripts, and other build-time tools) |
| `\|> requires "x86-64-v3"` | run only on a worker that provides it (instruction-set levels and features of `linux-x86_64`; for other platforms, leave it out according to `Configuration.platform`) |
| `\|> requires "host-shell"` | let the command run `/bin/sh` of the worker's host: for a script with a `#!/bin/sh` line, and for programs that call `system()`, `tar -czf` among them |
| `\|> requires "host-commands"` | let the command run any program of the worker's host. Without either, only programs among the inputs run. What the host provides is not identified, so results may differ between workers |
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
    (copy rootTools here (src here "pass.sh") "prog.sh" |> testedBy (sh rootTools "sh t/prog.sh" |> reads (outputOf here "pass" "prog.sh")))
```

In package `t`, `cantor test //t:pass` builds `prog.sh`, then runs the test command against its canonical input `t/prog.sh`; the exit status is the result of the test, and a passing test is cached.

## Fetched tools

Pin a tool with `mise lock --platform macos-arm64,linux-x64` (a `mise.lock` at the root of the repository records a URL and a SHA-256 per platform), then, in package `tc`:

```unison
jq : '{cantor.Build} cantor.TargetSpec
jq = do locked here "jq" "aqua:jqlang/jq" "jq"

version : '{cantor.Build} cantor.TargetSpec
version = do target here "version" (sh rootTools "./tc/jq -r .version tc/data.json > tc/version.txt" |> needs (jq()) "jq" |> reads (src here "data.json") |> outFile "version.txt")

targets _ = [jq(), version()]
```

Targets that read the lockfile are `'{cantor.Build}` computations (a `Build` operation reads a file of the repository, and the read is recorded, so editing `mise.lock` rebuilds what depends on it).

Use `lockedFile` for an archive rather than marking the archive itself executable. An ordinary non-network Action can then extract it into an ArtifactTree. In package `python`, both the archive and new tree have canonical package-qualified paths:

```unison
uvArchive : Text -> '{cantor.Build} cantor.TargetSpec
uvArchive platform = do lockedFileOn platform here "uv-archive" "aqua:astral-sh/uv" "uv.tar.gz"

uvTool : cantor.TargetSpec -> cantor.TargetSpec
uvTool archive =
  target here "uv-tool"
    (sh rootTools "mkdir -p python/uv && tar -xzf python/uv.tar.gz -C python/uv --strip-components 1"
      |> needs archive "uv.tar.gz" |> outTree "uv")

targets config =
  archive = uvArchive (Configuration.platform config)
  [archive(), uvTool archive()]
```

The complete `test/e2e/python-uv-env` rule uses this pattern to run `uv sync --locked` into an exact managed CPython prefix. It publishes that prefix, including Python and locked packages, without retaining uv's cache or depending on a host interpreter.

## Sharing functions between BUILD.u files

A function that several packages use goes into a rule library of the repository: a directory of `*.u` files that `cantor.toml` names under `[libs]`.

`rules/text/text.u`:

```unison
use lib.base
use cantor.dsl

myrules.upper : cantor.ArtifactRef -> cantor.dsl.Pkg -> Text -> Text -> cantor.TargetSpec
myrules.upper tools pkg name file =
  input = src pkg file
  output = name ++ ".txt"
  script =
    "tr a-z A-Z < " ++ cantor.ArtifactRef.canonicalPath input
      ++ " > " ++ cantor.ArtifactRef.canonicalPath (outputOf pkg name output)
  target pkg name (sh tools script |> reads input |> outFile output)
```

`cantor.toml`:

```toml
[libs]
"text" = "path:rules/text"
```

and in `hello/BUILD.u`, with no `use` for the library:

```unison
use lib.base
use cantor.dsl

targets = targetsOf [myrules.upper rootTools here "loud" "input.txt"]
```

- `here` is the package of a `BUILD.u`, so a library cannot use it for its caller: take the package as an argument, and the tools as well so that the caller chooses them.
- The names are the ones the library defines (`myrules.upper`), not the name of the `[libs]` entry or of the directory. Give them a prefix of your own.
- The files directly in the directory are loaded, in name order; `_tests.u` files and subdirectories are not.
- The directory must be inside the repository. No hash is pinned: an edit takes effect in the next build.
- A library that uses another library of the repository names that library's `[libs]` entry in a `package.toml` next to its files (`deps = ["words"]`), and `[libs]` lists both. A missing `deps` line may go unnoticed, because a library is compiled against the whole environment.

For libraries published on Unison Share, see [settings](settings.md).

## Pitfalls

- Start the arguments of a long `target` on a new line after the `=`; an argument on a line of its own after `shout = target here "shout"` does not parse:

  ```unison
  shout =
    target here "shout"
      (sh rootTools "..." |> needs greeting "greeting.txt")
  ```
- `where`, `use`, `do`, `let`, `type`, `ability` are keywords: they cannot be the name of a target value.
- The helpers run no code at build time: the command is data, and it runs in the sandbox, not in your BUILD.u.
- Do not give secrets (tokens, passwords) to an Action, in `env`, the command or a URL: they become part of the key and of what is stored in the shared cache. `fetch` takes no credentials.

## The Python, Rust and C rules

The rules of a language are libraries on [Unison Share](https://share.unison-lang.org/@skirino), released apart from cantor. A repository lists those it uses in `cantor.toml`, with the complete hash of each release. These are the releases of 0.1.0:

```toml
[libs]
"@skirino/cantor-python-types/releases/0.1.0" = "#rgsgl1o8te9f6lobq5udsg8hmgr38qc8pejpldc74a43f9k7ain80q639l01c1rabb83ru7digk4clmlrklhbt7l17k5kt77hvk7e78"
"@skirino/cantor-python-rules/releases/0.1.0" = "#m6iue31pimse74abljhroe93ana4046j40gghln4h320atfu4it8kh32rdjta3nrel5q8ogu3hl8h0j93vjo5gigc8uqp36ge5klekg"
"@skirino/cantor-rust-types/releases/0.1.0" = "#9crbon4jcu8vmpdgmkormjdjav73t1lkc3ve7ir4s1pblg5ugjqm4ffbpl0ij6i36i199l9bfvunoapl75rog0rrnsc5fbvpagt0h20"
"@skirino/cantor-rust-rules/releases/0.1.0" = "#gsob90oocgc3utfegot3ugm39514lrq984dibjttii8df4t08bt6lirole959kjum538qim8ah5qb92l69nt01c2evhn1q98sojk2b0"
"@skirino/cantor-cc-rules/releases/0.1.0" = "#q39eqh91no9hq225qcej87jru45mdn68l693lkj1esva75fusie35481pukgs6405n9g4unj9auok38unr6frs1gataia8fifi18870"
```

Keep only the ones you use: the Python and Rust rules need their `-types` library too.

The C and Rust rules of 0.1.0 compile and link with the compiler of the worker's host. Those of the repository today take a toolchain that `mise.lock` pins (`"zig"`, and `"conda:make"` for make) and need the cantor of the same revision; they are not released yet:

```unison
(ccSpecs, cc) = cantor.cc.toolchain rootTools here "cc" (cantor.Configuration.platform config)
-- cantor.cc.sh rootTools cc "..."
-- cantor.rust.binary rootTools here "hello" rust cc "2024" (src here "main.rs") [] None
-- cantor.rust.cargo rootTools rust cc shim "..."
``` The toolchain and the sources stay yours; the rules are functions that a `BUILD.u` calls ([build helpers](../design/language-rules/build-helpers.md)).
