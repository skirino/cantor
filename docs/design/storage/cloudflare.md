# Cloudflare: R2 / Workers / Durable Objects / Containers

## Purpose and scope

Defines the Cloudflare configuration as a leading backend candidate for object storage and remote execution. Clarifies the role of each service, R2 conditional write, Durable Object shards, placement, the ephemeral disk of containers, and the limits of local development. Feasibility and performance are subjects of verification, and final adoption is not presupposed.

## Roles

| Role | Candidate |
| --- | --- |
| Persistent storage for the CAS, blobs, and the Action Cache | R2 |
| Authentication, routing, submission, and result retrieval API | Cloudflare Workers |
| Job state, dedup, lease, worker coordination | Durable Objects |
| Actual execution of Actions | Containers / hosts that run Unison workers. Cloudflare Containers is also a candidate |

The name Cloudflare Workers is distinguished from the build system's remote execution worker. Ordinary Workers are suited to the broker / API, and the Unison worker that runs compilers and the like is treated as a separate execution process.

On R2 as well, the logical separation of `cas/`, `unison-objects/`, and `action-cache/` is maintained. Huge bytes are not placed in Durable Objects or broker messages; the control side handles only references to the entities on object storage.

## R2 and conditional write

R2 supports S3 API conditional writes, and their use for create-only puts of the CAS and the like can be considered. However, this is a backend capability that R2 provides, and it is not a substitute for content digests or ETags. The CAS principles are defined by [CAS](../../spec/storage/cas.md), the authoritative source.

Client-side digest verification, references to entities on object storage, and the broker's opaque-payload principle are maintained. Unison features such as `Value.load` alone do not automatically connect to R2; a definition synchronization protocol and a storage adapter are needed.

Reference: [R2 conditional operations](https://developers.cloudflare.com/r2/api/s3/conditional-operations/).

## Durable Object shards

Durable Objects are used for job state, dedup, lease, and worker coordination, and are not made a place that interprets Action payloads. All builds are not concentrated into a single global Durable Object, to avoid creating a bottleneck.

Initially, shards such as per-build are chosen, so that they can be split later. This is an initial candidate and is not a description that finalizes lease granularity or eventual consistency during failures. It is designed together with the open questions of the broker protocol.

Reference: [Durable Objects](https://developers.cloudflare.com/durable-objects/what-are-durable-objects).

## Containers / hosts and ephemeral disk

Cloudflare Containers can handle arbitrary languages and runtimes and a full filesystem, so they are verified as a place to run the Unison worker. Whether they can actually be adopted, cold start, resource constraints, and the connection to the broker are confirmed by experiments.

A container disk is ephemeral in principle, so the following are distinguished.

- The warmness of the worker-local definition / code cache
- Re-fetching due to container restart or cache expiry
- The persistence of shared objects on R2 and the like
- Retention / GC of the CAS / Action Cache

The loss of a local cache is not treated as identical to the loss of a remote object. The effect of worker cache warmness and cold start on execution time is measured.

Reference: [Cloudflare Containers](https://developers.cloudflare.com/containers/).

## Bucket placement and measurement

A single R2 bucket does not live in a single region. The bucket's data placement / jurisdiction and the distance and latency between worker and storage are confirmed through operation and measurement.

Including scaling up to 10,000 to 100,000 targets and measuring it, at least the following are measured.

- The number of operations, latency, and throughput for many small files
- Fetching of objects / code / caches and cache locality
- The effect of worker cold start and ephemeral disk
- Behavior including cloud-side resource limits, failures, and authentication

## First implementation: S3 client (`src/49_s3.u`, `src/50_store.u`, `src/54_acache.u`)

- The build tool and the workers talk to R2 (or any S3-compatible service) through the S3 API: path-style addressing, AWS Signature Version 4, HTTP/1.1 with one connection per request, TLS for `https` (Unison's `Tls`). The Unison base library has no HTTP client, so this is a small one.
- Configuration is the environment, identical for the build tool and every worker: `CANTOR_REMOTE_STORE=http(s)://host[:port]/bucket`, `CANTOR_S3_ACCESS_KEY`, `CANTOR_S3_SECRET_KEY`, `CANTOR_S3_REGION` (default `auto`, what R2 expects). The credentials are deliberately not a `cantor.toml` setting (the file is committed). The Linux worker container receives the variables.
- The local store directory stays: it holds scratch space and sandboxes and is a read-through copy. `cas.get` reads locally, then from the bucket (the content digest is verified before use, then it is kept locally); `cas.put` writes locally and uploads with `If-None-Match: *` after a HEAD (a 412 means it is there); the Action Cache entry is uploaded after its outputs. With no remote store configured nothing changes.
- `plan-cache/` is not uploaded (the spec keeps it local). `unison-objects/` does not exist yet (the frontend codebase is local), so nothing goes to it.
- Verified against `scripts/s3_test_server.py`, a test server that verifies the signatures (`scripts/remote_store_test.sh`), and against the worked example of the AWS documentation for the signature. Not verified against R2 itself or over TLS: that needs an account; the first check there is a build with `CANTOR_REMOTE_STORE=https://<account>.r2.cloudflarestorage.com/<bucket>`.
- A small object (up to 256 KB) is uploaded with one create-only `PUT`, without a `HEAD` first (cantor-xfw); the requests of a tree's files run with a bound (`CANTOR_IO_JOBS`).

## Tree packs (`src/52_tree.u`)

For a remote store, a tree with at least 32 file/symlink entries uses a pack; a local-only store and a smaller tree retain the per-file path. `CANTOR_TREE_PACKS=0` disables packs for measurements and a compatible rollout. The tree manifest and every Artifact/Action digest remain unchanged.

- `packs/<xx>/<manifest-content-digest>` contains the text `cantor-tree-pack-v1` and a canonical list of byte strings in manifest order. Paths and executable/symlink markers come from the manifest, not a second directory encoding. The decoder rejects truncation, trailing bytes, a different entry count, and bytes that do not match the file digest in the manifest. A downloaded pack is split into verified objects in the local CAS before materialization.
- This is **replacement**, not an additional copy: a packed tree does not upload its members as individual remote `cas/` objects. Upload publishes the pack before the manifest (and the ActionResult remains last). Download tries the pack first; an absent pack falls back to the old per-file objects for trees written without packs, while a malformed or corrupt pack is an error.
- Action Cache completeness checks the pack of a large tree instead of every member. If the pack is absent, the check and materialization fall back to the old closure. An independent file, stdout, and stderr still use the ordinary CAS path.
- A file selected by `tree.subpath` is read from the parent pack and promoted to an individual remote CAS object, because its digest subsequently crosses the worker protocol without the parent tree. A directory subpath gets a fresh manifest as before and either its member objects or an independent child pack. Child packs contain their own bytes rather than parent references: parent references would not change the child manifest, but would add provenance and lifetime coupling. Selecting a subpath may therefore fetch/upload the whole parent/child pack.
- New readers can read old unpacked trees, but an old reader cannot read a pack-only tree. Deploy readers with packs disabled first, then enable pack writes after every worker is upgraded. `CANTOR_TREE_PACKS=0` restores the interoperable writer format without changing Action keys.

The current whole-object I/O holds a pack and its decoded members in memory. A one-file change creates a new full pack, and a child pack duplicates the selected bytes: this trades per-file deduplication and memory for bounded request counts. Streaming/chunked packs and sharing between compatible packs are possible later formats, not hidden changes to manifest v1. Packs have no local persistent copy and require no local GC change; remote GC remains a separate open problem.

## Limits of local development

Local development can use Miniflare / workerd and local resources, but it does not completely reproduce the cloud side's latency, cold start, cache locality, resource limits, failures, and authentication. Functional verification is separated from performance and failure evaluation, and the latter is also measured after deployment.

Reference: [Workers local development](https://developers.cloudflare.com/workers/local-development/).

## Unverified assumptions and open questions

- Whether the Unison worker and dynamic definition loading work on Cloudflare Containers.
- The details of Durable Object shards, dedup / lease, and eventual consistency.
- R2's effective latency, the effect of bulking, and the operation of bucket placement / jurisdiction.
- The semantics of failures and retries are treated as open questions of [scheduling](../../spec/execution/scheduling.md) and [broker protocol](../../spec/distribution/broker-protocol.md).

## Setting it up (Terraform)

`deploy/cloudflare/` (README there) creates the R2 bucket and an API token limited to its objects, and outputs `CANTOR_REMOTE_STORE`, `CANTOR_S3_ACCESS_KEY` and `CANTOR_S3_SECRET_KEY` (the secret is the SHA-256 of the token value, as R2's S3 API defines it). The Worker + Durable Object broker is planned to be deployed with `wrangler` (code and migrations) while Terraform keeps the infrastructure and secrets; that part belongs to cantor-zc0. The state holds the token value: see the README for its protection.
