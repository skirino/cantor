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
- Verified against `scripts/test/s3_test_server.py`, a test server that verifies the signatures (`scripts/test/remote_store_test.sh`), and against the worked example of the AWS documentation for the signature. Not verified against R2 itself or over TLS: that needs an account; the first check there is a build with `CANTOR_REMOTE_STORE=https://<account>.r2.cloudflarestorage.com/<bucket>`.
- A small object (up to 256 KB) is uploaded with one create-only `PUT`, without a `HEAD` first (cantor-xfw); the requests of a tree's files run with a bound (`CANTOR_IO_JOBS`).

## Tree packs (`src/52_tree.u`)

For a remote store, a tree with at least 32 file/symlink entries uses a pack; a local-only store and a smaller tree retain the per-file path. `CANTOR_TREE_PACKS=0` disables packs for measurements and a compatible rollout. The tree manifest and every Artifact/Action digest remain unchanged.

- `packs/<xx>/<manifest-content-digest>` contains the text `cantor-tree-pack-v1` and a canonical list of byte strings in manifest order. Paths and executable/symlink markers come from the manifest, not a second directory encoding. The decoder rejects truncation, trailing bytes, a different entry count, and bytes that do not match the file digest in the manifest. A downloaded pack is split into verified objects in the local CAS before materialization.
- This is **replacement**, not an additional copy: a packed tree does not upload its members as individual remote `cas/` objects. Upload publishes the pack before the manifest (and the ActionResult remains last). Download tries the pack first; an absent pack falls back to the old per-file objects for trees written without packs, while a malformed or corrupt pack is an error.
- Action Cache completeness checks the pack of a large tree instead of every member. If the pack is absent, the check and materialization fall back to the old closure. An independent file, stdout, and stderr still use the ordinary CAS path.
- A file selected by `tree.subpath` is read from the parent pack and promoted to an individual remote CAS object, because its digest subsequently crosses the worker protocol without the parent tree. A directory subpath gets a fresh manifest as before and either its member objects or an independent child pack. Child packs contain their own bytes rather than parent references: parent references would not change the child manifest, but would add provenance and lifetime coupling. Selecting a subpath may therefore fetch/upload the whole parent/child pack.
- New readers can read old unpacked trees, but an old reader cannot read a pack-only tree. Deploy readers with packs disabled first, then enable pack writes after every worker is upgraded. `CANTOR_TREE_PACKS=0` restores the interoperable writer format without changing Action keys.

Version 1 whole packs remain readable. New writers use a version 2 **pack index and content-addressed chunks**:

- `pack-indexes/<xx>/<manifest-content-digest>` starts with `cantor-tree-pack-index-v2`. It holds the total logical byte count and an ordered canonical list of `(chunk content digest, byte length)` pairs. The separate key family avoids create-only collisions with a version 1 pack for the same manifest. A reader probes this index, then the version 1 `packs/` key, and only then selects the legacy per-file fallback.
- A `pack-chunks/<xx>/<chunk-content-digest>` object contains at most `CANTOR_TREE_PACK_CHUNK_BYTES` (default 16 MiB, maximum accepted 64 MiB) of raw bytes. Its digest is verified on receipt. Chunks are published before the index, which is therefore the commit marker for Action Cache availability; ordinary publication never leaves an index pointing to an unpublished chunk. Identical chunks across tree versions are sent at most once by subsequent writers that see the existing object.
- Concatenating the chunks produces exactly the version 1 logical byte stream: the version 1 pack magic, the entry count, and length-prefixed file bytes in manifest order. ArtifactTree manifests, their digests, paths, modes, and Action keys do not change. The decoder checks the index, chunk lengths and digests, framing, entry count, total length, trailing bytes, and every file digest. Each restored file is written incrementally to its ordinary local CAS object before it can be materialized.
- Upload reads files and download writes files in bounded pieces. Chunk assembly and S3 request/response bodies are therefore bounded by the chunk limit; the index grows only with the chunk count. After reconstructing each file, a streaming system SHA-256 command (`sha256sum`, `shasum`, or `openssl`, selected by absolute path) verifies its manifest digest. Files stay in a store-local staging directory until the entire stream, including its end, has passed validation; only then are they atomically published into the CAS, so a rejected pack cannot become a complete local tree on the next attempt. File handles are bracketed and staging is recursively removed after both successful and failed attempts, preserving the original decoding error. Version 1 decoding retains its old whole-pack cost solely as a compatibility path. Ordinary file ingestion outside pack assembly still has its pre-existing one-file-at-a-time cost.
- A same-length one-file edit normally changes only the fixed-offset chunks containing that file, so unchanged chunks continue to be shared. A length change can move all later file bytes across fixed chunk boundaries; this representation deliberately favors an index independent of paths over content-defined chunking. Whole or directory-subpath restoration consumes the chunk stream; a selected file is still promoted to standalone CAS and a selected large directory still gets an independent child index. Exploiting byte ranges to fetch only selected chunks is not required by this format and is left for a later optimization.
- New readers accept unpacked trees, version 1 packs, and version 2 chunks. Old readers do not understand a version 2 index, so deployment still upgrades every reader first; `CANTOR_TREE_PACKS=0` remains the interoperable writer mode. `CANTOR_TREE_PACK_FORMAT=1` selects the legacy whole-pack writer for compatibility tests, not as the large-tree default.

Packs and chunks have no local persistent copy and require no local GC change. Remote GC must retain a chunk while any live pack index references it; that lifecycle remains part of the separate remote-GC open problem.

## Limits of local development

Local development can use Miniflare / workerd and local resources, but it does not completely reproduce the cloud side's latency, cold start, cache locality, resource limits, failures, and authentication. Functional verification is separated from performance and failure evaluation, and the latter is also measured after deployment.

Reference: [Workers local development](https://developers.cloudflare.com/workers/local-development/).

## Unverified assumptions and open questions

- Whether the Unison worker and dynamic definition loading work on Cloudflare Containers.
- The details of Durable Object shards, dedup / lease, and eventual consistency.
- R2's effective latency, the effect of bulking, and the operation of bucket placement / jurisdiction.
- The semantics of failures and retries are treated as open questions of [scheduling](../../spec/execution/scheduling.md) and [broker protocol](../../spec/distribution/broker-protocol.md).

## Setting it up (Terraform)

`scripts/deploy/cloudflare/` (README there) creates the R2 bucket and an API token limited to its objects, and outputs `CANTOR_REMOTE_STORE`, `CANTOR_S3_ACCESS_KEY` and `CANTOR_S3_SECRET_KEY` (the secret is the SHA-256 of the token value, as R2's S3 API defines it). The Worker + Durable Object broker is planned to be deployed with `wrangler` (code and migrations) while Terraform keeps the infrastructure and secrets; that part belongs to cantor-zc0. The state holds the token value: see the README for its protection.
