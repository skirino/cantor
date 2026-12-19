# Network fetching and toolchain implementation

Corresponding spec: [Network fetching and obtaining toolchains](../../spec/hermeticity/network-fetch.md). Implementation: `src/58_http.u`, `src/88_fetch.u`, `e2e/rust-hello/`, `e2e/hello-toolchain/`. This is provisional (not final).

## The fetch Action (built-in, form (a))

Implementation: `src/58_http.u` (the client and the Action's execution), `src/88_fetch.u` (the spec), `src/60_worker.u` (the dispatch).

`cantor.fetch.spec url sha256 file platform` creates an `ActionSpec` with the network policy allowed whose argv is data: `["cantor:fetch", url, sha256]`. `cantor.fetch.specExecutable` adds a fourth element `"executable"`: the file is written with the executable bit (a tool that is a single binary; inputs are otherwise not executable, and the bit is part of the digest).

- The worker recognises the marker and runs the Action itself, not in a sandbox and without a command: an HTTP(S) GET (`cantor.http.get`: TLS through the same socket code as the object store client, redirects followed up to 5, `Content-Length` and chunked bodies), then the SHA-256 of the body is compared with the pinned one, then the file is written in the Action's directory. A mismatch, an HTTP status other than 200 or an error is exit code 1 with the reason on stderr (`cantor fetch: checksum mismatch for <url>: expected ..., got ...`), and the file never becomes an input. No `curl` or `shasum` is needed on the worker.
- An Action with the marker whose network policy is off fails. The policy is part of the key, so a fetch is still distinguishable from other Actions.
- The body is held in memory (the Rust archives of about 80 MB work: `e2e/rust-hello/`). Streaming to a file would be needed for much larger files.
- The result goes into the same Action Cache as other Actions. On a cache hit, it can be used even if the source has disappeared.
- If the url, checksum, or file name contains characters other than alphanumerics and `:/._-+%=?&` (or the file name contains `/`), the spec becomes an Action that fails with a clear message (because the evaluation of `BUILD.u` is pure and cannot emit errors).
- No proxies, no credentials, no mirrors (open questions of the spec).

## Toolchains pinned by `mise.lock`

mise was investigated (cantor-94x) and is used **only as the lockfile format and generator**, never run on a worker:

- `mise lock --platform macos-arm64,linux-x64` records, for each tool and platform, `url` and `checksum = "sha256:..."` (for the aqua backend it downloads the file once for provenance, and records the checksum of what it downloaded). A single-binary tool installed by `mise install --locked` runs from any path (checked with jq 1.8.1 copied elsewhere).
- `cantor.mise.locked lockText tool miseKey` reads `(url, sha256)` out of the lockfile text; `cantor.mise.key platformId` maps `macos-arm64`, `linux-arm64`, `linux-x86_64` to mise's `macos-arm64`, `linux-arm64`, `linux-x64`. `BUILD.u` reads `mise.lock` with `cantor.Build.readFile`, so the read set covers it: a lockfile edit invalidates the instantiation. A tool or platform that is not locked gives an empty URL, so the fetch Action fails by naming the problem.
- The fetched file is the output of a built-in fetch Action, so the pin appears as the digest of an input of later Actions. Archives (tar.gz and the like) are extracted by an ordinary Action.
- `e2e/hello-toolchain/`: jq from `mise.lock` extracts a field of a JSON source; a wrong checksum in the lockfile fails the fetch.
- Not done: running `mise install` in a fetch Action (form (b)), backends that record only versions (cargo, go, gem, asdf: not usable for pinning), and the API call of the aqua backend at install time (not needed, because the URLs are taken from the lockfile).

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

- Streaming of large downloads; proxies, credentials, mirrors.
- A Python environment from a lockfile (form (b), `uv sync`): the second toolchain is jq from `mise.lock`; a Python environment as an ArtifactTree is left to a separate task.
- The Linux platform for the Rust toolchain.
