# Cloudflare environment for cantor (Terraform)

Creates what the remote object store needs on Cloudflare, so that it can be tested close to production and copied by users:

| Created | Used as |
| --- | --- |
| an **R2 bucket** (default `cantor-test`) | the remote store: `cas/` and `action-cache/` (`CANTOR_REMOTE_STORE`) |
| an **account API token** limited to the objects of that bucket | the S3 credentials of the build tool and the workers (`CANTOR_S3_ACCESS_KEY`, `CANTOR_S3_SECRET_KEY`) |

The broker (a Worker and a Durable Object) is deployed separately with `wrangler`, not by Terraform: see [The broker](#the-broker).

## Steps

First, once: enable R2 in the dashboard (it has its own checkout), and create the token below.

```sh
cd tools/deploy/cloudflare
export CLOUDFLARE_API_TOKEN=...          # see "The token that runs Terraform"
terraform init
terraform apply -var account_id=<your account id> [-var bucket_name=...]

# the build tool and every worker:
export CANTOR_REMOTE_STORE="$(terraform output -raw CANTOR_REMOTE_STORE)"
export CANTOR_S3_ACCESS_KEY="$(terraform output -raw CANTOR_S3_ACCESS_KEY)"
export CANTOR_S3_SECRET_KEY="$(terraform output -raw CANTOR_S3_SECRET_KEY)"
export CANTOR_S3_REGION=auto
```

An externally started `cantor-worker` also needs `CANTOR_UCM_RELEASE`: set it from the `ucm` line in the **worker installation's own** `share/VERSION` (or from `.ucm-release` beside a development build), not from the build tool host. Function Actions require this metadata and perform no `PATH`-based UCM discovery at execution time; non-Function work does not. See [External worker runtime identity](../../../docs/design/distribution/broker.md#external-worker-runtime-identity) for startup examples and the Linux container rule.

Remove everything with one command: `terraform destroy` (the bucket is deleted together with its objects: `force_destroy`; it is a cache, everything in it is rebuilt by the next build).

## The broker

`broker/` is deployed with `wrangler` and is meant to run on the Workers Free plan (its Durable Object is SQLite-backed, the only kind that plan has).

```sh
cd tools/deploy/cloudflare/broker
npm ci
npx wrangler login                        # opens a browser
npx wrangler deploy                       # prints https://cantor-broker.<your subdomain>.workers.dev
npx wrangler secret put CLIENT_TOKENS     # paste a long random string (openssl rand -hex 32)
npx wrangler secret put WORKER_TOKENS     # another one
```

Until both secrets are set the broker answers 503 to everything. Then, with the remote store variables above on both sides:

```sh
# a worker (any machine that can run one)
CANTOR_WORKER_TOKEN=... "$CANTOR_WORKER_BIN" <store directory> wss://cantor-broker.<subdomain>.workers.dev <platform id>
# the build
CANTOR_BROKER_TOKEN=... cantor build --broker wss://cantor-broker.<subdomain>.workers.dev //...
```

Remove it with `npx wrangler delete`. The broker keeps its queues in memory: when Cloudflare restarts it (a deployment, for one), connections close, and workers and build tools connect again and resubmit.

## The token that runs Terraform

Create an **account** API token by hand in the dashboard (Manage account → Account API tokens → Create token, starting from scratch), with the account permissions **Workers R2 Storage: Edit** and **Account API Tokens: Edit** (the second lets Terraform create the bucket token). Creating account tokens needs the Super Administrator role or the API Token Provisioning capability. Use it only for `terraform`; do not put it in a file of the repository.

## State and secrets

- The state is a local file in this directory: run `apply` in a checkout that stays (not a temporary git worktree), or the resources can no longer be destroyed by Terraform.
- The state holds the **token value** (and so the S3 secret) in clear text. Treat `terraform.tfstate` as a secret: it is ignored by git here (`.gitignore`), and for anything shared use a remote backend with encryption and access control (for example an R2 bucket of its own, or Terraform Cloud) instead of the local file.
- The outputs `CANTOR_S3_SECRET_KEY` is marked sensitive: it is not printed by `apply`; ask for it with `terraform output -raw`.
- The secret is not accepted in `cantor.toml` (committed): only the environment variables above.
- Rotate by `terraform apply -replace=cloudflare_account_token.r2_objects`.

## What is verified

`apply` has been run against a real account with provider `cloudflare/cloudflare` 5.30, and its outputs work for builds against R2 (see [the design](../../../docs/design/storage/cloudflare.md)). `destroy` removed everything, including a bucket that still held objects.
