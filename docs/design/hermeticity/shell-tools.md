# Standard shell tool bundle

Corresponding spec: [standard shell tool bundle](../../spec/hermeticity/network-fetch.md#standard-shell-tool-bundle). Implementation: `cantor.dsl.shellTools` (`packages/cantor-api/89_dsl_tools.u`), `packages/cantor-internal/59_shell_bundle.u`. Test: e2e `shell-tools` (slow).

## Contents

| Part | Source | Note |
| --- | --- | --- |
| `bin/bash`, `bin/sh` | [robxu9/bash-static](https://github.com/robxu9/bash-static), a single binary per platform | third-party build; the publisher gives no checksum, so the pin is the one `mise lock` computed |
| `bin/coreutils` and the command names linking to it | [uutils/coreutils](https://github.com/uutils/coreutils) 0.12.0 release archive | 0.13.0 has no macOS build |

The command names are the list `cantor.internal.shellBundle.commands`, the same on every platform. `grep`, `sed`, `awk`, `find` and `tar` are not coreutils and are not in the bundle.

On Linux both are static. On macOS they link the system libraries of the base environment.

## Pins

The repository pins the two tools in `mise.toml`, and `mise lock --platform macos-arm64,linux-arm64,linux-x64` records the URLs and checksums:

```toml
[tools."github:robxu9/bash-static"]
version = "5.2.015-1.2.3-2"

[tools."github:uutils/coreutils"]
version = "0.12.0"

# Linux: the static (musl) builds, which do not depend on the worker's C library
[tools."github:uutils/coreutils".platforms]
linux-x64 = { asset_pattern = "coreutils-*-x86_64-unknown-linux-musl.tar.gz" }
linux-arm64 = { asset_pattern = "coreutils-*-aarch64-unknown-linux-musl.tar.gz" }
```

mise is not run by cantor. `shellTools` reads `mise.lock`; a missing entry is an error.

## Assembly

Three targets: two built-in fetches and `shell-tools`, whose Action has the command `cantor:shell-bundle <shell> <archive>`. The worker runs it in its own process (gzip and tar are read in Unison), so a worker with no shell, extractor or cache can do it. The output is a tree, consumed like any input: its digest is in the Action key.

The worker sets `PWD` for every Action: this bash looks an unknown working directory up through the parent directories, which the macOS profile does not let it read.

## Use

The root `BUILD.u` returns the specs of `shellTools config here`; other packages name the tree `cantor.dsl.rootTools` (`//:shell-tools`). `sh tools "script"` runs the bundle's shell with its `bin` as `PATH`, `copy` uses its `cp`, and `tool tools "name"` is the path of one command. All declare the tree as an input. A host-pinned Action (`onHost`) needs a bundle of the host's platform, which a build for another platform does not get from `rootTools`.

`CANTOR_FETCH_CACHE` names a directory of downloaded files by SHA-256 that stores on one machine share; a file taken from it is verified like a download. The e2e tests keep one in the user's cache, so they need the network only the first time.

## Not yet

`sh`, `copy` and the Python application rule use the bundle. Many e2e targets, the Rust rules and the engine's unit tests still run host commands, and the sandboxes still show them (cantor-ccvd). With the macOS profile, `(deny process-exec (subpath "/bin") (subpath "/usr/bin"))` was checked by hand to stop the bundle's shell from running host commands.
