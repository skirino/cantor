# Spike: `@unison/http` for the HTTP GET and the WebSocket client (cantor-t9f)

Question: can `@unison/http` 16.1.0 replace `src/58_http.u` (GET for the built-in fetch), the HTTP parts of `src/49_s3.u` (the SigV4 signing stays self-written) and the WebSocket client of `src/61_link.u`? Measured on the development laptop (macOS arm64), with the library installed next to `@unison/base` 8.2.2 and `@unison/json` 1.4.2.

## Cost of having the library

| | without | with `@unison/http` |
| --- | --- | --- |
| codebase (template) | 22 MB | 27 MB |
| cold sync of the 60 files | ~110 s | 120 s |
| bundles (`cantor-bin`, worker, broker) | 29.8 / 25.4 / 24.9 MB | 30.0 / 25.9 / 24.9 MB (only referenced code is bundled; the differences are our own changes) |
| `lib.install` (once, per template) | – | 29 s |

Its dependencies (under `lib.unison_http_16_1_0.lib`): `base` 7.13.1, `codec`, `connection_pool`, `tcpserver`, `systemfw/concurrent` and, for the Message type, `@alvaroc1/websocket`. Everything runs under the `Http`, `HttpWebSocket`, `WebSockets` abilities and `Threads.run` (structured concurrency), unlike the blocking `Socket` code of cantor.

## HTTP GET

- `Http.get (URI.parse url)` under `Threads.run` and `Http.run` works, over TLS too. **Redirects are not followed** (the client `Config` has only a proxy and trusted certificates): the caller follows `Location` itself, as `58_http.u` does (checked with a GitHub release URL).
- The body is held in memory like in our client. The 51 MB `rustc` archive (SHA-256 identical):

| | time | peak memory |
| --- | --- | --- |
| `@unison/http` | 10.9 s | 442 MB |
| `src/58_http.u` | 6.5 s | 287 MB |

- Extras that we do not have: a proxy (`Config.withProxy`) and custom trusted certificates (`Config.trustedCerts`), both open questions of the fetch spec.
- Code: the replacement is about the same size as `58_http.u` (79 lines) because redirects stay ours. **No gain for the GET.**

## WebSocket client

- It works. The client request is made with an `http://` / `https://` URI (`ws://` and `wss://` are rejected as "Unsupported scheme"):
  - `http://127.0.0.1:<port>/` against the broker on workerd (`scripts/test/miniflare-broker/`): the hello frame is answered with `welcome`.
  - `https://echo.websocket.org/` (that is `wss`): the handshake over TLS succeeded and the server's greeting came back. **wss, which `61_link.u` lacks, works.**
- The API is ability based: `HttpWebSocket.webSocket request` gives a handle that is valid inside `WebSockets.runLocal`, which itself runs inside `HttpWebSocket.ioHandler` and `Threads.run`. cantor's `Link` keeps a socket across calls and threads (`connectLoop` of the worker, `Client` of the build tool), so the connection loops would have to run inside the handler scope. That is a refactor of `61_link.u` and the places that use `Out`/`Link` in `62_broker.u`, not a swap.
- Our client's gaps that the library should cover (not tested one by one): `Sec-WebSocket-Accept` check, ping/pong, fragmented messages, close handshake.

## Original decision (superseded by the revisit below)

- **HTTP GET and the HTTP parts of the S3 client: keep our own.** The library was slower, used more memory, did not follow redirects and saved no code. Revisit when proxies or custom CAs are needed for fetching (the library has them).
- **WebSocket: use the library when the broker needs `wss://`** (cantor-zc0, a deployed Worker). The spike shows it is feasible, including `wss`; the cost is the refactor of the link into the handler scope. Alternative: add TLS (the code of `cantor.s3.exchange` shows how), the Accept check and pong to our client, which is smaller but leaves more of the protocol to us. Follow-up issue created.
- The S3 SigV4 signing stays self-written (decided earlier).

Scripts used are not kept: they were a few `run` expressions in a scratch codebase (`Http.get`, `HttpWebSocket.webSocket`, `WebSockets.send/receive`).

## Revisit: fresh measurements (2026-12-21, cantor-e2fp)

**There is still no newer implementation to adopt.** The Share release API reports 16.1.0 (published 2026-06-15) as the newest release, and its `main` causal hash is the unsquashed hash of that release. Redirect contribution #22 is still in review; it is not released. The response type remains `Body = Body Bytes`, not a streaming body.

Measured at cantor commit `426a7c3`, on macOS arm64 with UCM `release/2.0.2 (built on 2026-11-22)`. The fixture was the 51,397,900-byte `rustc-1.100.1-aarch64-apple-darwin.tar.xz` used by the Rust E2E pin, SHA-256 `48a4996564c1abca4cc127fb6c4a074fa3f30a5a4e28541352410507dd994201`. Both clients were standalone bundles in the same codebase, with `@unison/base` 8.2.2, `@unison/json` 1.4.2 and `@unison/http` 16.1.0. One called `cantor.http.get url 5`; the other used `Http.get (URI.parse url)` under `Http.run` and `Threads.run`, checked success and extracted the `Bytes` from `Body`. Timing therefore includes creation and teardown of the complete handler scope needed by the library. Every process printed and verified the body length and SHA-256.

The controlled comparison used `python3 -m http.server --protocol HTTP/1.1` on loopback, warmed each bundle once, and then ran seven pairs in alternating order. `/usr/bin/time -l` measured the whole child process. Medians and ranges:

| client | time, median (range) | peak RSS, median (range) |
| --- | --- | --- |
| cantor | **0.216 s** (0.208–0.269 s) | **158.1 MiB** (154.1–160.1 MiB) |
| `@unison/http` | **15.313 s** (15.245–15.528 s) | **348.1 MiB** (348.1–352.1 MiB) |

The official/own ratios were **70.78x time** and **2.20x peak RSS**, against the adoption limits of 1.3x and 1.5x. The benchmark bundles were 24,503,712 versus 25,406,592 bytes respectively. The loopback server returned the fixed `Content-Length`; these runs measure client and handler overhead without public-network variance.

Two supplementary runs each against the pinned public HTTPS URL, alternating clients, gave the same decision (these are not enough samples for a network benchmark):

| client | run 1 | run 2 | peak RSS |
| --- | --- | --- | --- |
| cantor | 5.978 s | 6.429 s | 168.8 MiB each |
| `@unison/http` | 6.135 s | 10.912 s | 180.7 / 181.7 MiB |

Redirects still need a caller-side wrapper, so the library would not remove the redirect code either. Its proxy and custom-trusted-certificate options remain possible reasons to revisit.

The WebSocket part of the original note is also outdated about cantor's current client: `src/61_link.u` now supports `ws://` and `wss://`, TLS certificate checks, `Sec-WebSocket-Accept`, fragmented messages, ping/pong and close-frame termination. The released library still requires its ability/handler scope around the lifetime of the worker and build-tool connection loops. No new release or current functional gap justifies that refactor.

**Decision: keep the existing HTTP GET, S3 transport and WebSocket client.** Revisit when a released library version follows redirects or streams bodies, proxy/custom-CA support is required, or a concrete defect makes the library integration worthwhile.
