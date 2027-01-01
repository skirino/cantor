# Broker implementation

Corresponding spec: [broker protocol](../../spec/distribution/broker-protocol.md)

The broker handles only job state, leases, routing, and cancellation, independent of the payload's type or language. The implementation effort is expected to be small.

The implementation language and execution platform are not requirements. The implementation in use is the Unison broker below; on Cloudflare the TypeScript Worker is the chosen form: with R2 it can run without a recurring fee, within the free allowances. The Unison broker in a container (cantor-0cuy) stays an option if the TypeScript broker reaches a limit. See [Cloudflare](../storage/cloudflare.md).

## First implementation (local; `packages/cantor-internal/62_broker.u`)

This is provisional (not final). The broker is a separate process written in Unison (`cantor-broker`) that listens on TCP.

```text
build tool ──submit(id, platform, request)──▶ broker ──run(id, request)──▶ worker
build tool ◀──result(id, response)────────── broker ◀──done(id, response)── worker
```

- **Connections**: All are TCP (localhost). The first frame announces the role (`hello-client`, `hello-worker`; [messages](#authentication)). A frame is an 8-byte big-endian length + a body, and the body starts with a kind marker (text). A length over 64 MiB is treated as a broken connection: messages carry references, and a peer of another protocol (TLS, HTTP) reads as an enormous length.
- **opaque**: The request contains a reference to the Action object (a digest on the CAS), and the response contains a reference to the ActionResult. The broker interprets neither and relays them as they are.
- **platform id**: `<platform>+<base environment>` (example: `macos-arm64+macos-15`). The worker creates it from its own platform and base environment and announces it. The build tool resolves it separately for each Action: the configuration's target by default, or the build-tool host for the `host` selector. `cantor.internal.broker.Client.run` takes the value from the `ResolvedAction`, not from a build-wide routing argument. The same value also goes into the `platform` of the Action key (a different base means a different key). Base environment: for macOS, the OS major version (`macos-15`); for Linux, the container image digest (`CANTOR_BASE_ENVIRONMENT`). A Linux host without it gets `host-<digest>` of its machine id (the boot id where there is none, as in many containers), `/etc/os-release`, libc and the dynamic loader: its results are reused on that host, and by another one only when both set the variable to the same value (cantor-odjy). `CANTOR_BASE_ENVIRONMENT` takes precedence over detection everywhere.
- **protocol version**: `cantor.internal.broker.protocolVersion` (currently 10: version 2 added the `cancel` message to workers, 3 the tokens, 4 and 5 attempt counting and heartbeats, 6 `drain`, 7 held-back reports and observers, 8 the version of clients, 9 [capabilities and requirements](../execution/worker-capabilities.md#protocol-version-9), 10 [sub-Actions](../execution/sub-actions.md#broker-the-lent-slot)). For a worker or a client that announces a different version, or a client that announces none, both brokers return `rejected <reason>` and disconnect, and the peer fails with that reason. Observers announce no version.
- **routing** (jobs that require capabilities are further restricted to [compatible workers](../execution/worker-capabilities.md#broker)): A job goes into the queue for each platform id. A worker takes jobs one at a time from the queue of its own platform id. If all workers are busy, the job waits. Which job a free worker gets is decided by [fairness](#sharing-fairness-limits-and-reports-of-waiting) below.
- **A platform for which no worker is registered**: If there is no registration even after the waiting time (default 10 seconds), the job fails (`no worker is registered for platform ...`). Checking registration and removing the queued job are one STM transaction, so a worker registering between those observations cannot have its newly available job failed by the old watchdog.
- **The client's own waiting time**: a client that has one configured sends `worker-wait <seconds>` right after it is welcomed (and again after a reconnection); it applies to the jobs of that connection, pooled platforms included. A client without the setting sends nothing. A broker that predates the message ignores it (Workers) or closes the connection (an older `cantor-broker`).
- **lease**: The client includes a grace period (seconds) in `submit`. The value is the Action's timeout plus 30 seconds (`cantor.internal.broker.leaseGrace`). Counting from when the broker hands the job to a worker, if there is no response after that time, the broker closes that worker's connection.
- **Loss of a worker and retry**: If the worker disconnects (or the lease expires) while the job is running, the job returns to the queue with its attempt count increased by one (at most `cantor.internal.broker.maxAttempts` = 3 times). When they are used up, it fails with `the worker was lost while running the job (3 attempts)`. A job whose client connection is gone is not tried again when its worker is lost afterwards (cantor-uj5): dropping a connection remembers its id (`gone`), and the loss of a worker for such a job is terminal; the workerd broker does the same (`job.client.closed`). A worker frame that cannot be read as a done frame (cantor-460) counts as a lost worker too: its connection is closed, the job is tried again within the same bound, and the final failure says `the worker answered with a malformed response to the job (3 attempts)`; the entry of the running job is removed before that, so nothing stays in flight. If no worker appears for the returned job, it fails after the normal waiting time. An Action failure (a nonzero exit status) is returned as a response, so it is not retried. If the disconnect occurs before the job is handed over, the job returns to the queue without increasing the attempts.
- **Cancellation**: The worker runs the job in a separate thread and keeps reading the connection to the broker. When the connection is closed, it stops the running command (exit status 143; the result is discarded because there is no destination). When the build tool exits, the broker stops because standard input ends, and the workers' connections close, so running Actions also stop (`tools/test/interrupt_test.sh`). Recursive descendants have the containment semantics in [Action process containment](../../spec/execution/action-semantics.md#action-process-containment); on macOS the independent recovery service in [macOS containment](../execution/macos-containment.md) retains cleanup after worker loss.
- **Job keys**: Clients number their jobs independently, so two clients can submit the same id. The broker therefore assigns its own key to each job (`State.newKey`) and uses it, not the client's id, to find a queued job (for example when no worker appears). The client's id is only echoed back in the reply. Regression test: `brokerFailures` ("after it went away the next job fails for want of a worker instead of hanging").
- **External broker**: `--broker HOST:PORT` (or `broker = "host:port"` in `cantor.toml`; the option wins) makes the build tool connect to an already running `cantor-broker` instead of starting a local pool. Workers are started separately (`cantor-worker` against the same endpoint). There is no silent fallback to a local pool: if the connection fails, the build fails with `cannot connect to the broker <endpoint>`. Test: `tools/test/external_broker_test.sh`.
- **local pool**: When the first Action has to run (a fully cached build starts nothing), the build tool starts `cantor-broker` and `-j N` `cantor-worker`s per required worker group as child processes (the broker uses the one in the same directory as `cantor-worker`). A Linux-container build has a target group and a build-tool host group. Before submitting a job, it asks the broker for the registered worker count of every expected platform id on a separate client connection (`workers <platform id>`, answered by `workers <count>`) until all N workers in each group have registered. This additive client control message does not change the worker protocol version; a broker that closes the connection instead of answering it is reported as a startup error. The retry limit is 120 seconds per group, including an unresponsive query; it is a startup failure bound, not the shorter no-worker timeout for an already queued job. A startup failure stops and reaps the broker and every worker that was started. The client's own in-flight limit is additionally capped at N across both groups, so `-j` remains a build-wide concurrency limit rather than allowing N Actions per platform. The broker exits when standard input is closed, and the workers, which the pool starts with `--exit-with-broker`, exit when their connection to the broker is closed. Nothing is left behind even if the build tool terminates abnormally (running Actions also stop through the cancellation above).
- Multiple threads can `call` at the same time (the client matches responses by id). Concurrent execution by multiple workers was confirmed by a test. The engine runs targets without dependencies concurrently ([Commands and exit status](../execution/cli.md)).

## Broker replacement and reconnection

Implements [broker replacement and reconnection](../../spec/execution/worker-scaling.md#broker-replacement-and-reconnection) without a protocol change: **a session is a connection**. Messages of an earlier session cannot arrive on a later one, and a broker that loses a client connection already cancels that connection's work.

- **Build tool** (`Client.connectResilient`, used with `--broker`): when the connection closes, it connects again and submits every job that has no result, with the same ids. A job whose early output was delivered fails instead. It reconnects at most `cantor.internal.broker.reconnections` (5) times in a build and tries for `cantor.internal.broker.reconnectSeconds` (60) each time, then fails; a rejection (token) ends it at once, and so does a new broker whose in-flight limit is below the one in use. The first connection is not retried. The local pool does not reconnect, because nothing replaces its broker.
- **Worker** (`cantor.internal.worker.stayConnected`): when the connection closes, it stops the running command, waits until its processes have ended, and opens a new session. It ends after 300 seconds without a broker; sessions shorter than 5 seconds do not restart that time.
- **Attempts across brokers**: the broker tells the client `started <id> <attempt>` when it hands a job to a worker, and a client that submits a job again says how many attempts are used (`submit … <used>`). The limit of 3 therefore holds when the broker is replaced.
- **Heartbeats**: a client and a worker send `ping` when their session starts and every 10 s; the broker answers each. A side closes a connection on which a peer that pings has sent nothing for 35 s, and then treats it like a closed one (a worker's job is retried, a client reconnects, a worker stays). A peer that never pings is not watched.
- Checked by `cantor.tests.brokerReplacement` and `tools/test/external_broker_test.sh`, with the Unison broker over TCP only.

## Drain

Implements [drain](../../spec/execution/worker-scaling.md#provisioning-drain-and-scale-to-zero). A worker sends `drain`; the broker hands it no further job, stops counting it as registered, and closes the connection once it has accepted the result of the job the worker has (at once when it has none). Jobs that then wait for a platform without a worker get the usual waiting time for one.

- **Trigger**: `cantor-worker --drain-file <path>`: creating the file requests the drain (the worker looks every 200 ms; a Unison program cannot handle signals). The worker ends when the broker closes the connection and does not reconnect. Remove the file before the next start, or the worker drains at once. A container or service manager's stop hook creates the file and waits for the process.
- **Deadline**: with `--drain-seconds <n>` the worker closes the connection n seconds after the request and stops the Action it still runs; the broker treats this as the loss of the worker (retry within the attempt limit, terminal after an early output).
- Not implemented: telling the broker to drain a worker from outside, draining slots in observations (cantor-xzjg). Checked by `cantor.tests.brokerDrain` with the Unison broker.

## A worker that cannot use the object store

A job must not fail because of the worker it was given (cantor-od9p).

- A `cantor-worker` with a remote store reads from it (`HEAD bucket-id` of each bucket) before it connects, and does not start if it is refused. The workers of the local pool have the credential of their build and are not checked.
- When a job fails because the store answered 401 or 403, the worker does not send the result: it closes the connection and ends. The broker treats this as the loss of the worker, so the job goes to another one within the attempt limit (after an early output it fails, as for any lost worker).
- Function and fetch Actions reach the store from child processes; a refusal that only shows in their logs is still reported as the job's failure.
- A store that answers 403 for an object that does not exist (AWS S3 without `s3:ListBucket`) refuses the check until `bucket-id` exists; R2 answers 404.

Checked by `tools/test/volunteer_test.sh`.

## Provisionable pools

Implements [provisioning](../../spec/execution/worker-scaling.md#provisioning-drain-and-scale-to-zero) for the Unison broker. `CANTOR_BROKER_POOLS` (comma separated; each a platform id, optionally followed by the [capabilities](../execution/worker-capabilities.md#broker) of its workers) names the platforms for which something outside the broker can start workers. A job for one of them waits up to `CANTOR_BROKER_PROVISION_SECONDS` (default 600) for a worker instead of the no-worker time, then fails with `the pool did not provide a worker for platform …`; the client is told meanwhile that its jobs wait with no worker registered. The same holds after the last worker of the platform drains or is lost (scale to zero and back). A platform that is neither registered nor listed fails after the no-worker time, as before.

Not implemented: pools with identities of their own, capacity classes, the workerd broker, demand observations (cantor-xzjg). Checked by `cantor.tests.brokerPools`.

## Demand observations

Implements [demand](../../spec/execution/worker-scaling.md#demand) and [observations](../../spec/execution/worker-scaling.md#observations) for the Unison broker.

- **Held-back reports (H)**: a client sends `held <platform id> <count>` every second while its in-flight limit holds calls back, and once with 0 afterwards. The report grants nothing; the broker drops it with the connection, and no longer counts one older than the silent time of the heartbeats (35 s).
- **Observer role**: `hello-observer <token>`, then `observe` for each observation. With client tokens set, only a token of `CANTOR_BROKER_OBSERVER_TOKENS` observes; it permits neither jobs nor workers. `cantor-broker observe <host> <port>` (token in `CANTOR_BROKER_OBSERVER_TOKEN`) prints one observation.
- **Observation**: JSON with `at_unix_seconds`, `complete` (false for the first 35 s of a broker, while peers may still be reconnecting), per platform id `queued` (Q), `running` (R), `held` (H), `slots` (`registered`, `idle`, `busy`, `draining`), `oldest_waiting_seconds`, `provisionable`, `unsatisfiable`, and `totals` since the start: attempts `completed`, `lost`, `cancelled` and `retried`; `failed_by_service` (no worker, the attempts used up, or a lost worker after an early output); `dispatched` with the summed `waiting_milliseconds` of those attempts in the queue and `execution_milliseconds` at workers. A consumer that gets no answer has no observation, not zero demand.
- The workerd broker serves the same observations (cantor-zq9n; its observer tokens are the `OBSERVER_TOKENS` secret). It has the same [provisionable pools](#provisionable-pools) (cantor-7h2r): `POOLS` and `PROVISION_SECONDS` bindings, set by the Terraform variables `broker_pools` and `broker_provision_seconds`. `cantor-broker observe` reaches it with a `ws://` or `wss://` host. An observation costs one WebSocket connection (one request of the free allowance); an observer should close it rather than keep the Durable Object in use. An object that is evicted starts its totals again and answers `complete: false` for 35 s.
- Checked by `cantor.tests.brokerObservation` and `brokerSignals`, and for workerd by `tools/test/miniflare-broker/test.mjs` and `tools/test/miniflare_broker_test.sh`.

## External worker runtime identity

An operator starting `cantor-worker` separately must provide `CANTOR_UCM_RELEASE` in that worker's environment. Set it to the non-empty normalized release token of the UCM that built **that worker executable**, without forwarding the build tool's value. For an installed archive, obtain it from the worker's own `share/VERSION`; for example:

```sh
root=/opt/cantor-0.1.0
export CANTOR_UCM_RELEASE="$(sed -n 's/^ucm //p' "$root/share/VERSION")"
export CANTOR_WORKER_BIN="$root/libexec/cantor-worker"
"$CANTOR_WORKER_BIN" /var/lib/cantor/worker-store broker.example:8080 linux-x86_64
```

For a development worker built by `tools/dev.sh build`, use `export CANTOR_UCM_RELEASE="$(cat .cantor-dev/bin/.ucm-release)"` (or the corresponding `$CANTOR_DEV/bin/.ucm-release`). Integration tests do this before starting their standalone workers. The Linux worker image instead bakes its own pinned release into `ENV CANTOR_UCM_RELEASE` and verifies it against Linux `ucm version` during the image build; operators must not pass the macOS host release into that container.

The worker reads the variable lazily when a Function Action needs its runtime identity, and rejects a mismatched identity explicitly. There is no execution-time fallback to `ucm version` from `PATH`. Consequently, starting a worker without the variable still permits non-Function work, but Function execution requires this metadata; publication by the build tool has the same requirement.

## Spike: the broker on workerd (`tools/test/miniflare-broker/`)

`tools/deploy/cloudflare/broker/broker.ts` is the same broker as a Worker plus one Durable Object, run locally on workerd through Miniflare (`node run.mjs` prints `listening <port>`; types are stripped by Node, so there is no build step). It speaks the protocol of this document with one change of transport: a **WebSocket** per connection, one binary message per frame (the TCP frame without its length prefix; the payload encoding is unchanged). Workers cannot accept raw TCP connections, which is why the transport is the protocol question that this spike settles.

- Checked by `tools/test/miniflare-broker/test.mjs` (raw WebSocket clients and workers: protocol version rejection, no worker for the platform, routing, clients with the same job id, retry when a worker goes away, the attempt limit, lease expiry) and by `tools/test/miniflare_broker_test.sh` (the Unison worker and the Unison build tool through `ws://host:port`, `--broker ws://...`; a build runs, and without a worker it fails with the no-worker error). Both run in `tools/ci.sh`.
- The Unison side has a small WebSocket client (`packages/cantor-internal/61_link.u`: `Link` is TCP or WebSocket; the endpoint `ws://host:port` or `wss://host[:port]` (443 by default) selects it). The local Unison broker is unchanged (TCP).

Differences from the Unison broker, and what is open:

- The state (queues, registered workers, timers) lives in the memory of the Durable Object and the sockets are not hibernated. That is enough while connections are open, but an evicted object loses it: production needs the hibernation API with the state in storage and leases as alarms. One object serves all builds; sharding per build is not tried.
- The WebSocket client (cantor-329) speaks `wss://` (TLS with the Unison runtime's certificate checks; a connection type `Conn` that is plain or TLS, with a buffer because a TLS record can hold more than asked for), checks the server's `Sec-WebSocket-Accept` (RFC 6455 4.2.2), answers pings with pongs and ends on a close frame; fragments are joined. Checked end to end against a public echo server over `wss://` (`cantor.tests.websocket`, skipped without network) and against the workerd broker over `ws://`; a `wss://` broker of our own needs a deployed Worker (cantor-zc0). Not done: the close handshake (a close frame is not answered), a limit on the size of a message, custom CA certificates.
- Checked on Cloudflare (2026-12-25, Free plan, build tool and two workers on one macOS host, R2 as the store, `wss://`): builds ran, also after 240 s without one; a wrong token and a worker token used as a client token were refused; with no worker the job failed with the no-worker error.
- Latency there: a consumer of an early output started 2.2 to 2.9 s after the publication (three runs). The `hello-early` fixture then allowed 2 s, so its proof failed there although the Actions overlapped; it allows 6 s now (cantor-30pl).
- A second `terraform apply` that changed the Worker's code succeeded (the migration was not rejected), and a worker started before it served a build afterwards without being restarted.
- Cost and limits there, from the GraphQL Analytics API (`tools/deploy/cloudflare/metrics.py`) for 2026-12-25, the day of these small builds: the Worker had 20 requests (Free plan: 100,000 a day), no errors, and at most 1.2 ms of CPU time (Free plan: 10 ms). The plan costs nothing. The account's Worker is reported as `__unknown__`, and the counts were not reconciled with the connections made.
- The Durable Object datasets returned no data when first asked, shortly after those builds (nor did the dashboard). A day later they had them: 96 GB-s of duration and 208 incoming messages for 2026-12-25.
- Larger builds (2026-12-26, client and 8 workers on one macOS arm64 host, R2 as the store): 100 one-file Actions took 46 s with `-j 32`, 1000 took 188 s with `-j 200` (above the limit of 128 jobs in flight per connection); none failed. `test/e2e/hello-early` passed there in three runs with all its Actions executed.
- Usage on that UTC day, those builds and nine runs of `hello-early` together, against the daily limits of the Free plan ([pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/), [limits](https://developers.cloudflare.com/durable-objects/platform/limits/), read 2026-12-26):

  | | Measured | Limit |
  | --- | --- | --- |
  | Worker requests (one per connection) | 63 | 100,000 |
  | Durable Object requests: 63 connections and 2,673 incoming messages at 20:1 | about 197 | 100,000 |
  | Durable Object duration (375 s active at 128 MB) | 48 GB-s | 13,000 GB-s |
  | CPU time of the object, in total | 0.43 s | 30 s, renewed by each incoming message |
  | CPU time of the Worker, largest | 1.4 ms | 10 ms |
  | Memory of the object, largest | 4.1 MB | 128 MB |

  No CPU or memory limit was exceeded, and at most 9 WebSockets were open. The dataset counts every one of the 63 object requests as an error, with the status `clientDisconnected` or `responseStreamDisconnected`; no build failed, so this is taken to be how the closing of the connections is reported (not verified).
- What follows for one broker object: it cannot use up the duration alone (a whole day active is about 11,000 GB-s), though workers that stay connected keep it active and leave little of that allowance for other objects of the account. A connected idle peer pings every 10 s, about 430 billed requests a day. R2's free allowances run out well before the broker's ([Cloudflare deployment](../../../tools/deploy/cloudflare/README.md)).
- Decision (2026-12-27, cantor-k2wk): no hibernation and no state in storage for now. The usage above does not call for it, and a restarted object costs a resubmission, not a wrong result. Look again if usage nears the duration allowance (more than one broker object, or other objects in the account), or if lost builds from evicted objects are observed.
- Checked there on 2026-12-29 (cantor-8ufx):
  - Message size: frames of 1, 16 and 31 MiB were answered; 33 MiB closed the connection with 1009 (the limit is 32 MiB). The protocol's messages carry references.
  - Connections: 500 at once on the one object, none failed. The platform's limit was not approached.
  - Cold start: the first `observe` of an idle broker took 0.29 s and the following ones 0.18 s, the start of the process included.
  - Silent peer over `wss://`: the worker running a job was stopped (`SIGSTOP`); a second worker got the job and the build succeeded 53 s after the stop (35 s of silence and the 20 s command).
  - Restart during a build: the Worker's code was deployed again with a build running. The object was not replaced at once (70 s after the deployment it still held its state and accepted connections); about 5 minutes after it the connection closed, the build tool reconnected, submitted the 15 unfinished Actions again, and all 48 Actions succeeded.
- A build of more than 1000 Actions: 1100 one-line Actions with 4 workers and `-j 32` succeeded (138 s with the connection limit of cantor-zsbc, 160 s without, 1 retried request). Earlier attempts on the same host under a load average of 50 to 100 from other work failed with TLS handshake failures of the object store (cantor-iuqi, cantor-zsbc).
- It checks the same bearer tokens as the Unison broker ([authentication](#authentication-cantor-06y)). The deployment (`tools/deploy/cloudflare/broker.tf`, SQLite-backed Durable Object) sets `REQUIRE_TOKENS`, with which the Worker answers 503 until both token secrets exist.
- Cancellation, the base-environment question are as listed under "Not implemented" below.

## Spike: the unchanged Unison broker in a local workerd container

`tools/test/miniflare-container-broker/` validates another execution form: the existing Unison broker packaged as `linux/amd64` and managed by a local Miniflare Durable Object. Unlike the TypeScript spike above, this layer is only a transport and container lifecycle adapter:

```text
Unison build tool/worker
        │ binary WebSocket messages (broker frame bodies)
        ▼
Worker + Durable Object bridge (no scheduling or broker storage)
        │ raw 64-bit-length-prefixed frames
        ▼
ctx.container TCP port 8080 ──▶ unchanged linux/amd64 cantor-broker
```

The Worker buffers split/coalesced TCP reads, converts binary WebSocket messages to TCP frames, and propagates closure; a spike guard rejects frames over 64 MiB. The Durable Object starts the container with Internet disabled, sets an inactivity timeout, and monitors exit. It stores no queue, worker registration, lease, job or scheduler state. Broker bearer-token verification remains in Unison. Readiness is a complete stateless unsupported-version greeting and rejection, because awaiting local socket opening alone can outrun the actual broker listener. EOF propagation also needs explicit ordering: close the TCP writer, await remote socket closure for up to one second, then force local socket closure; an immediate force-close can cancel the EOF and hide worker loss from the broker.

This demonstrates that deploying a broker need not require porting its scheduler to TypeScript. Persistent CAS/Action Cache objects remain in the external build/worker store. A destroyed container disconnects its peers; a new incarnation starts with empty broker memory and no snapshot/recovery of stale jobs. As in the existing Unison broker, a job without visible early output can retry after worker loss, but worker loss after visible early publication is terminal.

Local prerequisites, pinned versions, commands, troubleshooting and exact verification scope are in the [spike README](../../../tools/test/miniflare-container-broker/README.md). `tools/test/miniflare_container_broker_test.sh` checks raw protocol/authentication/retry/cancellation/early-output/lifecycle behavior and real authenticated Unison builds through the bridge. These results are local only: the successful host used macOS arm64 with Colima/Rosetta emulation and Miniflare 5.20261217.1/workerd 1.20261217.1, not native x86_64 or Cloudflare deployment.

For cantor-zc0, the deployed follow-up must independently determine:

- real Cloudflare `wss://` connectivity and the deployed container API's TCP read/write/EOF behavior, including whether the one-second close grace has the same semantics;
- cold-start/image availability, container and Durable Object eviction/restart behavior, inactivity timeout interaction with live byte pumps, and how connected builds fail closed during every lifecycle transition;
- deployed connection/frame limits, latency, native x86_64 performance, availability and cost;
- production secret bindings and removal or protection of the spike's unauthenticated health/stop controls (a WebSocket byte pump is not a hibernation-friendly replacement for durable live-build recovery);
- whether this small adapter is preferable to completing the TypeScript broker. That choice should follow deployed evidence rather than the earlier TypeScript assumption.

## Sharing: fairness, limits and reports of waiting

Implements [sharing a broker and workers](../../spec/execution/scheduling.md#sharing-a-broker-and-workers). The unit is the **connection** (a client connection is one build run).

- **Fairness**: The queue of a platform holds the jobs in the order they were queued. When a worker is free, the broker takes, among the connections that have a job in that queue, the one that was **served least recently** (`State.served` holds the sequence number of each connection's last service; a new connection counts as never served) and hands it that connection's oldest queued job. This is a round robin over the connections with waiting jobs, work conserving (a lone connection gets every worker), counting jobs, not durations, without preemption. A job that returns to the queue after the loss of its worker keeps its connection's place in the order.
- **Limit on jobs in flight**: The broker (`cantor-broker <host> <port> <wait> [limit [report seconds]]`, default limit 128) counts the jobs of a connection that were submitted and have no result yet. Right after `hello-client` it sends `welcome <limit>`; the client waits for it when it connects. A `submit` beyond the limit is answered with a `result` whose response is an error: `the broker allows N jobs in flight per connection and this connection has that many: the job is refused`. The build tool has its own limit (default 64, `max-in-flight = "N"` in the settings, `--max-in-flight N`) and uses the lower of the two (`Client.limit`); a call beyond it waits in `Client.call` (an STM counter), in the order the calls came.
- **Connection gone**: When a client connection closes, the broker drops the queued jobs of that connection and sends `cancel` to the workers that run its jobs. A worker stops the command (exit status 143) and stays connected; its answer to the cancelled job is discarded.
- **Reports of waiting**: Every few seconds (`reportSeconds`, default 3) the broker sends each client that has jobs queued, per platform, `waiting <platform> <workers registered> <workers busy> <jobs waiting> <other connections waiting> <of those, served before this connection's next job>`. The build tool prints one line per report on **standard error** (so the output of a build is the same whether or not it waited): `[waiting] macos-arm64+macos-15: 4 of 4 workers busy, 12 jobs waiting, 2 other connections waiting; 1 of them are served before your next job`. "Served before" is an estimate from the order of last service. When the build tool's own limit holds Actions back, the client says `[waiting] N Actions are held back by the limit of L jobs in flight (own limit X, broker's limit Y)` at most every 5 seconds.
- **Checked by** `cantor.tests.brokerSharing` (fairness, limits and refusal, dropping on disconnect, the report, the build tool's limit) and, for the workerd broker, `tools/test/miniflare-broker/test.mjs` (the same behaviours with raw WebSocket clients and workers; `LIMIT` and `REPORT_SECONDS` are its settings).
- **Not done**: the broker does not bound how long a connection's queued jobs may wait; reports are per platform, not per job (a job's own place is not given, only the connection's next one); no weights or priorities (not part of the requirements).

## Authentication (cantor-06y)

Implements [authentication and roles](../../spec/distribution/broker-protocol.md#authentication-and-roles) with **bearer tokens, one set per role**.

- **Messages**: `hello-client <token> <protocol version>` and `hello-worker <platform id> <protocol version> <token> <capabilities>`. A rejected connection receives `rejected <reason>` (`unauthorized: the client token is missing or wrong`, `unauthorized: the worker token is missing or wrong`) and is closed; the client fails with `the broker rejected this client: ...`, the worker with `the broker rejected this worker: ...`. The version is checked before the token.
- **Broker configuration**: `CANTOR_BROKER_CLIENT_TOKENS` and `CANTOR_BROKER_WORKER_TOKENS` (comma separated; the environment, so they are not on the command line). Both or neither: with neither the broker is open (what a test or a trusted loopback setup runs); with only one the broker refuses to start. In the workerd broker they are the `CLIENT_TOKENS` and `WORKER_TOKENS` bindings (secrets in a deployment). Tokens are kept and compared as SHA-256 hashes, so a comparison reveals nothing of a secret. Several tokens per role allow rotation (add the new one, move the users over, remove the old one) and a token per CI runner or person, which is also how a credential is revoked.
- **Client and worker**: the token comes from `CANTOR_BROKER_TOKEN` (build tool) and `CANTOR_WORKER_TOKEN` (worker), never from `cantor.toml`, which is committed. The Linux worker container receives `CANTOR_WORKER_TOKEN`.
- **Local pool**: the build tool makes a random token pair for each build (`cantor.internal.pool.newToken`: 256 bits from the operating system's cryptographically secure source, `IO.randomBytes`; never the clock-based helper of the WebSocket masking keys), starts its broker with them and gives the worker token to the workers, so only the processes of that build can use the broker (another process of the machine could otherwise connect to the loopback port and take jobs). Nothing to configure. The tokens reach the pool's broker and workers through their **standard input** (`cantor-broker --tokens-from-stdin`: two lines, client and worker tokens; `cantor-worker ... --token-from-stdin`: one line; the container worker is run with `docker run -i`), never on a command line or in an `env` argument, because the argument list of a process is visible to every user of the machine (cantor-u30e; `tools/test/pool_args_test.sh` looks at all processes while a build runs). Environment variables remain the way to configure an external broker and worker.
- **Roles**: the two token sets are separate, so a client token does not register a worker and a worker token does not make a client. Checked by `cantor.tests.brokerAuth`, `tools/test/external_broker_test.sh` (a build against a broker with tokens: no token, a worker token as client token, a wrong worker token, then the right ones) and `tools/test/miniflare-broker/test.mjs`.
- **Transport**: the tokens authenticate but are not encrypted: the Unison broker speaks plain TCP and `ws://`. Over a network that is not trusted use `wss://` (the client speaks it) or a tunnel (SSH, WireGuard) in front of a TCP or `ws://` broker; a deployed Worker is reached over TLS by the platform, and its Access (service tokens) can sit in front of the token check.
- **Not done**: a scope narrower than the role (a worker token for some platforms only, a client token with a quota per person), issuing and rotating tokens by a command, an identity in the logs and the waiting reports (the token is not named).

## Retained local pools (not implemented)

The [resident engine design](../planning/resident-engine.md#retained-local-execution-pool-stage-2) retains
this Unison broker and its separate workers as an optimization. It does not create another scheduler or an
in-process Action path. Each build receives an independent client connection, finite grant, in-flight
accounting, cancellation boundary and fair share; engine ownership never merges sessions into one client.
The design adds owner/incarnation and compatibility checks, capacity budgets, idle worker replacement and
optional cold-reconstructible definition caches. A paused or unreachable engine retains its pool budget
until authenticated cleanup or authoritative native death proof; timeout cannot start a second retained
pool owner or cancel the first owner's work. Explicit non-resident recovery uses the existing bounded
per-build pool below without modifying the incumbent, and that route also remains the unmatched-credential
route.

## Not implemented

- Individual cancellation from the client (currently only when the connection is closed). Reaping child processes.
- How the build tool learns the base environment with a remote broker (currently it assumes the local pool and is the same as the build tool's host).
