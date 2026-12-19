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
  - `http://127.0.0.1:<port>/` against the broker on workerd (`scripts/miniflare-broker/`): the hello frame is answered with `welcome`.
  - `https://echo.websocket.org/` (that is `wss`): the handshake over TLS succeeded and the server's greeting came back. **wss, which `61_link.u` lacks, works.**
- The API is ability based: `HttpWebSocket.webSocket request` gives a handle that is valid inside `WebSockets.runLocal`, which itself runs inside `HttpWebSocket.ioHandler` and `Threads.run`. cantor's `Link` keeps a socket across calls and threads (`connectLoop` of the worker, `Client` of the build tool), so the connection loops would have to run inside the handler scope. That is a refactor of `61_link.u` and the places that use `Out`/`Link` in `62_broker.u`, not a swap.
- Our client's gaps that the library should cover (not tested one by one): `Sec-WebSocket-Accept` check, ping/pong, fragmented messages, close handshake.

## Decision

- **HTTP GET and the HTTP parts of the S3 client: keep our own.** Slower, more memory, no redirects, no code saved. Revisit when proxies or custom CAs are needed for fetching (the library has them).
- **WebSocket: use the library when the broker needs `wss://`** (cantor-zc0, a deployed Worker). The spike shows it is feasible, including `wss`; the cost is the refactor of the link into the handler scope. Alternative: add TLS (the code of `cantor.s3.exchange` shows how), the Accept check and pong to our client, which is smaller but leaves more of the protocol to us. Follow-up issue created.
- The S3 SigV4 signing stays self-written (decided earlier).

Scripts used are not kept: they were a few `run` expressions in a scratch codebase (`Http.get`, `HttpWebSocket.webSocket`, `WebSockets.send/receive`).
