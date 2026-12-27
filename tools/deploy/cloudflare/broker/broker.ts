// The cantor broker as a Worker + one Durable Object (docs/design/distribution/broker.md).
// Same messages and rules as packages/cantor-internal/62_broker.u; the transport differs: every connection is a WebSocket
// and each WebSocket message is one frame (the Unison TCP frame without its length prefix).
//
// Messages (payload encoding as in the Unison code: text = u64be length + UTF-8, nat = u64be,
// bytes = u64be length + bytes):
//   client -> broker   hello-client token version | submit id platform lease request [used attempts] | ping
//   worker -> broker   hello-worker platform version token | early id event | done id response | drain
//   broker -> worker   run id request | cancel | rejected reason
//   broker -> client   welcome limit | early id event | result id response |
//                      waiting platform registered busy queued others ahead | started id attempt
//   either way         ping (the broker answers each one)
//
// State is in the memory of the Durable Object and the sockets are not hibernated: when the object is
// restarted (a deployment, for one) the connections close, and clients and workers connect again.

interface Env {
  BROKER: DurableObjectNamespace;
  WAIT_SECONDS?: string;
  LIMIT?: string;
  REPORT_SECONDS?: string;
  // comma separated; both or neither (neither: an open broker). Secrets in a deployment.
  CLIENT_TOKENS?: string;
  WORKER_TOKENS?: string;
  // set for a deployment: without both token lists nothing is served
  REQUIRE_TOKENS?: string;
}

const PROTOCOL_VERSION = 8;
const MAX_ATTEMPTS = 3;
// a peer that has pinged and then sends nothing for this long is gone (packages/cantor-internal/62_broker.u: Heartbeat)
const SILENT_MS = 35000;

const enc = new TextEncoder();
const dec = new TextDecoder();

function concat(parts: Uint8Array[]): Uint8Array {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
}

function nat(n: number): Uint8Array {
  const b = new Uint8Array(8);
  new DataView(b.buffer).setBigUint64(0, BigInt(n));
  return b;
}
const bytes = (b: Uint8Array) => concat([nat(b.length), b]);
const text = (s: string) => bytes(enc.encode(s));

class Reader {
  at = 0;
  buf: Uint8Array;
  constructor(buf: Uint8Array) {
    this.buf = buf;
  }
  nat(): number {
    const n = Number(new DataView(this.buf.buffer, this.buf.byteOffset + this.at, 8).getBigUint64(0));
    this.at += 8;
    return n;
  }
  bytes(): Uint8Array {
    const n = this.nat();
    if (this.at + n > this.buf.length) throw new Error("truncated message");
    const out = this.buf.slice(this.at, this.at + n);
    this.at += n;
    return out;
  }
  text(): string {
    return dec.decode(this.bytes());
  }
}

// What a worker answers (and the broker invents for failures): "error" <message>
const failedResponse = (msg: string) => concat([text("error"), text(msg)]);

interface Conn {
  id: number;
  ws: WebSocket;
  kind: "new" | "client" | "worker";
  platform: string;
  current?: Job;
  leaseTimer?: ReturnType<typeof setTimeout>;
  closed: boolean;
  draining?: boolean; // worker: to be removed, hand it no new job
  inflight: number; // client: jobs submitted and not answered
  lastServed: number; // client: when it was last handed a worker (fairness)
  reportTimer?: ReturnType<typeof setInterval>;
  heard: number;
  silenceTimer?: ReturnType<typeof setInterval>;
}

interface Job {
  key: number;
  id: number;
  platform: string;
  lease: number;
  request: Uint8Array;
  attempt: number;
  earlyVisible: boolean;
  client: Conn;
}

export class Broker {
  queues = new Map<string, Job[]>();
  workers = new Map<string, Set<Conn>>();
  nextKey = 0;
  sequence = 0;
  waitSeconds: number;
  limit: number; // jobs in flight per connection
  reportSeconds: number;
  clientTokens: Set<string> | null = null; // SHA-256 hashes (hex); null: open
  workerTokens: Set<string> | null = null;

  constructor(_state: unknown, env: Env) {
    this.waitSeconds = Number(env.WAIT_SECONDS ?? "5");
    this.limit = Number(env.LIMIT ?? "128");
    this.reportSeconds = Number(env.REPORT_SECONDS ?? "3");
    this.tokensReady = this.loadTokens(env);
  }

  tokensReady: Promise<void>;

  async hash(token: string): Promise<string> {
    const d = await crypto.subtle.digest("SHA-256", enc.encode(token));
    return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
  }

  async loadTokens(env: Env) {
    const list = (v?: string) => (v ?? "").split(",").map((t) => t.trim()).filter((t) => t !== "");
    const clients = list(env.CLIENT_TOKENS);
    const workers = list(env.WORKER_TOKENS);
    if (clients.length === 0 && workers.length === 0) return;
    if (clients.length === 0 || workers.length === 0) {
      throw new Error("set both CLIENT_TOKENS and WORKER_TOKENS, or neither");
    }
    this.clientTokens = new Set(await Promise.all(clients.map((t) => this.hash(t))));
    this.workerTokens = new Set(await Promise.all(workers.map((t) => this.hash(t))));
  }

  // Tokens are compared as hashes: a comparison reveals nothing of the secret.
  async authorized(allowed: Set<string> | null, token: string): Promise<boolean> {
    return allowed === null || allowed.has(await this.hash(token));
  }

  async fetch(_request: Request): Promise<Response> {
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair) as [WebSocket, WebSocket];
    server.accept();
    const conn: Conn = { id: this.nextKey++, ws: server, kind: "new", platform: "", closed: false, inflight: 0, lastServed: 0, heard: Date.now() };
    server.addEventListener("message", async (ev: MessageEvent) => {
      try {
        await this.tokensReady;
        await this.onMessage(conn, new Uint8Array(ev.data as ArrayBuffer));
      } catch (e) {
        this.drop(conn);
      }
    });
    server.addEventListener("close", () => this.drop(conn));
    server.addEventListener("error", () => this.drop(conn));
    return new Response(null, { status: 101, webSocket: client });
  }

  send(conn: Conn, payload: Uint8Array) {
    if (conn.closed) return;
    try {
      conn.ws.send(payload);
    } catch (_) {
      this.drop(conn);
    }
  }

  async onMessage(conn: Conn, data: Uint8Array) {
    const r = new Reader(data);
    const tag = r.text();
    conn.heard = Date.now();
    if (tag === "ping" && conn.kind !== "new") {
      // only a peer that pings is watched
      conn.silenceTimer ??= setInterval(() => {
        if (Date.now() - conn.heard < SILENT_MS) return;
        clearInterval(conn.silenceTimer);
        try {
          conn.ws.close(1000, "silent");
        } catch (_) {}
        this.drop(conn);
      }, SILENT_MS / 4);
      this.send(conn, text("ping"));
      return;
    }
    if (conn.kind === "new") {
      const versionProblem = (version: number | null) =>
        (version === null
          ? "a peer that announces no protocol version is not supported"
          : `protocol version ${version} is not supported`) + ` (the broker speaks ${PROTOCOL_VERSION})`;
      if (tag === "hello-worker") {
        const platform = r.text();
        const version = r.nat();
        const token = r.at < data.length ? r.text() : "";
        const reject = (reason: string) => {
          this.send(conn, concat([text("rejected"), text(reason)]));
          conn.closed = true;
          conn.ws.close(1000, "rejected");
        };
        if (version !== PROTOCOL_VERSION) {
          reject(versionProblem(version));
          return;
        }
        if (!(await this.authorized(this.workerTokens, token))) {
          reject("unauthorized: the worker token is missing or wrong");
          return;
        }
        conn.kind = "worker";
        conn.platform = platform;
        if (!this.workers.has(platform)) this.workers.set(platform, new Set());
        this.workers.get(platform)!.add(conn);
        this.dispatch(platform);
      } else {
        const token = r.at < data.length ? r.text() : "";
        const version = r.at < data.length ? r.nat() : null;
        if (version !== PROTOCOL_VERSION) {
          this.send(conn, concat([text("rejected"), text(versionProblem(version))]));
          conn.closed = true;
          conn.ws.close(1000, "rejected");
          return;
        }
        if (!(await this.authorized(this.clientTokens, token))) {
          this.send(conn, concat([text("rejected"), text("unauthorized: the client token is missing or wrong")]));
          conn.closed = true;
          conn.ws.close(1000, "rejected");
          return;
        }
        conn.kind = "client";
        this.send(conn, concat([text("welcome"), nat(this.limit)]));
        conn.reportTimer = setInterval(() => this.reportWaiting(conn), this.reportSeconds * 1000);
      }
      return;
    }
    if (conn.kind === "worker" && tag === "drain") {
      conn.draining = true;
      if (this.registered(conn.platform) === 0) {
        for (const job of this.queues.get(conn.platform) ?? []) this.watchNoWorker(job);
      }
      if (!conn.current) this.retire(conn);
      return;
    }
    // held-back reports are for observers, which this broker does not serve
    if (conn.kind === "client" && tag === "held") return;
    if (conn.kind === "client" && tag === "submit") {
      const id = r.nat();
      const platform = r.text();
      const lease = r.nat();
      const request = r.bytes();
      const used = r.at < data.length ? r.nat() : 0;
      // the broker's own key: clients number their jobs independently
      if (conn.inflight >= this.limit) {
        this.send(conn, concat([text("result"), nat(id), bytes(failedResponse(`the broker allows ${this.limit} jobs in flight per connection and this connection has that many: the job is refused`))]));
        return;
      }
      conn.inflight += 1;
      const job: Job = { key: this.nextKey++, id, platform, lease, request, attempt: used, earlyVisible: false, client: conn };
      if (used >= MAX_ATTEMPTS) {
        this.reply(job, failedResponse(`the worker was lost while running the job (${used} attempts)`));
        return;
      }
      this.enqueue(job);
    } else if (conn.kind === "worker") {
      // one frame leases no slots, renews no leases, and frees no workers: only done is terminal.
      const answerId = r.nat();
      const payload = r.bytes();
      const job = conn.current;
      if (!job || answerId !== job.id) throw new Error("worker answered for the wrong job");
      if (tag === "early") {
        this.send(job.client, concat([text("early"), nat(job.id), bytes(payload)]));
        job.earlyVisible = true;
        return;
      }
      if (tag !== "done") throw new Error("malformed worker response");
      conn.current = undefined;
      clearTimeout(conn.leaseTimer);
      this.reply(job, payload);
      if (conn.draining) this.retire(conn);
      this.dispatch(conn.platform);
    }
  }

  // the workers of a platform that can still be given jobs
  registered(platform: string): number {
    return [...(this.workers.get(platform) ?? [])].filter((w) => !w.draining).length;
  }

  retire(conn: Conn) {
    try {
      conn.ws.close(1000, "drained");
    } catch (_) {}
    this.drop(conn);
  }

  reply(job: Job, response: Uint8Array) {
    job.client.inflight = Math.max(0, job.client.inflight - 1);
    this.send(job.client, concat([text("result"), nat(job.id), bytes(response)]));
  }

  enqueue(job: Job) {
    const q = this.queues.get(job.platform) ?? [];
    q.push(job);
    this.queues.set(job.platform, q);
    this.watchNoWorker(job);
    this.dispatch(job.platform);
  }

  // If no worker is registered for the platform within the waiting time, the queued job fails
  // (workers that are only busy are waited for).
  watchNoWorker(job: Job) {
    setTimeout(() => {
      const q = this.queues.get(job.platform) ?? [];
      const queued = q.some((j) => j.key === job.key);
      if (queued && this.registered(job.platform) === 0) {
        this.queues.set(job.platform, q.filter((j) => j.key !== job.key));
        this.reply(job, failedResponse(`no worker is registered for platform ${job.platform} (waited ${this.waitSeconds}s)`));
      }
    }, this.waitSeconds * 1000);
  }

  // Among the connections that have jobs queued for the platform, the one served least recently
  // gets the next worker (its jobs in the order they were queued).
  takeFair(q: Job[]): Job | undefined {
    let best: Job | undefined;
    for (const j of q) {
      if (!best || j.client.lastServed < best.client.lastServed) best = j;
    }
    if (!best) return undefined;
    q.splice(q.indexOf(best), 1);
    best.client.lastServed = ++this.sequence;
    return best;
  }

  dispatch(platform: string) {
    const q = this.queues.get(platform) ?? [];
    for (const w of this.workers.get(platform) ?? []) {
      if (q.length === 0) break;
      if (w.current || w.closed || w.draining) continue;
      const job = this.takeFair(q)!;
      w.current = job;
      this.send(w, concat([text("run"), nat(job.id), bytes(job.request)]));
      this.send(job.client, concat([text("started"), nat(job.id), nat(job.attempt + 1)]));
      // a worker that has not answered when the lease runs out is lost
      w.leaseTimer = setTimeout(() => {
        try {
          w.ws.close(1000, "lease expired");
        } catch (_) {}
        this.drop(w);
      }, job.lease * 1000);
    }
  }

  // Why a client's jobs wait: for every platform where it has jobs queued, what the broker knows.
  reportWaiting(conn: Conn) {
    if (conn.closed) return;
    for (const [platform, q] of this.queues) {
      if (!q.some((j) => j.client === conn)) continue;
      const others = new Set(q.filter((j) => j.client !== conn).map((j) => j.client));
      const ahead = [...others].filter((c) => c.lastServed < conn.lastServed).length;
      const workers = this.workers.get(platform) ?? new Set<Conn>();
      const busy = [...workers].filter((w) => w.current).length;
      this.send(conn, concat([text("waiting"), text(platform), nat(this.registered(platform)), nat(busy), nat(q.length), nat(others.size), nat(ahead)]));
    }
  }

  drop(conn: Conn) {
    clearInterval(conn.silenceTimer);
    if (conn.kind === "client" && !conn.closed) {
      // the waiting jobs of a connection that is gone are dropped, its running jobs are told to stop
      conn.closed = true;
      clearInterval(conn.reportTimer);
      for (const [platform, q] of this.queues) {
        this.queues.set(platform, q.filter((j) => j.client !== conn));
      }
      for (const workers of this.workers.values()) {
        for (const w of workers) {
          if (w.current?.client === conn) this.send(w, text("cancel"));
        }
      }
      return;
    }
    if (conn.closed && conn.kind !== "worker") return;
    const wasClosed = conn.closed;
    conn.closed = true;
    if (conn.kind !== "worker" || (wasClosed && !conn.current)) return;
    clearTimeout(conn.leaseTimer);
    this.workers.get(conn.platform)?.delete(conn);
    const job = conn.current;
    conn.current = undefined;
    if (!job) return;
    // the client is gone (its running jobs were told to stop): the job is finished, not retried
    if (job.client.closed) return;
    if (job.earlyVisible) {
      // another attempt could publish a conflicting immutable binding for an output already in use
      this.reply(job, failedResponse("the worker was lost while running the job after an early output became visible; the Action is not retried"));
      return;
    }
    job.attempt += 1;
    if (job.attempt < MAX_ATTEMPTS) {
      this.enqueue(job);
    } else {
      this.reply(job, failedResponse(`the worker was lost while running the job (${job.attempt} attempts)`));
    }
  }
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    if (env.REQUIRE_TOKENS && !(env.CLIENT_TOKENS?.trim() && env.WORKER_TOKENS?.trim())) {
      return new Response("cantor broker: the client and worker token secrets are not set\n", { status: 503 });
    }
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("cantor broker: connect with a WebSocket\n", { status: 426 });
    }
    return env.BROKER.get(env.BROKER.idFromName("broker")).fetch(request);
  },
};
