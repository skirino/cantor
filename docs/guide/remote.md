# Remote cache and broker

Two independent things:

- A **remote store** (an S3-compatible bucket) shares results between machines.
- A **broker** hands commands to **workers**, which may run on other machines.

Without either, a build uses the local store and starts its own workers.

## Remote cache

Set these for the build (and for every worker you start yourself):

```sh
export CANTOR_REMOTE_STORE=https://host/bucket     # or remote-store in the settings
export CANTOR_S3_ACCESS_KEY=...
export CANTOR_S3_SECRET_KEY=...
export CANTOR_S3_REGION=auto                       # the default
```

A build reads and writes the remote cache like the local one. To let a developer machine read what CI built without adding to it, use `--remote-cache=ro` (or `remote-cache = "ro"`). Files that a remote worker needs are still uploaded. If the store expires objects, set `CANTOR_REMOTE_REFRESH_DAYS` to less than its lifetime, so that objects in use are written again.

A request that fails for a passing reason is retried; one that makes no progress for `CANTOR_REMOTE_TIMEOUT_SECONDS` (default 60) is given up. If the store stays unusable the build fails; to build without it, unset `CANTOR_REMOTE_STORE` or set `remote-store = "off"`.

Whoever can write to the bucket can put a wrong result into the cache that others use: give write access only to those you trust.

To keep workers from doing that, name a second bucket for the cached results and the published functions, and give workers credentials that can only read it:

```sh
export CANTOR_REMOTE_CONTROL_STORE=https://host/second-bucket   # or remote-control-store in the settings
```

## External broker

The executables are in `libexec/` of an installation. Start a broker, then workers, then build:

```sh
# the arguments: listen address, port, seconds a job waits when no worker fits.
# The broker ends when its standard input closes.
tail -f /dev/null | libexec/cantor-broker 0.0.0.0 8080 30

# on each worker machine
export CANTOR_UCM_RELEASE="$(sed -n 's/^ucm //p' share/VERSION)"   # needed for Function Actions
libexec/cantor-worker /var/lib/cantor/store broker.example:8080 linux-x86_64

# the build
cantor build --broker broker.example:8080 //...
```

- Workers see the build's files through a store: with a remote store, give workers on any machine the same one. Without it, run the workers on the build's machine and give them the build's local store directory (set `store` in the settings to choose it).
- A worker runs what the broker sends it. Protect the broker with tokens: start it with `CANTOR_BROKER_CLIENT_TOKENS` and `CANTOR_BROKER_WORKER_TOKENS` (comma separated, both or neither), give builds `CANTOR_BROKER_TOKEN` and workers `CANTOR_WORKER_TOKEN`.
- The connection is not encrypted. Over an untrusted network use a tunnel, or a `wss://` broker.
- If the broker cannot be reached the build fails; it does not fall back to local workers.
- To build for another platform than your machine's (or for workers whose base system differs), name the base environment of those workers in a settings file. Each worker prints its platform id, `<platform>+<base environment>`, when it starts:

  ```toml
  [base-environments]
  linux-x86_64 = "linux-3f2a..."
  ```

  It is part of the cache key, and only workers with that id get the jobs.

`[waiting] ...` lines on standard error say why jobs are not running yet.

A developer machine can also be offered to the broker as workers: [`cantor volunteer`](commands.md#volunteer-workers).

## Cloudflare

[`tools/deploy/cloudflare`](../../tools/deploy/cloudflare/README.md) creates an R2 bucket and a broker on Workers with Terraform, and shows the variables to set.
