# Local container-backed broker spike

This directory runs the **unchanged Unison `cantor-broker` executable** in a `linux/amd64`
container managed by a Durable Object under local Miniflare/workerd. It is a functional spike,
not a deployed service.

The Worker converts each binary WebSocket message to/from the broker's raw 64-bit big-endian
TCP framing over `ctx.container.getTcpPort(8080)`. The Durable Object performs container startup,
readiness, an inactivity timeout and test-only destruction. It has no authentication, routing,
queues, retry logic, scheduler state or Durable Object storage. Authentication remains in the
Unison broker. The container has Internet access disabled. CAS and Action Cache data stay in the
build tool/worker store on the host, not in the broker image.

## Prerequisites

- Node.js with the locked npm dependencies (`node` and `npm`, or `mise exec -- node/npm`).
- A Docker-compatible engine supported by Miniflare Containers.
- An engine capable of building and running `linux/amd64`. On Apple Silicon this is emulation,
  not native x86_64 verification.
- Sufficient VM memory for the UCM bundle step. A 2 GiB Colima VM failed locally with:

  ```text
  /usr/local/bin/ucm: line 4: 41 Killed "${unison_root}/unison/unison" "$@"
  ERROR: process ... "ucm version" ... did not complete successfully: cannot allocate memory
  ```

The successful Apple Silicon setup used Colima 0.10.3, an 8 GiB VM and Rosetta:

```sh
colima start cantor-amd64 --arch aarch64 --cpu 4 --memory 8 --disk 20 \
  --vm-type vz --vz-rosetta --activate=false
export DOCKER_HOST="unix://$HOME/.colima/cantor-amd64/docker.sock"
```

On another Docker setup, set `DOCKER_HOST` (or `CANTOR_DOCKER_HOST` for the launcher) to that
engine instead. `build-image.sh` and the Docker cleanup commands use the Docker CLI context;
exporting `DOCKER_HOST` for the whole command is therefore the simplest option.

Install the exact JavaScript dependencies and build the image:

```sh
cd tools/test/miniflare-container-broker
npm ci --no-audit --no-fund
./build-image.sh
```

The two-stage build downloads Linux x64 UCM `release/2.0.2`, snapshots the current development
codebase, bundles `cantor/main:cantor.internal.broker.main`, and checks that the resulting image reports
`linux/amd64`. The Debian base is pinned by digest. Workerd expects its egress sidecar to exist
already; the build script pre-pulls this exact image because the runtime did not reliably pull a
missing sidecar during startup:

```text
cloudflare/proxy-everything:3cb1195@sha256:0ef6716c52430096900b150d84a3309d6cd2319dae7987128c85d0733e3c8
```

## Run

The focused suite rebuilds the image and checks both raw protocol clients and real Unison
clients/workers:

```sh
export DOCKER_HOST="unix://$HOME/.colima/cantor-amd64/docker.sock"
tools/test/miniflare_container_broker_test.sh
```

To run only the raw suite after building:

```sh
cd tools/test/miniflare-container-broker
npm test
```

For a standalone authenticated broker on an ephemeral port:

```sh
cd tools/test/miniflare-container-broker
CANTOR_BROKER_CLIENT_TOKENS=ci-token \
CANTOR_BROKER_WORKER_TOKENS=pool-token \
WAIT_SECONDS=3 npm start
# prints: listening <port>
```

Connect `cantor` or `cantor-worker` to `ws://127.0.0.1:<port>` with
`CANTOR_BROKER_TOKEN=ci-token` or `CANTOR_WORKER_TOKEN=pool-token` respectively. `GET /health`
starts the container if needed, performs the readiness exchange and returns an ephemeral
incarnation UUID. `POST /__spike/stop` destroys the container for the lifecycle check. These
unauthenticated loopback-only test controls must not be exposed by a deployment.

The launcher owns uniquely named Docker resources. On signal or standard-input EOF it destroys
the container, disposes Miniflare, then removes any residual broker/proxy containers whose names
contain its unique worker name; Docker operations have 10-second bounds. After a host crash,
manual cleanup may still be necessary:

```sh
docker ps -a --filter name=cantor-miniflare-broker-
```

## Locally verified environment and results

On 2026-12-23 the successful run used macOS arm64, Node v26.13.1, npm 11.20.0,
Miniflare 5.20261217.1, workerd 1.20261217.1, ws 8.21.0, UCM release/2.0.2
(built 2026-11-22), Docker client 29.10.1/server 29.5.2 and the Colima configuration above.
The focused suite reported both `MINIFLARE CONTAINER BROKER PROTOCOL OK` and
`MINIFLARE CONTAINER BROKER BUILD OK`. It verified protocol rejection, authentication and role
separation, routing and per-client job IDs, worker-loss retry and attempt bounds, lease expiry,
fairness, cancellation, waiting reports, early-output ordering and terminal loss, fresh container
restart, and real authenticated builds with early-output overlap. Killing the real workers made
an uncached build fail with `no worker is registered` rather than running locally.

Miniflare may print `Unable to fetch the Request.cf object` and a `self-signed certificate in
certificate chain` warning in a proxied development environment. This suite does not use
`Request.cf`; those warnings did not affect the local protocol results.

## Important local behavior

- TCP reads may split or coalesce frames. The bridge buffers until an exact frame is available
  and bounds a frame to 64 MiB. WebSocket messages arriving as `Blob` are converted to bytes.
- `await socket.opened` only proves local socket setup; it can precede the broker listener.
  Readiness sends a stateless `hello-worker` with unsupported protocol version zero and requires
  the real rejection frame. It performs no registration and creates no job state.
- On WebSocket loss, close the socket's writer, wait for `socket.closed` for up to one second,
  and only then force `Socket.close()`. Calling `close()` immediately cancels the writer's EOF
  before workerd's container RPC delivers it; that left the broker unaware of worker loss and
  prevented prompt retry. This close ordering is part of the bridge, not a scheduler timeout.
- Container destruction disconnects the connected clients/workers. A subsequent start has a new
  incarnation and empty in-memory broker state; the test confirms that the old job is not
  restored. There is deliberately no stale-queue snapshot/recovery path.

No Cloudflare account, credentials, deployment or `wss://` container broker was used. Emulation
on arm64 is not native x86_64 validation. Production lifecycle, availability, cold-start limits,
connection/message limits, cost and real deployed WSS behavior remain for cantor-zc0.
