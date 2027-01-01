# Cloudflare: R2 / Workers / Durable Objects / Containers

## Purpose and scope

Defines the Cloudflare configuration as a leading backend candidate for object storage and remote execution. Clarifies the role of each service, R2 conditional write, Durable Object shards, placement, the ephemeral disk of containers, and the limits of local development. Feasibility and performance are subjects of verification, and final adoption is not presupposed.

## Roles

| Role | Candidate |
| --- | --- |
| Persistent storage for the CAS, blobs, and the Action Cache | R2 |
| Authentication, routing, submission, and result retrieval API | Cloudflare Workers |
| Job state, lease, worker coordination | Durable Objects |
| Actual execution of Actions | Containers / hosts that run Unison workers. Cloudflare Containers is also a candidate |

The name Cloudflare Workers is distinguished from the build system's remote execution worker. Ordinary Workers are suited to the broker / API, and the Unison worker that runs compilers and the like is treated as a separate execution process.

On R2 as well, the logical separation of `cas/`, `unison-objects/`, and `action-cache/` is maintained. Huge bytes are not placed in Durable Objects or broker messages; the control side handles only references to the entities on object storage.

## R2 and conditional write

R2 supports S3 API conditional writes, and their use for create-only puts of the CAS and the like can be considered. However, this is a backend capability that R2 provides, and it is not a substitute for content digests or ETags. The CAS principles are defined by [CAS](../../spec/storage/cas.md), the authoritative source.

Client-side digest verification, references to entities on object storage, and the broker's opaque-payload principle are maintained. Unison features such as `Value.load` alone do not automatically connect to R2; a definition synchronization protocol and a storage adapter are needed.

Reference: [R2 conditional operations](https://developers.cloudflare.com/r2/api/s3/conditional-operations/).

## Durable Object shards

Durable Objects are used for job state, lease, and worker coordination, and are not made a place that interprets Action payloads. All builds are not concentrated into a single global Durable Object, to avoid creating a bottleneck.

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

## First implementation: S3 client (`packages/cantor-internal/49_s3.u`, `packages/cantor-internal/50_store.u`, `packages/cantor-internal/54_acache.u`)

- The build tool and the workers talk to R2 (or any S3-compatible service) through the S3 API: path-style addressing, AWS Signature Version 4, HTTP/1.1 with one connection per request, TLS for `https` (Unison's `Tls`). The Unison base library has no HTTP client, so this is a small one.
- Configuration is the environment, identical for the build tool and every worker: `CANTOR_REMOTE_STORE=http(s)://host[:port]/bucket`, `CANTOR_S3_ACCESS_KEY`, `CANTOR_S3_SECRET_KEY`, `CANTOR_S3_REGION` (default `auto`, what R2 expects). The credentials are deliberately not a `cantor.toml` setting (the file is committed). The Linux worker container receives the variables.
- **Two buckets** (cantor-1w0q): R2 grants permissions by bucket, so what workers must not write is kept in a second one. `CANTOR_REMOTE_CONTROL_STORE` (setting `remote-control-store`; default: the store itself) holds `action-cache/`, `unison-objects/` and the [records of volunteers' results](../execution/volunteer-workers.md#origin-of-cache-entries); `cas/`, `packs/`, `pack-indexes/` and `pack-chunks/` stay in `CANTOR_REMOTE_STORE`. Both use the same credential variables: the build tool's credential writes both buckets, a worker's writes the first and reads the second. A compromised worker can still damage objects of the first (detected by their digests) and report wrong results for the jobs it is given. Workers of the local pool share the build tool's credential.
- A worker may only read `unison-objects/`, so reading it does not postpone expiry. The build tool does when it publishes an object that exists (`HEAD`, then the copy onto itself).
- The local store directory stays: it holds scratch space and sandboxes and is a read-through copy. `cas.get` reads locally, then from the bucket (the content digest is verified before use, then it is kept locally); `cas.put` writes locally and uploads with `If-None-Match: *` after a HEAD (a 412 means it is there); the Action Cache entry is uploaded after its outputs, and after the outputs are handed to the dependents, which do not wait for it (the build does, before it ends; cantor-hpq4). With no remote store configured nothing changes.
- `plan-cache/` is not uploaded (the spec keeps it local). `unison-objects/` (the code closures of Function Actions) goes through the same local-then-bucket path.
- Verified against `tools/test/s3_test_server.py`, a test server that verifies the signatures (`tools/test/remote_store_test.sh`), and against the worked example of the AWS documentation for the signature. Checked against R2 over TLS (2026-12-25, macOS build host) with the `hello-basic`, `hello-outputs` and early-output fixtures: each second build with an empty local store hit the cache, a wrong secret was answered with 403, and a repeated `PUT` with `If-None-Match: *` with 412. No client change was needed.
- Checked on 2026-12-29 with the two buckets (cantor-8ufx): a tree of 65 files went up as a pack and came back identical into an empty store, with one chunk and with 20 (`CANTOR_TREE_PACK_CHUNK_BYTES=65536`); a Linux (arm64) worker container built with R2 as the store, and a second build from an empty store was all cache hits. A build through the deployed broker ran with a worker whose credential may only read the control bucket.
- A small object (up to 256 KB) is uploaded with one create-only `PUT`, without a `HEAD` first (cantor-xfw); the requests of a tree's files run with a bound (`CANTOR_IO_JOBS`).

## Tree packs (`packages/cantor-internal/52_tree.u`)

For a remote store, a tree with at least 32 file/symlink entries uses a pack; a local-only store and a smaller tree retain the per-file path. `CANTOR_TREE_PACKS=0` disables packs for measurements and a compatible rollout. The tree manifest and every Artifact/Action digest remain unchanged.

- `packs/<xx>/<manifest-content-digest>` contains the text `cantor-tree-pack-v1` and a canonical list of byte strings in manifest order. Paths and executable/symlink markers come from the manifest, not a second directory encoding. The decoder rejects truncation, trailing bytes, a different entry count, and bytes that do not match the file digest in the manifest. A downloaded pack is split into verified objects in the local CAS before materialization.
- This is **replacement**, not an additional copy: a packed tree does not upload its members as individual remote `cas/` objects. Upload publishes the pack before the manifest (and the ActionResult remains last). Download tries the pack first; an absent pack falls back to the old per-file objects for trees written without packs, while a malformed or corrupt pack is an error.
- Action Cache completeness checks the pack of a large tree instead of every member. If the pack is absent, the check and materialization fall back to the old closure. An independent file, stdout, and stderr still use the ordinary CAS path.
- A file selected by `tree.subpath` is read from the parent pack and stored as an individual remote CAS object, since its digest then crosses the worker protocol without the parent tree. A directory subpath gets a new manifest and either its member objects or its own child pack. Child packs hold bytes, not references to the parent, which would add provenance and lifetime coupling. Selecting a subpath can therefore transfer a whole pack.
- New readers can read old unpacked trees, but an old reader cannot read a pack-only tree. Deploy readers with packs disabled first, then enable pack writes after every worker is upgraded. `CANTOR_TREE_PACKS=0` restores the interoperable writer format without changing Action keys.

Version 1 whole packs remain readable. New writers use a version 2 **pack index and content-addressed chunks**:

- `pack-indexes/<xx>/<manifest-content-digest>` starts with `cantor-tree-pack-index-v2`. It holds the total logical byte count and an ordered canonical list of `(chunk content digest, byte length)` pairs. The separate key family avoids create-only collisions with a version 1 pack for the same manifest. A reader probes this index, then the version 1 `packs/` key, and only then selects the legacy per-file fallback.
- A `pack-chunks/<xx>/<chunk-content-digest>` object contains at most `CANTOR_TREE_PACK_CHUNK_BYTES` (default 16 MiB, maximum accepted 64 MiB) of raw bytes. Its digest is verified on receipt. Chunks are published before the index, which is therefore the commit marker for Action Cache availability; ordinary publication never leaves an index pointing to an unpublished chunk. Identical chunks across tree versions are sent at most once by subsequent writers that see the existing object.
- The chunks concatenate to exactly the version 1 byte stream (magic, entry count, length-prefixed file bytes in manifest order). Manifests, digests, paths, modes, and Action keys do not change. The decoder checks the index, chunk lengths and digests, framing, entry count, total length, trailing bytes, and every file digest, writing each restored file incrementally to the local CAS.
- Transfers are bounded by the chunk limit; only the index grows with the chunk count.
  - A streaming system SHA-256 command (`sha256sum`, `shasum`, or `openssl`, by absolute path) verifies each file.
  - Files stay in a staging directory until the whole stream has validated, then are published to the CAS atomically, so a rejected pack never leaves a complete-looking local tree. Staging is removed on success and failure.
  - Version 1 decoding keeps its whole-pack memory cost for compatibility only; ordinary ingestion outside packs still handles one whole file at a time.
- A same-length edit of one file changes only the chunks containing it. A length change can shift all later bytes across chunk boundaries: an index independent of paths was chosen over content-defined chunking. Restoring a tree or directory subpath consumes the chunk stream; fetching only selected byte ranges is a possible later optimization.
- New readers accept unpacked trees, version 1 packs, and version 2 chunks. Old readers do not understand a version 2 index, so deployment still upgrades every reader first; `CANTOR_TREE_PACKS=0` remains the interoperable writer mode. `CANTOR_TREE_PACK_FORMAT=1` selects the legacy whole-pack writer for compatibility tests, not as the large-tree default.

Packs and chunks have no local persistent copy and require no local GC change. Remote GC must retain a chunk while any live pack index references it; that lifecycle remains part of the separate remote-GC open problem.

## Limits of local development

Local development can use Miniflare / workerd and local resources, but it does not completely reproduce the cloud side's latency, cold start, cache locality, resource limits, failures, and authentication. Functional verification is separated from performance and failure evaluation, and the latter is also measured after deployment.

Reference: [Workers local development](https://developers.cloudflare.com/workers/local-development/).

## Unverified assumptions and open questions

- Whether the Unison worker and dynamic definition loading work on Cloudflare Containers.
- The details of Durable Object shards, leases, and eventual consistency.
- R2's effective latency, the effect of bulking, and the operation of bucket placement / jurisdiction.
- Whether the handling of failures and retries in [scheduling](../../spec/execution/scheduling.md#abnormal-cases) holds on Durable Objects (evictions, restarts).

## Expiry of the remote store

R2 lifecycle rules select by age since the last write and by key prefix; there is no last-access condition. A cache is therefore bounded by expiring old objects and rewriting the ones in use.

- The bucket deletes `cas/`, `action-cache/`, `packs/`, `pack-indexes/`, `pack-chunks/` and `unison-objects/` objects after `remote_cache_days`. Legacy v1 code objects of `unison-objects/` expire too; builds publish v2 packs, which need none of them.
- With `CANTOR_REMOTE_REFRESH_DAYS` set, a `HEAD` or `GET` that finds an object at least that old copies it onto itself (`CopyObject`, which sets a new modification time). Unset, nothing is rewritten. It must be well below the expiry.
- A hit in the local directory makes no request by itself. So that what such a build relies on stays in the bucket (a worker reads the inputs of the next Action there), an entry that was not used for a day is checked against the bucket: missing objects are uploaded from the local directory, and if neither has one the Action runs again.
- An object that was sent is recorded in the local store (`remote-seen/`) and not sent again while the record is fresh: a day, or the refresh age if that is shorter. An upload is a Class A operation even when the bucket refuses it. A `404` to `HEAD` or `GET` removes the record. The records belong to the random value in the bucket's `bucket-id` object (read once per process), so an emptied or replaced bucket voids them. `cantor gc` removes old records.
- R2 answers 429 to concurrent writes of one key. A refused copy counts as done (someone is writing the object); a refused upload is tried again.
- A pack counts as available only with every chunk its index names, since a chunk shared with an older tree can expire first. A missing chunk is then a cache miss.
- Limits: within a day of the last use of a local entry the bucket is not asked, so a bucket that was emptied or replaced meanwhile is not noticed until then. Likewise, objects deleted one by one from the bucket (not by the expiry, which takes much longer than a record lives) may not be sent again until their records are a day old; remove `remote-seen/` to force it. An object fetched by a worker is refreshed; one that only local directories use is refreshed once a day at most.

## Setting it up (Terraform)

`tools/deploy/cloudflare/` (README there) creates the two R2 buckets and two account API tokens limited to their objects, and outputs `CANTOR_REMOTE_STORE`, `CANTOR_REMOTE_CONTROL_STORE` and the S3 credentials of the build tool and of the workers (a secret is the SHA-256 of the token value, as R2's S3 API defines it). The same module deploys the Worker + Durable Object broker and generates its tokens (cantor-zc0). The state holds the token values: see the README for its protection.

## Failures (cantor-nyjh)

Implements [failures of the remote object store](../../spec/execution/scheduling.md#failures-of-the-remote-object-store) in `packages/cantor-internal/49_s3.u`: each request is tried up to 6 times (pauses 0.5, 1, 2, 4 and 8 s, each retry printed to stderr as `[remote] ...`) after no response, a response shorter than its `Content-Length`, or status 408, 500, 502, 503 or 504; every request is safe to repeat. An attempt is stopped when no byte moves for `CANTOR_REMOTE_TIMEOUT_SECONDS` (default 60; sockets have no timeout of their own, so a watcher kills the thread). A process has at most 32 connections open to one bucket (`cantor.internal.s3.connections`): the engine runs a task per target, so a large build would otherwise connect thousands of times at once. Status 429 keeps its own handling (a key that another writer holds). A failed write of an Action Cache entry is caught (`cantor.internal.acache.writeRemote`) and printed as a warning. Test: `tools/test/remote_store_test.sh` with faults injected by `s3_test_server.py`.
