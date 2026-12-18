# Broker implementation

Corresponding spec: [broker protocol](../../spec/distribution/broker-protocol.md)

The broker handles only job state, leases, routing, and cancellation, independent of the payload's type or language. The implementation effort is expected to be small.

Current assumption: implement it in TypeScript on Cloudflare Workers. However, the implementation language and execution platform are not requirements and can be replaced by other implementations. For the configuration when using Cloudflare, see [Cloudflare](../storage/cloudflare.md).

## First implementation (local; `src/62_broker.u`)

This is provisional (not final). The broker is a separate process written in Unison (`cantor-broker`) that listens on TCP.

```text
build tool ──submit(id, platform, request)──▶ broker ──run(id, request)──▶ worker
build tool ◀──result(id, response)────────── broker ◀──done(id, response)── worker
```

- **Connections**: All are TCP (localhost). The first frame announces the role (`hello-client`, `hello-worker <platform id> <protocol version>`). A frame is an 8-byte big-endian length + a body, and the body starts with a kind marker (text).
- **opaque**: The request contains a reference to the Action object (a digest on the CAS), and the response contains a reference to the ActionResult. The broker interprets neither and relays them as they are.
- **platform id**: `<platform>+<base environment>` (example: `macos-arm64+macos-15`). The worker creates it from its own platform and base environment and announces it. The build tool creates it from the configuration's platform and the base environment determined in the same way as on the worker side (`cantor.platform.baseEnvironment`). The same value also goes into the `platform` of the Action key (a different base means a different key). Base environment: for macOS, the OS major version (`macos-15`); for Linux, the container image digest (`CANTOR_BASE_ENVIRONMENT`; `unpinned` if absent). `CANTOR_BASE_ENVIRONMENT` takes precedence over detection everywhere.
- **protocol version**: `cantor.broker.protocolVersion` (currently 3: version 2 added the `cancel` message to workers, version 3 the tokens). For a worker that announces a different version, the broker returns `rejected <reason>` and disconnects, and the worker fails with that reason.
- **routing**: A job goes into the queue for each platform id. A worker takes jobs one at a time from the queue of its own platform id. If all workers are busy, the job waits. Which job a free worker gets is decided by [fairness](#sharing-fairness-limits-and-reports-of-waiting) below.
- **A platform for which no worker is registered**: If there is no registration even after the waiting time (default 10 seconds), the job fails (`no worker is registered for platform ...`).
- **lease**: The client includes a grace period (seconds) in `submit`. The value is the Action's timeout plus 30 seconds (`cantor.broker.leaseGrace`). Counting from when the broker hands the job to a worker, if there is no response after that time, the broker closes that worker's connection.
- **Loss of a worker and retry**: If the worker disconnects (or the lease expires) while the job is running, the job returns to the queue with its attempt count increased by one (at most `cantor.broker.maxAttempts` = 3 times). When they are used up, it fails with `the worker was lost while running the job (3 attempts)`. If no worker appears for the returned job, it fails after the normal waiting time. An Action failure (a nonzero exit status) is returned as a response, so it is not retried. If the disconnect occurs before the job is handed over, the job returns to the queue without increasing the attempts.
- **Cancellation**: The worker runs the job in a separate thread and keeps reading the connection to the broker. When the connection is closed, it stops the running command (exit status 143; the result is discarded because there is no destination). When the build tool exits, the broker stops because standard input ends, and the workers' connections close, so running Actions also stop (`scripts/interrupt_test.sh`). Child processes spawned by the command may not stop.
- **Job keys**: Clients number their jobs independently, so two clients can submit the same id. The broker therefore assigns its own key to each job (`State.newKey`) and uses it, not the client's id, to find a queued job (for example when no worker appears). The client's id is only echoed back in the reply. Regression test: `brokerFailures` ("after it went away the next job fails for want of a worker instead of hanging").
- **External broker**: `--broker HOST:PORT` (or `broker = "host:port"` in `cantor.toml`; the option wins) makes the build tool connect to an already running `cantor-broker` instead of starting a local pool. Workers are started separately (`cantor-worker` against the same endpoint). There is no silent fallback to a local pool: if the connection fails, the build fails with `cannot connect to the broker <endpoint>`. Test: `scripts/external_broker_test.sh`.
- **local pool**: The build tool starts `cantor-broker` and `-j N` `cantor-worker`s as child processes (the broker uses the one in the same directory as `cantor-worker`). The broker exits when standard input is closed, and the workers exit when their connection to the broker is closed. Nothing is left behind even if the build tool terminates abnormally (running Actions also stop through the cancellation above).
- Multiple threads can `call` at the same time (the client matches responses by id). Concurrent execution by multiple workers was confirmed by a test. The engine runs targets without dependencies concurrently ([Commands and exit status](../execution/cli.md)).

## Spike: the broker on workerd (`scripts/miniflare-broker/`)

`scripts/miniflare-broker/broker.ts` is the same broker as a Worker plus one Durable Object, run locally on workerd through Miniflare (`node run.mjs` prints `listening <port>`; types are stripped by Node, so there is no build step). It speaks the protocol of this document with one change of transport: a **WebSocket** per connection, one binary message per frame (the TCP frame without its length prefix; the payload encoding is unchanged). Workers cannot accept raw TCP connections, which is why the transport is the protocol question that this spike settles.

- Checked by `scripts/miniflare-broker/test.mjs` (raw WebSocket clients and workers: protocol version rejection, no worker for the platform, routing, clients with the same job id, retry when a worker goes away, the attempt limit, lease expiry) and by `scripts/miniflare_broker_test.sh` (the Unison worker and the Unison build tool through `ws://host:port`, `--broker ws://...`; a build runs, and without a worker it fails with the no-worker error). Both run in `scripts/ci.sh`.
- The Unison side has a small WebSocket client (`src/61_link.u`: `Link` is TCP or WebSocket; the endpoint `ws://host:port` selects it). The local Unison broker is unchanged (TCP).

Differences from the Unison broker, and what is open:

- The state (queues, registered workers, timers) lives in the memory of the Durable Object and the sockets are not hibernated. That is enough while connections are open, but an evicted object loses it: production needs the hibernation API with the state in storage and leases as alarms. One object serves all builds; sharding per build is not tried.
- No TLS in the Unison WebSocket client (`ws://` only; `wss://` is needed for a deployed Worker), the server's `Sec-WebSocket-Accept` is not checked, and pings are not answered (workerd sent none).
- Not verified on Cloudflare itself: only local workerd. Limits (message size, connections per object, cold start) and the cost of the lease/retry timers there are unmeasured.
- There is no authentication yet (cantor-06y); a deployed Worker must have it.
- Cancellation, protocol version of clients and the base-environment question are as listed under "Not implemented" below.

## Sharing: fairness, limits and reports of waiting

Implements [sharing a broker and workers](../../spec/execution/scheduling.md#sharing-a-broker-and-workers). The unit is the **connection** (a client connection is one build run).

- **Fairness**: The queue of a platform holds the jobs in the order they were queued. When a worker is free, the broker takes, among the connections that have a job in that queue, the one that was **served least recently** (`State.served` holds the sequence number of each connection's last service; a new connection counts as never served) and hands it that connection's oldest queued job. This is a round robin over the connections with waiting jobs, work conserving (a lone connection gets every worker), counting jobs, not durations, without preemption. A job that returns to the queue after the loss of its worker keeps its connection's place in the order.
- **Limit on jobs in flight**: The broker (`cantor-broker <host> <port> <wait> [limit [report seconds]]`, default limit 128) counts the jobs of a connection that were submitted and have no result yet. Right after `hello-client` it sends `welcome <limit>`; the client waits for it when it connects. A `submit` beyond the limit is answered with a `result` whose response is an error: `the broker allows N jobs in flight per connection and this connection has that many: the job is refused`. The build tool has its own limit (default 64, `max-in-flight = "N"` in the settings, `--max-in-flight N`) and uses the lower of the two (`Client.limit`); a call beyond it waits in `Client.call` (an STM counter), in the order the calls came.
- **Connection gone**: When a client connection closes, the broker drops the queued jobs of that connection and sends `cancel` to the workers that run its jobs. A worker stops the command (exit status 143) and stays connected; its answer to the cancelled job is discarded.
- **Reports of waiting**: Every few seconds (`reportSeconds`, default 3) the broker sends each client that has jobs queued, per platform, `waiting <platform> <workers registered> <workers busy> <jobs waiting> <other connections waiting> <of those, served before this connection's next job>`. The build tool prints one line per report on **standard error** (so the output of a build is the same whether or not it waited): `[waiting] macos-arm64+macos-15: 4 of 4 workers busy, 12 jobs waiting, 2 other connections waiting; 1 of them are served before your next job`. "Served before" is an estimate from the order of last service. When the build tool's own limit holds Actions back, the client says `[waiting] N Actions are held back by the limit of L jobs in flight (own limit X, broker's limit Y)` at most every 5 seconds.
- **Checked by** `cantor.tests.brokerSharing` (fairness, limits and refusal, dropping on disconnect, the report, the build tool's limit) and, for the workerd broker, `scripts/miniflare-broker/test.mjs` (the same behaviours with raw WebSocket clients and workers; `LIMIT` and `REPORT_SECONDS` are its settings).
- **Not done**: the broker does not bound how long a connection's queued jobs may wait; reports are per platform, not per job (a job's own place is not given, only the connection's next one); no weights or priorities (not part of the requirements).

## Authentication (cantor-06y)

Implements [authentication and roles](../../spec/distribution/broker-protocol.md#authentication-and-roles) with **bearer tokens, one set per role**.

- **Messages**: `hello-client <token>` and `hello-worker <platform id> <protocol version> <token>` (protocol version 3). A rejected connection receives `rejected <reason>` (`unauthorized: the client token is missing or wrong`, `unauthorized: the worker token is missing or wrong`) and is closed; the client fails with `the broker rejected this client: ...`, the worker with `the broker rejected this worker: ...`. The version is checked before the token.
- **Broker configuration**: `CANTOR_BROKER_CLIENT_TOKENS` and `CANTOR_BROKER_WORKER_TOKENS` (comma separated; the environment, so they are not on the command line). Both or neither: with neither the broker is open (what a test or a trusted loopback setup runs); with only one the broker refuses to start. In the workerd broker they are the `CLIENT_TOKENS` and `WORKER_TOKENS` bindings (secrets in a deployment). Tokens are kept and compared as SHA-256 hashes, so a comparison reveals nothing of a secret. Several tokens per role allow rotation (add the new one, move the users over, remove the old one) and a token per CI runner or person, which is also how a credential is revoked.
- **Client and worker**: the token comes from `CANTOR_BROKER_TOKEN` (build tool) and `CANTOR_WORKER_TOKEN` (worker), never from `cantor.toml`, which is committed. The Linux worker container receives `CANTOR_WORKER_TOKEN`.
- **Local pool**: the build tool makes a random token pair for each build, starts its broker with them and gives the worker token to the workers, so only the processes of that build can use the broker (another process of the machine could otherwise connect to the loopback port and take jobs). Nothing to configure.
- **Roles**: the two token sets are separate, so a client token does not register a worker and a worker token does not make a client. Checked by `cantor.tests.brokerAuth`, `scripts/external_broker_test.sh` (a build against a broker with tokens: no token, a worker token as client token, a wrong worker token, then the right ones) and `scripts/miniflare-broker/test.mjs`.
- **Transport**: the tokens authenticate but are not encrypted: the Unison broker speaks plain TCP and `ws://`. Over a network that is not trusted use a tunnel (SSH, WireGuard) until the client speaks `wss://` (cantor-zc0); a deployed Worker is reached over TLS by the platform, and its Access (service tokens) can sit in front of the token check.
- **Not done**: a scope narrower than the role (a worker token for some platforms only, a client token with a quota per person), issuing and rotating tokens by a command, an identity in the logs and the waiting reports (the token is not named).

## Not implemented

- Individual cancellation from the client (currently only when the connection is closed). Stopping running Actions on fail-fast. Reaping child processes.
- Checking the client's protocol version (currently only for workers). How the build tool learns the base environment with a remote broker (currently it assumes the local pool and is the same as the build tool's host).
