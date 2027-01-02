# Standard shell tool bundle

Corresponding spec: [standard shell tool bundle](../../spec/hermeticity/network-fetch.md#standard-shell-tool-bundle). Implementation: `cantor.dsl.shellTools` (`packages/cantor-api/89_dsl_tools.u`), `packages/cantor-internal/59_shell_bundle.u`. Test: e2e `shell-tools` (slow).

## Contents

| Part | Source | Note |
| --- | --- | --- |
| `bin/bash`, `bin/sh` | [robxu9/bash-static](https://github.com/robxu9/bash-static), a single binary per platform | third-party build; the publisher gives no checksum, so the pin is the one `mise lock` computed |
| `bin/coreutils` and the command names linking to it | [uutils/coreutils](https://github.com/uutils/coreutils) 0.12.0 release archive | 0.13.0 has no macOS build |
| `bin/` `awk`, `find`, `gawk`, `grep`, `gzip`, `sed`, `tar`, `unxz`, `xargs`, `xz`, `xzcat`, and `lib/` | [conda-forge](https://conda-forge.org) packages: GNU findutils, gawk, grep, gzip, sed, tar, and xz, with their dependencies | third-party builds of the GNU sources; uutils publishes some of these only as `.tar.xz`, which a cold worker cannot unpack, and no `tar` |

The coreutils command names are the list `cantor.internal.shellBundle.commands`, the package commands `cantor.internal.shellBundle.packageCommands`; both are the same on every platform. The shell scripts of the packages (`egrep`, `gunzip` and similar) are not taken, since they name a host shell.

GNU make (`bin/make`, conda-forge) is added where `mise.lock` pins `"conda:make"`; it is optional, and a repository without the pin gets the same bundle as before.

bash and coreutils are static on Linux. The GNU tools are linked dynamically: the libraries of the packages by paths relative to the programs, and libc from the base environment (the packages ask for glibc 2.17 or later). On macOS two `ncurses` libraries, which `gawk` loads, name the directory they were built in (conda rewrites it at installation, which needs re-signing); `sh` sets `DYLD_FALLBACK_LIBRARY_PATH` to the bundle's `lib/` so that they are found by name. A command of the bundle run without `sh` has to set it itself, and it is dropped by the system's protected programs (`/bin/sh`, `/usr/bin/env`).

## Pins

The repository pins the tools in `mise.toml`, and `mise lock --platform macos-arm64,linux-arm64,linux-x64` records the URLs and checksums, those of the conda dependencies included:

```toml
[tools]
"conda:findutils" = "4.10.0"
"conda:gawk" = "5.4.2"
"conda:grep" = "3.12"
"conda:gzip" = "1.14"
"conda:make" = "4.4.1"   # optional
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

mise is not run by cantor. `shellTools` reads `mise.lock` (`cantor.mise.locked`, `cantor.mise.lockedConda`); a missing entry is an error.

## Assembly

One built-in fetch per file (about twenty) and `shell-tools`, whose Action has the command `cantor:shell-bundle <shell> <coreutils> <package>...`. The worker runs it in its own process (gzip, zstd, zip and tar are read in Unison; a `.conda` package is a stored zip holding `pkg-*.tar.zst`), so a worker with no shell, extractor or cache can do it. The output is a tree, consumed like any input: its digest is in the Action key.

The worker sets `PWD` for every Action: this bash looks an unknown working directory up through the parent directories, which the macOS profile does not let it read.

## Use

The root `BUILD.u` returns the specs of `shellTools config here`; other packages name the tree `cantor.dsl.rootTools` (`//:shell-tools`). `sh tools "script"` runs the bundle's shell with its `bin` as `PATH`, `copy` uses its `cp`, and `tool tools "name"` is the path of one command. All declare the tree as an input. A host-pinned Action (`onHost`) needs a bundle of the host's platform, which a build for another platform does not get from `rootTools`.

A `TargetSpec` written out by hand gets the same from `cantor.dsl.withTools tools spec`: where its action or test runs a command of the bundle (`./shell-tools/bin/…` for `rootTools`), the tree is added to its inputs and dependencies and `bin/` becomes its `PATH`; other specs are unchanged.

The e2e runner assembles the bundle once per run and copies that store into each case marked `seeded` (`tools/test/e2e.sh`); assembling it takes a few seconds per store.

`CANTOR_FETCH_CACHE` names a directory of downloaded files by SHA-256 that stores on one machine share; a file taken from it is verified like a download. The e2e tests keep one in the user's cache, so they need the network only the first time.

## Not yet

`sh`, `copy`, the Python application rule, external discovery processes and the e2e targets use the bundle. An Action sees no host command unless it requires `host-shell` or `host-commands` ([sandbox](sandbox.md#host-commands)). Compressing with the bundle's `tar` and `system()` of its `awk` need `host-shell`. These declare one:

- The compilation of the Rust rules: no hermetic linker exists yet (cantor-6kgp).
- `host-shell`: scripts run by their `#!/bin/sh` line (`hello-modes`), and the e2e cases `shell-tools` and `shell-tools-linux` (compression).
- Tests that run host commands: the `host-os` Action of `hello-linux` (it runs on the macOS host, and the bundle is built for the target platform), the engine's unit tests (they call the engine directly and have no way to fetch the bundle), the shell scripts under `tools/test/`, the Rust fixtures, and the cross-platform part of `tools/test/external_broker_test.sh` (its stand-in worker cannot run the bundle of the other platform).
