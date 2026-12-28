// The cantor broker as a Worker + one Durable Object (docs/design/distribution/broker.md).
// Same messages and rules as packages/cantor-internal/62_broker.u; the transport differs: every connection is a WebSocket
// and each WebSocket message is one frame (the Unison TCP frame without its length prefix).
//
// Messages (payload encoding as in the Unison code: text = u64be length + UTF-8, nat = u64be,
// bytes = u64be length + bytes):
//   client -> broker   hello-client token version | submit id platform lease request requires [used attempts] | ping
//   worker -> broker   hello-worker platform version token capabilities | early id event | done id response | drain
//   client -> broker   also held platform count requires
//   observer -> broker hello-observer token | observe
//   broker -> observer observation json
//   broker -> worker   run id request | cancel | rejected reason
//   broker -> client   welcome limit | early id event | result id response |
//                      waiting platform registered busy queued others ahead requires | started id attempt
//   either way         ping (the broker answers each one)
// requires and capabilities are lists of texts: a worker of the platform can run a job if it has every one.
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
  // who may read the demand observations (a credential of its own)
  OBSERVER_TOKENS?: string;
  // platform ids (comma separated) that something outside can start workers for, each optionally followed by the
  // capabilities of those workers (separated by spaces), and how long a job waits for one
  POOLS?: string;
  PROVISION_SECONDS?: string;
  // set for a deployment: without both token lists nothing is served
  REQUIRE_TOKENS?: string;
}

const PROTOCOL_VERSION = 9;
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
const textList = (items: string[]) => concat([nat(items.length), ...items.map(text)]);
const satisfies = (capabilities: string[], requires: string[]) => requires.every((r) => capabilities.includes(r));
const sameList = (a: string[], b: string[]) => a.length === b.length && a.every((x, i) => x === b[i]);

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
  textList(): string[] {
    const items: string[] = [];
    for (let n = this.nat(); n > 0; n--) items.push(this.text());
    return items;
  }
}

// What a worker answers (and the broker invents for failures): "error" <message>
const failedResponse = (msg: string) => concat([text("error"), text(msg)]);

interface Conn {
  id: number;
  ws: WebSocket;
  kind: "new" | "client" | "worker" | "observer";
  platform: string;
  capabilities: string[]; // worker: what its environment provides
  current?: Job;
  leaseTimer?: ReturnType<typeof setTimeout>;
  closed: boolean;
  draining?: boolean; // worker: to be removed, hand it no new job
  inflight: number; // client: jobs submitted and not answered
  lastServed: number; // client: when it was last handed a worker (fairness)
  workerWait?: number; // client: its own waiting time for a worker (seconds)
  reportTimer?: ReturnType<typeof setInterval>;
  heard: number;
  silenceTimer?: ReturnType<typeof setInterval>;
  held: Map<string, { platform: string; requires: string[]; count: number; at: number }>; // client: Actions its own limit holds back
  dispatchedAt: number; // worker: when it was handed `current`
}

interface Job {
  key: number;
  id: number;
  platform: string;
  requires: string[];
  lease: number;
  request: Uint8Array;
  attempt: number;
  earlyVisible: boolean;
  client: Conn;
  queuedAt: number;
}

export class Broker {
  queues = new Map<string, Job[]>();
  workers = new Map<string, Set<Conn>>();
  nextKey = 0;
  sequence = 0;
  waitSeconds: number;
  limit: number; // jobs in flight per connection
  reportSeconds: number;
  pools = new Map<string, string[][]>(); // platform id -> capability sets of pools
  provisionSeconds: number;
  clientTokens: Set<string> | null = null; // SHA-256 hashes (hex); null: open
  workerTokens: Set<string> | null = null;
  observerTokens: Set<string> | null = null;
  clients = new Set<Conn>();
  startedAt = Date.now();
  totals = {
    completed: 0, lost: 0, cancelled: 0, retried: 0, failed_by_service: 0,
    dispatched: 0, waiting_milliseconds: 0, execution_milliseconds: 0,
  };

  constructor(_state: unknown, env: Env) {
    this.waitSeconds = Number(env.WAIT_SECONDS ?? "5");
    this.limit = Number(env.LIMIT ?? "128");
    this.reportSeconds = Number(env.REPORT_SECONDS ?? "3");
    for (const entry of (env.POOLS ?? "").split(",")) {
      const [platform, ...capabilities] = entry.split(/\s+/).filter((w) => w !== "");
      if (platform) this.pools.set(platform, [...(this.pools.get(platform) ?? []), capabilities]);
    }
    this.provisionSeconds = Number(env.PROVISION_SECONDS ?? "600");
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
    const observers = list(env.OBSERVER_TOKENS);
    if (observers.length > 0) this.observerTokens = new Set(await Promise.all(observers.map((t) => this.hash(t))));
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
    const conn: Conn = { id: this.nextKey++, ws: server, kind: "new", platform: "", capabilities: [], closed: false, inflight: 0, lastServed: 0, heard: Date.now(), held: new Map(), dispatchedAt: 0 };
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
        const capabilities = r.at < data.length ? r.textList() : [];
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
        conn.capabilities = capabilities;
        if (!this.workers.has(platform)) this.workers.set(platform, new Set());
        this.workers.get(platform)!.add(conn);
        this.dispatch(platform);
      } else if (tag === "hello-observer") {
        const token = r.at < data.length ? r.text() : "";
        // a broker that authenticates its clients lets nobody observe without an observer token
        const allowed = this.observerTokens === null ? this.clientTokens === null : await this.authorized(this.observerTokens, token);
        if (!allowed) {
          this.send(conn, concat([text("rejected"), text("unauthorized: the observer token is missing or wrong")]));
          conn.closed = true;
          conn.ws.close(1000, "rejected");
          return;
        }
        conn.kind = "observer";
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
        this.clients.add(conn);
        this.send(conn, concat([text("welcome"), nat(this.limit)]));
        conn.reportTimer = setInterval(() => this.reportWaiting(conn), this.reportSeconds * 1000);
      }
      return;
    }
    if (conn.kind === "worker" && tag === "drain") {
      conn.draining = true;
      this.watchOrphaned(conn);
      if (!conn.current) this.retire(conn);
      return;
    }
    if (conn.kind === "observer") {
      if (tag !== "observe") throw new Error("an observer only observes");
      this.send(conn, concat([text("observation"), text(JSON.stringify(this.observation()))]));
      return;
    }
    if (conn.kind === "client" && tag === "held") {
      const platform = r.text();
      const count = r.nat();
      const requires = r.textList();
      const key = JSON.stringify([platform, requires]);
      if (count === 0) conn.held.delete(key);
      else conn.held.set(key, { platform, requires, count, at: Date.now() });
      return;
    }
    if (conn.kind === "client" && tag === "worker-wait") {
      conn.workerWait = r.nat();
      return;
    }
    if (conn.kind === "client" && tag === "submit") {
      const id = r.nat();
      const platform = r.text();
      const lease = r.nat();
      const request = r.bytes();
      const requires = r.textList();
      const used = r.at < data.length ? r.nat() : 0;
      // the broker's own key: clients number their jobs independently
      if (conn.inflight >= this.limit) {
        this.send(conn, concat([text("result"), nat(id), bytes(failedResponse(`the broker allows ${this.limit} jobs in flight per connection and this connection has that many: the job is refused`))]));
        return;
      }
      conn.inflight += 1;
      const job: Job = { key: this.nextKey++, id, platform, requires, lease, request, attempt: used, earlyVisible: false, client: conn, queuedAt: 0 };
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
      this.totals.completed += 1;
      this.totals.execution_milliseconds += Date.now() - conn.dispatchedAt;
      this.reply(job, payload);
      if (conn.draining) this.retire(conn);
      this.dispatch(conn.platform);
    }
  }

  // the workers of a platform that can still be given jobs
  registered(platform: string): Conn[] {
    return [...(this.workers.get(platform) ?? [])].filter((w) => !w.draining);
  }

  compatible(platform: string, requires: string[]): Conn[] {
    return this.registered(platform).filter((w) => satisfies(w.capabilities, requires));
  }

  pooled(platform: string, requires: string[]): boolean {
    return (this.pools.get(platform) ?? []).some((capabilities) => satisfies(capabilities, requires));
  }

  // Jobs that only workers like `gone` could run get a new waiting time, if there is none left: they may have
  // outlived the one they started with.
  watchOrphaned(gone: Conn) {
    for (const job of this.queues.get(gone.platform) ?? []) {
      if (satisfies(gone.capabilities, job.requires) && this.compatible(job.platform, job.requires).length === 0) {
        this.watchNoWorker(job);
      }
    }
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
    job.queuedAt = Date.now();
    const q = this.queues.get(job.platform) ?? [];
    q.push(job);
    this.queues.set(job.platform, q);
    this.watchNoWorker(job);
    this.dispatch(job.platform);
  }

  // If no compatible worker is registered within the waiting time, the queued job fails (workers that are only
  // busy are waited for). A job that a pool can provide a worker for gets the pool's time.
  watchNoWorker(job: Job) {
    const pooled = this.pooled(job.platform, job.requires);
    const seconds = job.client.workerWait ?? (pooled ? this.provisionSeconds : this.waitSeconds);
    setTimeout(() => {
      const q = this.queues.get(job.platform) ?? [];
      const queued = q.some((j) => j.key === job.key);
      if (queued && this.compatible(job.platform, job.requires).length === 0) {
        this.queues.set(job.platform, q.filter((j) => j.key !== job.key));
        this.totals.failed_by_service += 1;
        this.reply(job, failedResponse(this.noWorkerMessage(pooled, job, seconds)));
      }
    }, seconds * 1000);
  }

  noWorkerMessage(pooled: boolean, job: Job, seconds: number): string {
    const registered = this.registered(job.platform);
    const missing = job.requires.filter((r) => !registered.some((w) => w.capabilities.includes(r)));
    const others = registered.length === 0 ? "" : `; ${registered.length} workers of the platform are registered`;
    const waited = ` (waited ${seconds}s${others})`;
    // every capability is somewhere, but not together
    if (job.requires.length > 0 && missing.length === 0) {
      return `no single worker of platform ${job.platform} provides all of ${job.requires.join(", ")}${waited}`;
    }
    const provides = job.requires.length === 0 ? "" : ` that provides ${missing.join(", ")}`;
    const why = pooled ? "the pool did not provide a worker" : "no worker is registered";
    return `${why} for platform ${job.platform}${provides}${waited}`;
  }

  // Among the connections that have jobs queued that the worker can run, the one served least recently gets it
  // (its jobs in the order they were queued). An older job that it cannot run does not block a later one.
  takeFair(q: Job[], worker: Conn): Job | undefined {
    let best: Job | undefined;
    for (const j of q) {
      if (!satisfies(worker.capabilities, j.requires)) continue;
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
      const job = this.takeFair(q, w);
      if (!job) continue;
      w.current = job;
      w.dispatchedAt = Date.now();
      this.totals.dispatched += 1;
      this.totals.waiting_milliseconds += w.dispatchedAt - job.queuedAt;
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

  // Why a client's jobs wait: for every platform and set of requirements where it has jobs queued, what the
  // broker knows.
  reportWaiting(conn: Conn) {
    if (conn.closed) return;
    for (const [platform, q] of this.queues) {
      const wanted = new Map(q.filter((j) => j.client === conn).map((j) => [JSON.stringify(j.requires), j.requires]));
      for (const requires of wanted.values()) {
        const alike = q.filter((j) => sameList(j.requires, requires));
        const others = new Set(alike.filter((j) => j.client !== conn).map((j) => j.client));
        const ahead = [...others].filter((c) => c.lastServed < conn.lastServed).length;
        const workers = [...(this.workers.get(platform) ?? [])].filter((w) => satisfies(w.capabilities, requires));
        const busy = workers.filter((w) => w.current).length;
        this.send(conn, concat([text("waiting"), text(platform), nat(this.compatible(platform, requires).length), nat(busy), nat(alike.length), nat(others.size), nat(ahead), textList(requires)]));
      }
    }
  }

  // What the broker knows about demand now, by platform (the Unison broker's observationJson). `complete` is
  // false while clients and workers may not have reconnected to a new broker yet.
  observation() {
    const now = Date.now();
    const queued = [...this.queues].flatMap(([platform, q]) => q.map((job) => ({ platform, job })));
    const workers = [...this.workers.values()].flatMap((set) => [...set]);
    const held = [...this.clients]
      .flatMap((c) => [...c.held.values()])
      .filter((h) => now - h.at < SILENT_MS);
    const platforms = new Set([...[...queued, ...held, ...workers].map((x) => x.platform), ...this.pools.keys()]);
    const pools = [...platforms].sort().map((platform) => {
      const waiting = queued.filter((x) => x.platform === platform);
      const q = waiting.length;
      const here = workers.filter((w) => w.platform === platform);
      const running = here.filter((w) => w.current);
      const r = running.length;
      const heldHere = held.filter((x) => x.platform === platform);
      const h = heldHere.reduce((n, x) => n + x.count, 0);
      const registered = here.filter((w) => !w.draining).length;
      const draining = here.length - registered;
      // demand that no registered worker and no pool can satisfy
      const unsatisfiable = (requires: string[]) =>
        this.compatible(platform, requires).length === 0 && !this.pooled(platform, requires);
      const demanded = [...waiting.map((x) => x.job.requires), ...heldHere.map((x) => x.requires)];
      const ran = running.map((w) => w.current!.requires);
      const specific = new Map([...demanded, ...ran].filter((x) => x.length > 0).map((x) => [x.join(" "), x]));
      const requirements = [...specific.keys()].sort().map((key) => {
        const requires = specific.get(key)!;
        const same = (x: string[]) => sameList(x, requires);
        return {
          requires,
          queued: waiting.filter((x) => same(x.job.requires)).length,
          running: ran.filter(same).length,
          held: heldHere.filter((x) => same(x.requires)).reduce((n, x) => n + x.count, 0),
          unsatisfiable: demanded.some(same) && unsatisfiable(requires),
        };
      });
      return {
        platform, queued: q, running: r, held: h,
        slots: { registered, idle: Math.max(0, here.length - r), busy: r, draining },
        oldest_waiting_seconds: Math.floor(Math.max(0, ...waiting.map((x) => now - x.job.queuedAt)) / 1000),
        provisionable: this.pools.has(platform),
        unsatisfiable: demanded.some(unsatisfiable),
        ...(requirements.length > 0 ? { requirements } : {}),
      };
    });
    return { at_unix_seconds: Math.floor(now / 1000), complete: now - this.startedAt >= SILENT_MS, pools, totals: this.totals };
  }

  drop(conn: Conn) {
    clearInterval(conn.silenceTimer);
    if (conn.kind === "client" && !conn.closed) {
      // the waiting jobs of a connection that is gone are dropped, its running jobs are told to stop
      conn.closed = true;
      this.clients.delete(conn);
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
    this.watchOrphaned(conn);
    const job = conn.current;
    conn.current = undefined;
    if (!job) return;
    this.totals.execution_milliseconds += Date.now() - conn.dispatchedAt;
    // the client is gone (its running jobs were told to stop): the job is finished, not retried
    if (job.client.closed) {
      this.totals.cancelled += 1;
      return;
    }
    this.totals.lost += 1;
    if (job.earlyVisible) {
      this.totals.failed_by_service += 1;
      // another attempt could publish a conflicting immutable binding for an output already in use
      this.reply(job, failedResponse("the worker was lost while running the job after an early output became visible; the Action is not retried"));
      return;
    }
    job.attempt += 1;
    if (job.attempt < MAX_ATTEMPTS) {
      this.totals.retried += 1;
      this.enqueue(job);
    } else {
      this.totals.failed_by_service += 1;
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
