# Spike: zig as a declared C/C++ toolchain and linker

Issue: cantor-h2e4. 2027-01-02. zig 0.17.1, cantor 0.1.0, macOS 26.5.1 arm64 (load average about 5), Linux arm64 as the container worker on the same machine, Rust 1.100.1.

## Result

**Go** for C, C++ and as the linker of Rust, for Linux targets (glibc and musl) and for macOS programs that need no framework. Cross compilation from macOS arm64 to Linux works inside the Action sandbox, with no host command and no Linux worker. **No** for macOS frameworks without an SDK.

## Acquisition

`zig` in `mise.lock` (`core:zig`) gives a URL and a SHA-256 for macos-arm64, linux-arm64 and linux-x64. The archive is about 53 MB; unpacked it is about 400 MB in 19,500 files. A `lockedFileOn` target and a `tar -xf` Action of the shell tool bundle make the tree. Neither needs a host command.

## Inside the sandboxes

A target ran `zig cc` / `zig c++` from the tree, with `ZIG_GLOBAL_CACHE_DIR` and `ZIG_LOCAL_CACHE_DIR` under `$TMPDIR` (with an empty environment zig stops: it finds no cache directory). Small C and C++ programs for aarch64-macos, x86_64 and aarch64 Linux glibc 2.28, and x86_64 musl built in the macOS sandbox and in bubblewrap. The Linux results ran in containers (x86_64 under emulation), the macOS results on the host.

## Reproducibility

| Flags | Where | Result |
| --- | --- | --- |
| `-O2 -s` | macOS host, Linux host | Rebuilds with `--cache=off` gave the same digests, and **both hosts gave bit-identical outputs** for all five targets |
| `-O2 -g` | macOS host | Every output differs between two builds |
| `-O2 -g` | Linux host | ELF outputs are the same, Mach-O outputs differ |

Outside cantor, the differences of ELF outputs with debug information followed the absolute paths of the working and cache directories, which zig records when it compiles its own libc and libc++. Relative cache directories and `-ffile-prefix-map` left only the working directory, which is fixed on Linux. `-g0` does not help. The cause of the differing Mach-O outputs with `-g` was not examined.

## The cost of an empty cache

zig builds the libc, libc++ and compiler runtime of a target on first use, and every Action starts with an empty cache. Seconds for one program outside cantor:

| Target | C | C++ |
| --- | --- | --- |
| aarch64-macos, glibc | 1.3 to 1.7 | 6.3 to 7.2 |
| musl, windows-gnu | 10 to 12 | 16 to 17 |

A target rebuilt after an edit of its source, the toolchain cached, took 2.6 s (aarch64-macos, C) and 12.6 s (x86_64 musl, C) of `cantor build`, against 1.0 s for a target that only runs `cat`.

A cache made once for a target and copied to another directory brought the C++ link to about 0.4 s, with the same output (x86_64 musl, windows-gnu, glibc 2.28; outside cantor). The cache (45 to 110 MB per target) could be the output of an Action of its own. Compiling with `-c` needs none of it.

## `cantor.cc.sh` with make and sub-Actions

A copy of the rule, changed as follows, built a make project (two C files, one C++ file) for aarch64-macos and for x86_64 Linux. An edit of one file compiled that file only (`1 ran, 2 cached`).

- The shim runs `zig cc` / `zig c++` with `-target`, from an absolute path below the repository root (cantor replaces the root in the key).
- The toolchain tree is an input of each sub-Action, and files below it are not listed again one by one.
- The two cache directory variables are part of the sub-Action's environment.

The unchanged rule cannot do this: a sub-Action gets only the files that the preprocessor lists. `make` is not in the shell tool bundle, so the prototype still took it from the host (`host-commands`).

## Linker of rustc and Cargo

With `zig cc -target <triple>` as a wrapper script:

- **`--target=<Rust triple>` must be removed.** The `cc` crate passes it, and zig does not parse it.
- **musl needs `-C link-self-contained=no`**; otherwise `_start` is defined twice.
- A crate with a build script that compiles C through the `cc` crate built and ran for x86_64 glibc, x86_64 musl and aarch64-apple-darwin, with zig as the compiler and linker of the host too and no host `cc` on `PATH` (outside cantor).
- Inside the cantor sandbox, `rustc` with the declared sysroot (rustc, the host std, the std of the target) and a zig wrapper as `-C linker` cross compiled an x86_64 Linux program that ran, with no `host-commands`. The Rust rules were not used or changed; Cargo was not run inside the sandbox.

## Targets

- glibc: `<triple>.<version>` selects the glibc; a program built for `x86_64-linux-gnu.2.28` ran on AlmaLinux 8. One built for `.2.34` required `GLIBC_2.34`.
- musl: statically linked, ran on Alpine.
- windows-gnu: built, not run.
- macOS: programs that need only `libSystem` link with no SDK. `-framework CoreFoundation` fails without one and works with the host's (`-isysroot`, outside cantor). An SDK as a declared input was not tried; whether it may be stored in a shared cache depends on Apple's licence.

## Cross builds in the graph

No change to cantor was needed to produce the outputs: an ordinary Action of the host's platform passes `-target` to zig. The limits of that form:

- The graph does not know that the outputs are for another platform. A rule or a consumer cannot select or check it, and `Configuration.platform` stays that of the host.
- The Action key holds the host's platform, so the same bytes built on macOS and on Linux are cached twice.
- `testedBy` runs on the Action's platform, so a cross-built test cannot run without a worker of the target platform.

[Network fetch and obtaining toolchains](../../spec/hermeticity/network-fetch.md#open-questions) lists cross compilation and several configurations in one build as not initial requirements. Building for one other platform per build does not need the second; testing what was built does.

## Not examined

- Programs larger than a few lines, crates with substantial C or C++ (OpenSSL, ring, zstd).
- A native x86_64 host, and with it the linux-x64 archive.
- Other zig versions. zig is before 1.0 and its options change between versions.

## Follow-up

- cantor-krwi: the toolchain in the C and Rust rules.
- cantor-26uv: a declared `make`. cantor-347e: a prepared zig cache.
- cantor-ma2k: how a cross build is expressed (spec first).
