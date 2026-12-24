# Network fetching and toolchain implementation

Corresponding spec: [Network fetching and obtaining toolchains](../../spec/hermeticity/network-fetch.md). Implementation: `src/58_http.u`, `src/88_fetch.u`, `test/e2e/rust-hello/`, `test/e2e/hello-toolchain/`. This is provisional (not final).

## The fetch Action (built-in, form (a))

Implementation: `src/58_http.u` (the client and the Action's execution), `src/88_fetch.u` (the spec), `src/60_worker.u` (the dispatch).

`cantor.fetch.spec url sha256 file platform` creates an `ActionSpec` with exactly one `RegularFile` package-relative `OutputDecl` and the network policy allowed whose argv is data: `["cantor:fetch", url, sha256]`. Resolution package-qualifies that declaration and the built-in worker writes exactly that canonical output destination, not a consumer-selected sandbox path. `cantor.fetch.specExecutable` adds a fourth element `"executable"`: the file is written with the executable bit (a tool that is a single binary; inputs are otherwise not executable, and the bit is part of the digest).

- The worker recognises the marker and runs the Action itself, not in a sandbox and without a command: an HTTP(S) GET (TLS through the same socket code as the object store client, redirects followed up to 5, `Content-Length` and chunked bodies), then the SHA-256 of the body is compared with the pinned one, then the file is written in the Action's directory. A mismatch, an HTTP status other than 200 or an error is exit code 1 with the reason on stderr (`cantor fetch: checksum mismatch for <url>: expected ..., got ...`), and the file never becomes an input. No `curl` is needed on the worker.
- An Action with the marker whose network policy is off fails. The policy is part of the key, so a fetch is still distinguishable from other Actions.
- The download is streamed in bounded pieces into a same-directory staging file rather than accumulated as an HTTP response in memory. Response framing and socket/TLS buffers are bounded independently of artifact size. The worker closes the file, computes its SHA-256 using the existing absolute-path worker digest command, and publishes it by rename only after verification. Every pre-publication failure removes the staging file. The built-in HTTP parser is separate from the unchanged in-memory S3 object-store protocol.
- The result goes into the same Action Cache as other Actions. On a cache hit, it can be used even if the source has disappeared.
- If the url, checksum, or file name contains characters other than alphanumerics and `:/._-+%=?&` (or the file name contains `/`), the spec becomes an Action that fails with a clear message (because the evaluation of `BUILD.u` is pure and cannot emit errors).
- No proxies, no credentials, no mirrors (open questions of the spec).

## Toolchains pinned by `mise.lock`

mise was investigated (cantor-94x) and is used **only as the lockfile format and generator**, never run on a worker:

- `mise lock --platform macos-arm64,linux-x64` records, for each tool and platform, `url` and `checksum = "sha256:..."` (for the aqua backend it downloads the file once for provenance, and records the checksum of what it downloaded). A single-binary tool installed by `mise install --locked` runs from any path (checked with jq 1.8.1 copied elsewhere).
- `cantor.mise.locked lockText tool miseKey` reads `(url, sha256)` out of the lockfile text; `cantor.internal.mise.key platformId` maps `macos-arm64`, `linux-arm64`, `linux-x86_64` to mise's `macos-arm64`, `linux-arm64`, `linux-x64`. `BUILD.u` reads `mise.lock` with `cantor.Build.readFile`, so the read set covers it: a lockfile edit invalidates the instantiation. A tool or platform that is not locked gives an empty URL, so the fetch Action fails by naming the problem.
- The fetched file is the output of a built-in fetch Action, so the pin appears as the digest of an input of later Actions. `locked` fetches an executable single-file tool; `lockedFile` fetches an ordinary file such as an archive. Its declared file name is package-relative and its consumers use the package-qualified canonical path, including when invoked through `PATH` or an archive extractor. Archives (tar.gz and the like) are extracted by an ordinary non-network Action into an ArtifactTree rooted at a package-owned canonical path. This separates archive acquisition from extraction and preserves the executable bits of the tools within the archive. Exceptional relocation is a local pure alias of the complete file/tree, not another fetch namespace.
- `test/e2e/hello-toolchain/`: jq from `mise.lock` extracts a field of a JSON source; a wrong checksum in the lockfile fails the fetch. `test/e2e/python-uv-env/` fetches and extracts uv this way on both supported target platforms.
- Not done: running `mise install` in a fetch Action (form (b)), backends that record only versions (cargo, go, gem, asdf: not usable for pinning), and the API call of the aqua backend at install time (not needed, because the URLs are taken from the lockfile).

## Toolchain (Python from uv.lock)

`test/e2e/python-uv-env/` combines built-in fetch for the uv archive with form (b) for Python distribution and package acquisition.

- `mise.lock` pins the platform-specific uv archive. The BUILD.u passes `Configuration.platform` to `lockedFileOn`. An ordinary extraction rule supplies `uv/uv`; neither mise nor uv is read from the worker.
- `pyproject.toml` pins CPython 3.13.17 and `six==1.17.0`; `uv.lock` pins package hashes. `UV_NO_CONFIG=1` prevents host configuration discovery. `UV_CACHE_DIR` and `UV_PYTHON_INSTALL_DIR` are fresh paths inside the Action sandbox and are not outputs.
- `uv python install 3.13.17 --no-bin --managed-python` selects the managed standalone interpreter. The uv archive pin also fixes the code and embedded metadata used to select and verify the managed-Python archive.
- `UV_PROJECT_ENVIRONMENT=<managed CPython prefix>` directs `uv sync --locked --no-install-project --no-default-groups --no-build --link-mode=copy` to install packages into that prefix. This is a direct CPython environment, not a PEP 405 virtual environment. It avoids converting a venv's absolute base-interpreter link and `pyvenv.cfg` into worker-path-independent content.
- Only the completed prefix becomes the `python` ArtifactTree. The uv cache, installation directory's absolute version alias, project scratch copy, and uv executable are outside that output.
- The consumer sees the tree at its package-owned canonical path (a fixture may also declare an alias named `relocated-python`) and invokes `bin/python3.13` below that root with isolated Python startup. It checks the exact versions, `sys.prefix == sys.base_prefix`, and that the executable, stdlib, locked package, and every nonempty `sys.path` entry resolve under that prefix. Neither form is an arbitrary consumer-side mount. Its Action has network access disabled and takes no worker Python or uv input.

A cached second build reuses the fetch, environment, and validation results without running the network Actions again. It does not pretend that an empty `UV_CACHE_DIR` could reconstruct the environment offline after an Action Cache miss.

## Toolchain (Rust)

`test/e2e/rust-hello/` checks end to end, from fetching the toolchain for Rust 1.100.1 (aarch64-apple-darwin) to running hello world.

```text
//rust:rustc-archive   fetch(url + sha256)                 → rust/rustc.tar.xz
//rust:std-archive     fetch(url + sha256)                 → rust/std.tar.xz
//rust:toolchain       tar xf + install.sh                    → rust/toolchain/ (tree)
//rust:hello           ./rust/toolchain/bin/rustc rust/main.rs → rust/hello (executable). The test runs it and checks the output
```

- The version and checksums are pinned in `BUILD.u` (values obtained from `channel-rust-stable.toml`).
- `cc` and similar tools used for linking `rustc` are the OS's (the base environment), and `PATH=/usr/bin:/bin` is declared and passed as an environment variable of the Action.
- The archives to fetch are about 80 MB. This check is slow and needs the network, so the default e2e skips it (run it with `CANTOR_E2E_SLOW=1 tools/test/e2e.sh rust-hello`).

## Not implemented

- Proxies, credentials, mirrors.
- The Linux platform for the Rust toolchain.
