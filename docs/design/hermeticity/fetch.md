# Network fetching and toolchain implementation

Corresponding spec: [Network fetching and obtaining toolchains](../../spec/hermeticity/network-fetch.md). Implementation: `src/88_fetch.u`, `e2e/rust-hello/`. This is provisional (not final).

## The fetch Action

`cantor.fetch.spec url sha256 file platform` creates an `ActionSpec` with the network policy allowed. The command fetches the file with `curl` and verifies the pinned checksum with `shasum -a 256 -c`. If the checksum does not match, the Action fails and that file does not become an input.

- This is the form (b) of the spec (a generic command with the network allowed). Form (a) of the spec (a built-in fetch Action in which the worker fetches and verifies the checksum) is not implemented. The checksum verification is done by `shasum` inside the Action.
- The result goes into the same Action Cache as other Actions. On a cache hit, it can be used even if the source has disappeared.
- If the url, checksum, or file name contains characters other than alphanumerics and `:/._-+`, it is not passed to the shell and instead becomes an Action that fails with a clear message (because the evaluation of `BUILD.u` is pure and cannot emit errors).
- The network is allowed only for this Action (the sandbox allows outside connections only when the network policy is true).

## toolchain (Rust)

`e2e/rust-hello/` checks end to end, from fetching the toolchain for Rust 1.100.1 (aarch64-apple-darwin) to running hello world.

```text
//rust:rustc-archive   fetch(url + sha256)         → rustc.tar.xz
//rust:std-archive     fetch(url + sha256)         → std.tar.xz
//rust:toolchain       tar xf + install.sh          → toolchain/ (tree)
//rust:hello           ./toolchain/bin/rustc main.rs → hello (executable). The test runs it and checks the output
```

- The version and checksums are pinned in `BUILD.u` (values obtained from `channel-rust-stable.toml`).
- `cc` and similar tools used for linking `rustc` are the OS's (the base environment), and `PATH=/usr/bin:/bin` is declared and passed as an environment variable of the Action.
- The archives to fetch are about 80 MB. This check is slow and needs the network, so the default e2e skips it (run it with `CANTOR_E2E_SLOW=1 scripts/e2e.sh rust-hello`).

## Not implemented

- A built-in fetch Action verified by the worker (form (a) of the spec). The rule that unpacks the archive in an Action separate from the fetch Action is used (`//rust:toolchain`).
- Obtaining toolchains with mise (a design candidate). Pinning the archives directly was sufficient. The check of mise's relocatability (cantor-5a3) remains separately.
- The Linux platform. Fetching that requires credentials.
