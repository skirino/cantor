# Cloudflare environment for cantor (Terraform)

Creates what the remote object store and the broker need on Cloudflare, so that it can be tested close to production and copied by users:

| Created | Used as |
| --- | --- |
| an **R2 bucket** `<name_prefix>-data` (default prefix `cantor-test`) | `cas/` and the tree packs (`CANTOR_REMOTE_STORE`): the build tool and workers write it |
| an **R2 bucket** `<name_prefix>-control` | `action-cache/` and `unison-objects/` (`CANTOR_REMOTE_CONTROL_STORE`): only the build tool writes it |
| two **account API tokens** limited to the objects of these buckets | the S3 credentials of the build tool (both buckets read-write) and of the workers (control bucket read-only) |
| a **Worker** with a **Durable Object** (default `cantor-broker`), public on `workers.dev` | the broker (`--broker wss://...`) |
| three random **broker tokens** | `CANTOR_BROKER_TOKEN` (build tool), `CANTOR_WORKER_TOKEN` (workers), `CANTOR_BROKER_OBSERVER_TOKEN` (reading demand: `cantor-broker observe wss://<broker host> 443`) |

## Steps

First, once: enable R2 in the dashboard (it has its own checkout), register the account's `workers.dev` subdomain (Workers & Pages), and create the token below. `terraform` runs `node` (22.13 or later).

```sh
cd tools/deploy/cloudflare
export CLOUDFLARE_API_TOKEN=...          # see "The token that runs Terraform"
terraform init
terraform apply -var account_id=<your account id> -var workers_subdomain=<subdomain> [-var name_prefix=...]

# the build tool and every worker:
export CANTOR_REMOTE_STORE="$(terraform output -raw CANTOR_REMOTE_STORE)"
export CANTOR_REMOTE_CONTROL_STORE="$(terraform output -raw CANTOR_REMOTE_CONTROL_STORE)"
# the build tool (a worker takes CANTOR_WORKER_S3_ACCESS_KEY and CANTOR_WORKER_S3_SECRET_KEY instead):
export CANTOR_S3_ACCESS_KEY="$(terraform output -raw CANTOR_S3_ACCESS_KEY)"
export CANTOR_S3_SECRET_KEY="$(terraform output -raw CANTOR_S3_SECRET_KEY)"
export CANTOR_S3_REGION=auto
export CANTOR_REMOTE_REFRESH_DAYS="$(terraform output -raw CANTOR_REMOTE_REFRESH_DAYS)"
```

An externally started `cantor-worker` also needs `CANTOR_UCM_RELEASE`: set it from the `ucm` line in the **worker installation's own** `share/VERSION` (or from `.ucm-release` beside a development build), not from the build tool host. Function Actions require this metadata and perform no `PATH`-based UCM discovery at execution time; non-Function work does not. See [External worker runtime identity](../../../docs/design/distribution/broker.md#external-worker-runtime-identity) for startup examples and the Linux container rule.

The variables can be kept in `terraform.tfvars` (ignored by git) instead of `-var`.

The workers that the build tool starts itself (the local pool) use its credentials: they run on its machine.

Check the permissions after the first `apply` (writes two small objects under `check/`, one of which must be refused):

```sh
./check_access.sh
```

Remove everything with one command: `terraform destroy` (the buckets are deleted together with their objects: `force_destroy`; they are caches, everything in them is rebuilt by the next build).

## Volunteer workers

Developers' machines can serve as workers ([design](../../../docs/design/execution/volunteer-workers.md)). Each owner gets a broker token and R2 credentials of their own:

```sh
terraform apply -var account_id=... -var 'volunteers=["alice","bob"]'   # or in terraform.tfvars
terraform output -json volunteers                                       # what to hand to each owner
```

To revoke, remove the name and apply. The R2 token is deleted at once; the deployed broker takes the new list when it has been replaced, which took about 5 minutes after a deployment when measured, and until then it still serves the old token. `cantor cache withdraw <name>` removes the Action results that the owner's machines produced.

## Expiry of cached objects

The buckets delete objects `remote_cache_days` (default 30) after they were written. Set `CANTOR_REMOTE_REFRESH_DAYS` on the build tool and every worker, so that objects in use are rewritten before that (see [the design](../../../docs/design/storage/cloudflare.md#expiry-of-the-remote-store)). This bounds the age of what is stored, not its size.

## Staying within the free allowances

R2 gives, per month and for Standard storage, 10 GB-month, 1 million Class A operations (writes, copies) and 10 million Class B operations (reads, `HEAD`); use beyond that is billed, not stopped ([pricing](https://developers.cloudflare.com/r2/pricing/), read 2026-12-26). A build of 100 one-file Actions, counted with `CANTOR_REMOTE_REFRESH_DAYS=15`:

| Build | Class A | Class B |
| --- | --- | --- |
| nothing cached | 303 | 210 |
| cached in the bucket, empty local store | 100 | 809 |
| cached in the local store | 0 | 1 |

A build does not send again what its local store recorded as sent ([design](../../../docs/design/storage/cloudflare.md)), so builds on a machine or CI runner that keeps its store cost almost nothing. Builds that start with an empty store are what counts: about 10,000 of the middle row or 3,300 of the first fit in a month (Class A), and a build of 10,000 Actions would take about 100 times as much if it scales linearly. Stored bytes depend on the size of the outputs and are not estimated here; look at the bucket's metrics.

## The broker

It runs on the Workers Free plan (its Durable Object is SQLite-backed, the only kind that plan has). With the remote store variables above on both sides:

```sh
# a worker (any machine that can run one)
CANTOR_WORKER_TOKEN="$(terraform output -raw CANTOR_WORKER_TOKEN)" "$CANTOR_WORKER_BIN" <store directory> "$(terraform output -raw CANTOR_BROKER)" <platform id>
# the build
CANTOR_BROKER_TOKEN="$(terraform output -raw CANTOR_BROKER_TOKEN)" cantor build --broker "$(terraform output -raw CANTOR_BROKER)" //...
```

The broker keeps its queues in memory: when Cloudflare restarts it (a deployment, for one), connections close, and workers and build tools connect again and resubmit.

To see what Cloudflare measured (requests, errors, CPU time, Durable Object usage), give the token below the account permission **Account Analytics: Read** as well and run `python3 metrics.py [days back]`.

## The token that runs Terraform

Create an **account** API token by hand in the dashboard (Manage account → Account API tokens → Create token, starting from scratch), with the account permissions **Workers R2 Storage: Edit**, **Account API Tokens: Edit** (to create the bucket tokens) and **Workers Scripts: Edit** (to deploy the broker). Creating account tokens needs the Super Administrator role or the API Token Provisioning capability. Use it only for `terraform`; do not put it in a file of the repository.

## State and secrets

- The state is a local file in this directory: run `apply` in a checkout that stays (not a temporary git worktree), or the resources can no longer be destroyed by Terraform.
- The state holds the **token value** (and so the S3 secret) and the broker tokens in clear text. Treat `terraform.tfstate` as a secret: it is ignored by git here (`.gitignore`), and for anything shared use a remote backend with encryption and access control (for example an R2 bucket of its own, or Terraform Cloud) instead of the local file.
- The secret outputs are marked sensitive: they are not printed by `apply`; ask for it with `terraform output -raw`.
- The secret is not accepted in `cantor.toml` (committed): only the environment variables above.
- Rotate by `terraform apply -replace=cloudflare_account_token.r2_build` (or `r2_worker`).

## What is verified

The R2 part has been applied to and destroyed on a real account, and builds against R2 work with its outputs (see [the design](../../../docs/design/storage/cloudflare.md)). The broker has been deployed with it and builds have run through it (see [the broker design](../../../docs/design/distribution/broker.md)).

The two-bucket form with its two tokens has been applied to a real account, and `check_access.sh` passed there.
