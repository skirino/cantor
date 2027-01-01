// The behaviour of the Unison broker (test/unit/73_broker_tests.u), checked against the workerd broker with
// raw WebSocket clients and workers.
import assert from "node:assert/strict";
import { startBroker } from "./run.mjs";

const enc = new TextEncoder();
const dec = new TextDecoder();
const concat = (parts) => {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const p of parts) { out.set(p, at); at += p.length; }
  return out;
};
const nat = (n) => { const b = new Uint8Array(8); new DataView(b.buffer).setBigUint64(0, BigInt(n)); return b; };
const bytes = (b) => concat([nat(b.length), b]);
const text = (s) => bytes(enc.encode(s));
const textList = (items) => concat([nat(items.length), ...items.map(text)]);
class Reader {
  at = 0;
  constructor(buf) { this.buf = buf; }
  nat() { const n = Number(new DataView(this.buf.buffer, this.buf.byteOffset + this.at, 8).getBigUint64(0)); this.at += 8; return n; }
  bytes() { const n = this.nat(); const o = this.buf.slice(this.at, this.at + n); this.at += n; return o; }
  text() { return dec.decode(this.bytes()); }
}

const { mf, port } = await startBroker({ waitSeconds: 1, reportSeconds: 1 });
const small = await startBroker({ waitSeconds: 1, limit: 2 });
const secured = await startBroker({ waitSeconds: 1, clientTokens: "client-secret,ci-secret", workerTokens: "worker-secret" });

function connect(p = port) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`ws://127.0.0.1:${p}/`);
    ws.binaryType = "arraybuffer";
    const inbox = [];
    const waiting = [];
    let closed = false;
    // "started id attempt" tells a client that a worker has its job: kept aside, so that the tests read the
    // messages they are about
    const started = [];
    ws.onmessage = (ev) => {
      const m = new Uint8Array(ev.data);
      const r = new Reader(m);
      if (r.text() === "started") { started.push([r.nat(), r.nat()]); return; }
      const w = waiting.shift();
      if (w) w(m); else inbox.push(m);
    };
    ws.onclose = () => { closed = true; for (const w of waiting.splice(0)) w(null); };
    ws.onopen = () => resolve({
      started,
      send: (m) => ws.send(m),
      next: (ms = 8000) => new Promise((res, rej) => {
        if (inbox.length) return res(inbox.shift());
        if (closed) return res(null);
        const waiter = (m) => { clearTimeout(t); res(m); };
        // a timed out wait must not stay in the queue: it would swallow the next message
        const t = setTimeout(() => { const i = waiting.indexOf(waiter); if (i >= 0) waiting.splice(i, 1); rej(new Error("timed out waiting for a message")); }, ms);
        waiting.push(waiter);
      }),
      close: () => ws.close(),
      get closed() { return closed; },
    });
    ws.onerror = () => reject(new Error("cannot connect"));
  });
}

const client = async (p = port, token = "") => {
  const c = await connect(p);
  c.send(concat([text("hello-client"), text(token), nat(12)]));
  const welcome = new Reader(await c.next());
  assert.equal(welcome.text(), "welcome");
  c.limit = welcome.nat();
  return c;
};
const worker = async (platform, version = 12, p = port, token = "", capabilities = []) => { const w = await connect(p); w.send(concat([text("hello-worker"), text(platform), nat(version), text(token), textList(capabilities)])); return w; };
const submit = (c, id, platform, lease, request, requires = []) => c.send(concat([text("submit"), nat(id), text(platform), nat(lease), bytes(request), textList(requires)]));
const parseRun = (m) => { const r = new Reader(m); assert.equal(r.text(), "run"); return { id: r.nat(), request: r.bytes() }; };
// the next `result`, skipping the reports of why jobs wait
const resultOf = async (c) => {
  for (;;) {
    const m = await c.next();
    const tag = new Reader(m).text();
    if (tag === "result") return parseResult(m);
  }
};
const done = (w, id, response) => w.send(concat([text("done"), nat(id), bytes(response)]));
const early = (w, id, event) => w.send(concat([text("early"), nat(id), bytes(event)]));
const parseResult = (m) => { const r = new Reader(m); assert.equal(r.text(), "result"); return { id: r.nat(), response: r.bytes() }; };
const errorText = (response) => { const r = new Reader(response); assert.equal(r.text(), "error"); return r.text(); };
const ok = (name) => console.log(`ok: ${name}`);
const settle = (ms) => new Promise((r) => setTimeout(r, ms));

// a worker with another protocol version is rejected
{
  const w = await worker("p", 99);
  const msg = new Reader(await w.next());
  assert.equal(msg.text(), "rejected");
  assert.match(msg.text(), /protocol version 99 is not supported/);
  ok("a worker with another protocol version is rejected");
}

// so is a client of another version, or one that announces none
for (const [hello, expected] of [
  [[text("hello-client"), text(""), nat(99)], /protocol version 99 is not supported/],
  [[text("hello-client"), text("")], /announces no protocol version/],
]) {
  const c = await connect(port);
  c.send(concat(hello));
  const msg = new Reader(await c.next());
  assert.equal(msg.text(), "rejected");
  assert.match(msg.text(), expected);
  c.close();
}
ok("a client of another or of no protocol version is rejected");

// a job for a platform nobody serves fails instead of waiting for ever
{
  const c = await client();
  submit(c, 0, "nobody", 60, enc.encode("x"));
  const { response } = (await resultOf(c));
  assert.match(errorText(response), /no worker is registered for platform nobody/);
  c.close();
  ok("a job for a platform with no worker fails");
}

{
  const c = await client();
  c.send(concat([text("worker-wait"), nat(0)]));
  submit(c, 0, "nobody", 60, enc.encode("x"));
  assert.match(errorText((await resultOf(c)).response), /no worker is registered for platform nobody \(waited 0s\)/);
  c.close();
  ok("a client's own waiting time for a worker replaces the broker's");
}

// a job is run by a worker of its platform and the answer returns to the client
{
  const w = await worker("p1");
  const c = await client();
  submit(c, 7, "p1", 60, enc.encode("request-bytes"));
  const run = parseRun(await w.next());
  assert.equal(dec.decode(run.request), "request-bytes");
  done(w, run.id, enc.encode("response-bytes"));
  const result = (await resultOf(c));
  assert.equal(result.id, 7);
  assert.equal(dec.decode(result.response), "response-bytes");
  w.close(); c.close();
  ok("a job is served by a worker of its platform");
}

// two clients that use the same job id do not get each other's answers (the broker keys jobs itself)
{
  const w = await worker("p2");
  const a = await client();
  const b = await client();
  submit(a, 0, "p2", 60, enc.encode("from-a"));
  submit(b, 0, "p2", 60, enc.encode("from-b"));
  for (let i = 0; i < 2; i++) {
    const run = parseRun(await w.next());
    done(w, run.id, enc.encode("answer:" + dec.decode(run.request)));
  }
  assert.equal(dec.decode((await resultOf(a)).response), "answer:from-a");
  assert.equal(dec.decode((await resultOf(b)).response), "answer:from-b");
  w.close(); a.close(); b.close();
  ok("clients with the same job id are kept apart");
}

// a worker that goes away with a job: another worker runs it again
{
  const w1 = await worker("p3");
  const c = await client();
  submit(c, 1, "p3", 60, enc.encode("again"));
  parseRun(await w1.next());
  const w2 = await worker("p3");
  w1.close();
  const run = parseRun(await w2.next());
  done(w2, run.id, enc.encode("second"));
  assert.equal(dec.decode((await resultOf(c)).response), "second");
  w2.close(); c.close();
  ok("a job whose worker went away is run again by another worker");
}

// an early event is ordered before the result, and visibility makes worker loss terminal
{
  const w = await worker("early");
  const c = await client();
  submit(c, 9, "early", 60, enc.encode("request"));
  const run = parseRun(await w.next());
  early(w, run.id, enc.encode("immutable-publication"));
  const event = new Reader(await c.next());
  assert.equal(event.text(), "early");
  assert.equal(event.nat(), 9);
  assert.equal(dec.decode(event.bytes()), "immutable-publication");
  w.close();
  const { id, response } = await resultOf(c);
  assert.equal(id, 9);
  assert.match(errorText(response), /after an early output became visible; the Action is not retried/);
  c.close();
  ok("an early event is forwarded and its job is not retried after worker loss");
}

// a draining worker finishes its job, is given no other and is disconnected
{
  const w = await worker("drain");
  const c = await client();
  submit(c, 20, "drain", 60, enc.encode("running"));
  const run = parseRun(await w.next());
  w.send(text("drain"));
  submit(c, 21, "drain", 60, enc.encode("queued"));
  await settle(50);
  done(w, run.id, enc.encode("finished"));
  const first = await resultOf(c);
  assert.equal(first.id, 20);
  assert.equal(dec.decode(first.response), "finished");
  const second = await resultOf(c);
  assert.equal(second.id, 21);
  assert.match(errorText(second.response), /no worker is registered for platform drain/);
  w.close(); c.close();
  ok("a draining worker finishes its job and is given no other");
}

// after the last attempt the job fails and names the attempts
{
  const c = await client();
  submit(c, 2, "p4", 60, enc.encode("doomed"));
  // the job waits for a worker; each one takes it and disappears
  for (let i = 0; i < 3; i++) {
    const w = await worker("p4");
    parseRun(await w.next());
    w.close();
    await settle(50);
  }
  const { response } = (await resultOf(c));
  assert.match(errorText(response), /the worker was lost while running the job \(3 attempts\)/);
  c.close();
  ok("a job fails after the last attempt, naming the attempts");
}

// a worker that does not answer within the lease is lost
{
  const silent = await worker("p5");
  const c = await client();
  submit(c, 3, "p5", 1, enc.encode("slow"));
  parseRun(await silent.next());
  const healthy = await worker("p5");
  const run = parseRun(await healthy.next(5000));
  assert.equal(silent.closed || (await silent.next(3000)) === null, true);
  done(healthy, run.id, enc.encode("done late"));
  assert.equal(dec.decode((await resultOf(c)).response), "done late");
  healthy.close(); c.close();
  ok("a job whose worker hangs is run again when the lease runs out");
}

// the broker tells a client its limit on jobs in flight and refuses a submission beyond it
{
  const c = await client(small.port);
  assert.equal(c.limit, 2);
  submit(c, 0, "q", 60, enc.encode("x"));
  submit(c, 1, "q", 60, enc.encode("x"));
  submit(c, 2, "q", 60, enc.encode("x"));
  const { id, response } = (await resultOf(c));
  assert.equal(id, 2);
  assert.match(errorText(response), /allows 2 jobs in flight/);
  c.close();
  ok("the limit on jobs in flight is told at connect and enforced");
}

// fairness: one worker; A has three jobs queued when B submits one: B is served right after A's running job
{
  const w = await worker("fair");
  const a = await client();
  const b = await client();
  submit(a, 0, "fair", 60, enc.encode("a0"));
  const first = parseRun(await w.next());
  assert.equal(dec.decode(first.request), "a0");
  submit(a, 1, "fair", 60, enc.encode("a1"));
  submit(a, 2, "fair", 60, enc.encode("a2"));
  await settle(100);
  submit(b, 0, "fair", 60, enc.encode("b0"));
  await settle(100);
  const served = [];
  done(w, first.id, enc.encode("r"));
  for (let i = 0; i < 3; i++) {
    const run = parseRun(await w.next());
    served.push(dec.decode(run.request));
    done(w, run.id, enc.encode("r"));
  }
  assert.deepEqual(served, ["b0", "a1", "a2"]);
  w.close(); a.close(); b.close();
  ok("a connection with many jobs does not make another connection's job wait behind all of them");
}

// a connection that goes away: its waiting jobs are dropped and its running job is told to stop
{
  const w = await worker("gone");
  const a = await client();
  submit(a, 0, "gone", 60, enc.encode("running"));
  parseRun(await w.next());
  submit(a, 1, "gone", 60, enc.encode("waiting"));
  await settle(100);
  a.close();
  const cancel = new Reader(await w.next());
  assert.equal(cancel.text(), "cancel");
  // the worker answers the stopped job; the dropped one is not handed out, the next connection's job is
  const c = await client();
  submit(c, 0, "gone", 60, enc.encode("next"));
  done(w, 0, enc.encode("stopped"));
  const run = parseRun(await w.next());
  assert.equal(dec.decode(run.request), "next");
  done(w, run.id, enc.encode("ok"));
  assert.equal(dec.decode((await resultOf(c)).response), "ok");
  w.close(); c.close();
  ok("a connection that went away has its waiting jobs dropped and its running job cancelled");
}

// the client of a running job goes away and then the worker is lost: the job is not run again by another worker
{
  const w = await worker("orphan");
  const a = await client();
  submit(a, 0, "orphan", 60, enc.encode("orphaned"));
  parseRun(await w.next());
  a.close();
  assert.equal(new Reader(await w.next()).text(), "cancel");
  w.close();
  await settle(200);
  const w2 = await worker("orphan");
  await assert.rejects(() => w2.next(700), /timed out/);
  const c = await client();
  submit(c, 0, "orphan", 60, enc.encode("live"));
  const run = parseRun(await w2.next());
  assert.equal(dec.decode(run.request), "live");
  done(w2, run.id, enc.encode("ok"));
  assert.equal(dec.decode((await resultOf(c)).response), "ok");
  w2.close(); c.close();
  ok("a job whose client went away is not run again when its worker is lost");
}

// a job that waits is told why
{
  const w = await worker("why");
  const holder = await client();
  const waiter = await client();
  submit(holder, 0, "why", 60, enc.encode("holds"));
  const held = parseRun(await w.next());
  submit(waiter, 0, "why", 60, enc.encode("waits"));
  const report = new Reader(await waiter.next(5000));
  assert.equal(report.text(), "waiting");
  assert.equal(report.text(), "why");
  assert.deepEqual([report.nat(), report.nat(), report.nat(), report.nat()], [1, 1, 1, 0]);
  done(w, held.id, enc.encode("x"));
  const run = parseRun(await w.next());
  done(w, run.id, enc.encode("y"));
  w.close(); holder.close(); waiter.close();
  ok("a job that waits is told why");
}

// authentication: the token of the role is needed, a client token does not make a worker and the other way round
{
  const rejection = async (c) => {
    const r = new Reader(await c.next());
    assert.equal(r.text(), "rejected");
    return r.text();
  };
  const noToken = await connect(secured.port);
  noToken.send(concat([text("hello-client"), text(""), nat(12)]));
  assert.match(await rejection(noToken), /unauthorized: the client token/);
  const workerAsClient = await connect(secured.port);
  workerAsClient.send(concat([text("hello-client"), text("worker-secret"), nat(12)]));
  assert.match(await rejection(workerAsClient), /unauthorized: the client token/);
  assert.match(await rejection(await worker("p", 12, secured.port, "")), /unauthorized: the worker token/);
  assert.match(await rejection(await worker("p", 12, secured.port, "client-secret")), /unauthorized: the worker token/);
  // the right tokens work together
  const w = await worker("sec", 12, secured.port, "worker-secret");
  const c = await client(secured.port, "ci-secret");
  submit(c, 0, "sec", 60, enc.encode("secured"));
  const run = parseRun(await w.next());
  done(w, run.id, enc.encode("ok"));
  assert.equal(dec.decode((await resultOf(c)).response), "ok");
  w.close(); c.close();
  ok("tokens are required, of the right role, and then the broker works");
}

// the client is told which attempt a worker has; what it says is used already still counts at a new broker
{
  const w1 = await worker("p9");
  const c = await client();
  c.send(concat([text("submit"), nat(5), text("p9"), nat(60), bytes(enc.encode("x")), textList([]), nat(1)]));
  parseRun(await w1.next());
  await settle(200);
  assert.deepEqual(c.started, [[5, 2]]);
  w1.close();
  const w2 = await worker("p9");
  parseRun(await w2.next());
  await settle(200);
  assert.deepEqual(c.started, [[5, 2], [5, 3]]);
  w2.close();
  assert.match(errorText((await resultOf(c)).response), /3 attempts/);
  c.send(concat([text("submit"), nat(6), text("p9"), nat(60), bytes(enc.encode("x")), textList([]), nat(3)]));
  assert.match(errorText((await resultOf(c)).response), /3 attempts/);
  c.send(text("ping"));
  assert.equal(new Reader(await c.next()).text(), "ping");
  c.close();
  ok("attempts are counted across brokers, and a ping is answered");
}

// demand observations: what waits, what runs, what clients hold back, and the totals
{
  const observed = await startBroker({ waitSeconds: 30, clientTokens: "c", workerTokens: "w", observerTokens: "o" });
  const observer = async (token) => {
    const o = await connect(observed.port);
    o.send(concat([text("hello-observer"), text(token)]));
    return o;
  };
  const observe = async (o) => {
    o.send(text("observe"));
    const r = new Reader(await o.next());
    assert.equal(r.text(), "observation");
    return JSON.parse(r.text());
  };
  for (const token of ["", "c", "w"]) {
    const refused = new Reader(await (async () => { const o = await observer(token); o.send(text("observe")); return o.next(); })());
    assert.equal(refused.text(), "rejected");
  }
  const o = await observer("o");
  const c = await client(observed.port, "c");
  submit(c, 1, "obs", 60, enc.encode("a"));
  submit(c, 2, "obs", 60, enc.encode("b"));
  c.send(concat([text("held"), text("obs"), nat(7), textList([])]));
  await settle(1100);
  let seen = await observe(o);
  assert.equal(seen.complete, false);
  assert.deepEqual(seen.pools, [{ platform: "obs", queued: 2, running: 0, held: 7, slots: { registered: 0, idle: 0, busy: 0, draining: 0 }, oldest_waiting_seconds: 1, provisionable: false, unsatisfiable: true }]);
  const w1 = await worker("obs", 12, observed.port, "w");
  const run1 = parseRun(await w1.next());
  c.send(concat([text("held"), text("obs"), nat(0), textList([])]));
  await settle(200);
  seen = await observe(o);
  assert.deepEqual([seen.pools[0].queued, seen.pools[0].running, seen.pools[0].held, seen.pools[0].slots.busy, seen.pools[0].unsatisfiable], [1, 1, 0, 1, false]);
  assert.equal(seen.totals.dispatched, 1);
  assert.ok(seen.totals.waiting_milliseconds >= 1000);
  done(w1, run1.id, enc.encode("ok"));
  await resultOf(c);
  parseRun(await w1.next());
  w1.close(); // lost: the second job is retried
  await settle(200);
  seen = await observe(o);
  assert.deepEqual([seen.totals.completed, seen.totals.lost, seen.totals.retried, seen.totals.dispatched], [1, 1, 1, 2]);
  c.close();
  await settle(200);
  assert.deepEqual((await observe(o)).pools, []);
  o.close();
  await observed.mf.dispose();
  ok("an observer with its token sees demand, slots and totals");
}

// provisionable pools: a job for a pooled platform waits for the pool, also after the last worker left
{
  const pooled = await startBroker({ waitSeconds: 1, pools: "pooled, other", provisionSeconds: 3 });
  const c = await client(pooled.port);
  submit(c, 1, "pooled", 60, enc.encode("a"));
  await settle(1500); // longer than the no-worker time
  const w = await worker("pooled", 12, pooled.port);
  const run = parseRun(await w.next());
  done(w, run.id, enc.encode("ok"));
  assert.equal(dec.decode((await resultOf(c)).response), "ok");
  w.close();
  await settle(200);
  submit(c, 2, "pooled", 60, enc.encode("b"));
  assert.match(errorText((await resultOf(c)).response), /the pool did not provide a worker for platform pooled \(waited 3s\)/);
  submit(c, 3, "unlisted", 60, enc.encode("c"));
  assert.match(errorText((await resultOf(c)).response), /no worker is registered for platform unlisted \(waited 1s\)/);
  const o = await connect(pooled.port);
  o.send(concat([text("hello-observer"), text("")]));
  o.send(text("observe"));
  const r = new Reader(await o.next());
  assert.equal(r.text(), "observation");
  assert.deepEqual(JSON.parse(r.text()).pools.map((p) => [p.platform, p.provisionable]), [["other", true], ["pooled", true]]);
  o.close(); c.close();
  await pooled.mf.dispose();
  ok("a pooled platform waits for its pool; others fail after the no-worker time");
}

// jobs that waited behind the only worker fail when it is lost and none comes
{
  const w = await worker("p-lost");
  const c = await client();
  submit(c, 1, "p-lost", 60, enc.encode("a"));
  submit(c, 2, "p-lost", 60, enc.encode("b"));
  parseRun(await w.next());
  await settle(1500);
  w.close();
  const failed = [await resultOf(c), await resultOf(c)];
  for (const f of failed) assert.match(errorText(f.response), /no worker is registered for platform p-lost/);
  c.close();
  ok("waiting jobs of a lost platform fail after the no-worker time");
}

// requirements: only a worker that has every one of them gets the job (cantor.tests.brokerCapabilities)
{
  const c = await client();
  const a = await worker("m", 12, port, "", ["a"]);
  const b = await worker("m", 12, port, "", ["b"]);
  submit(c, 1, "m", 60, enc.encode("for-b"), ["b"]);
  const run = parseRun(await b.next());
  assert.equal(dec.decode(run.request), "for-b");
  done(b, run.id, enc.encode("by-b"));
  assert.equal(dec.decode((await resultOf(c)).response), "by-b");
  submit(c, 2, "m", 60, enc.encode("x"), ["c"]);
  assert.match(errorText((await resultOf(c)).response), /no worker is registered for platform m that provides c \(waited 1s; 2 workers/);
  submit(c, 3, "m", 60, enc.encode("x"), ["a", "b"]);
  assert.match(errorText((await resultOf(c)).response), /no single worker of platform m provides all of a, b/);
  a.close(); b.close(); c.close();
  ok("jobs go to workers that provide what they require");
}

// an older job that a worker cannot run does not block a later one; a pool that provides it keeps it waiting
{
  const capable = await startBroker({ waitSeconds: 1, pools: "q x, q y", provisionSeconds: 30, observerTokens: "" });
  const c = await client(capable.port);
  const plain = await worker("q", 12, capable.port);
  submit(c, 1, "q", 60, enc.encode("older"), ["x"]);
  submit(c, 2, "q", 60, enc.encode("later"));
  const run = parseRun(await plain.next());
  assert.equal(dec.decode(run.request), "later");
  done(plain, run.id, enc.encode("ok"));
  assert.equal((await resultOf(c)).id, 2);
  const o = await connect(capable.port);
  o.send(concat([text("hello-observer"), text("")]));
  o.send(concat([text("observe")]));
  const r = new Reader(await o.next());
  assert.equal(r.text(), "observation");
  assert.deepEqual(JSON.parse(r.text()).pools[0].requirements, [{ requires: ["x"], queued: 1, running: 0, held: 0, unsatisfiable: false }]);
  const x = await worker("q", 12, capable.port, "", ["x"]);
  const second = parseRun(await x.next());
  assert.equal(dec.decode(second.request), "older");
  done(x, second.id, enc.encode("ok"));
  assert.equal((await resultOf(c)).id, 1);
  await capable.mf.dispose();
  ok("an incompatible older job does not block a later one");
}

// the retry of a lost worker's job keeps the requirements
{
  const c = await client();
  const plain = await worker("r");
  const z = await worker("r", 12, port, "", ["z"]);
  submit(c, 1, "r", 60, enc.encode("x"), ["z"]);
  parseRun(await z.next());
  z.close();
  assert.match(errorText((await resultOf(c)).response), /no worker is registered for platform r that provides z/);
  plain.close(); c.close();
  ok("a retry keeps the requirements");
}

// sub-Actions: the job that asks lends its slot to what it asked for (test/e2e/hello-sub-actions)
{
  const w = await worker("sub");
  const c = await client(small.port);
  const sw = await worker("sub", 12, small.port);
  const submitSub = (id, parent, exempt, request) => c.send(concat([text("submit"), nat(id), text("sub"), nat(60), bytes(enc.encode(request)), textList([]), nat(0), nat(parent), nat(exempt)]));
  submit(c, 1, "sub", 60, enc.encode("outer"));
  assert.equal(parseRun(await sw.next()).id, 1);
  submit(c, 2, "sub", 60, enc.encode("queued"));
  sw.send(concat([text("sub"), nat(1), nat(7), bytes(enc.encode("ask"))]));
  const asked = new Reader(await c.next());
  assert.deepEqual([asked.text(), asked.nat(), asked.nat(), dec.decode(asked.bytes())], ["sub", 1, 7, "ask"]);
  // both slots of the client are taken: the exempt sub-job is accepted, and runs on the only worker at once
  submitSub(3, 1, 1, "lent");
  const lent = parseRun(await sw.next());
  assert.equal(dec.decode(lent.request), "lent");
  submitSub(4, 1, 0, "over");
  assert.match(errorText((await resultOf(c)).response), /jobs in flight per connection/);
  // an early output of the lent job reaches its client, and the client's notice of it the asking worker
  sw.send(concat([text("early"), nat(lent.id), bytes(enc.encode("lent-early"))]));
  const early = new Reader(await c.next());
  assert.deepEqual([early.text(), early.nat(), dec.decode(early.bytes())], ["early", lent.id, "lent-early"]);
  c.send(concat([text("sub-early"), nat(1), nat(7), bytes(enc.encode("ready"))]));
  const notice = new Reader(await sw.next());
  assert.deepEqual([notice.text(), notice.nat(), notice.nat(), dec.decode(notice.bytes())], ["sub-early", 1, 7, "ready"]);
  done(sw, lent.id, enc.encode("sub-done"));
  assert.equal((await resultOf(c)).id, 3);
  c.send(concat([text("sub-reply"), nat(1), nat(7), bytes(enc.encode("answer"))]));
  const answered = new Reader(await sw.next());
  assert.deepEqual([answered.text(), answered.nat(), answered.nat(), dec.decode(answered.bytes())], ["sub-reply", 1, 7, "answer"]);
  // the job ends while something it asked for runs: that is cancelled, and the worker is free after it
  submitSub(5, 1, 1, "abandoned");
  assert.equal(parseRun(await sw.next()).id, 5);
  done(sw, 1, enc.encode("outer-done"));
  assert.equal((await resultOf(c)).id, 1);
  assert.equal(new Reader(await sw.next()).text(), "cancel");
  done(sw, 5, enc.encode("cancelled"));
  assert.equal((await resultOf(c)).id, 5);
  assert.equal(parseRun(await sw.next()).id, 2);
  done(sw, 2, enc.encode("ok"));
  assert.equal((await resultOf(c)).id, 2);
  submitSub(6, 1, 1, "late");
  assert.match(errorText((await resultOf(c)).response), /has ended/);
  w.close(); sw.close(); c.close();
  ok("a job lends its slot to its sub-job");
}

// a volunteer is known by its token, reported apart, and named to the client before its result
{
  const broker = await startBroker({ clientTokens: "client-secret", workerTokens: "worker-secret", volunteerTokens: "alice=alice-secret", observerTokens: "watch" });
  const w = await worker("vol+e", 12, broker.port, "alice-secret");
  const c = await client(broker.port, "client-secret");
  submit(c, 1, "vol+e", 30, enc.encode("request"));
  const run = parseRun(await w.next());
  const o = await connect(broker.port);
  o.send(concat([text("hello-observer"), text("watch")]));
  o.send(text("observe"));
  const seen = new Reader(await o.next());
  seen.text();
  const pool = JSON.parse(seen.text()).pools.find((p) => p.platform === "vol+e");
  assert.equal(pool.running, 0);
  assert.deepEqual(pool.volunteer, { registered: 1, busy: 1 });
  done(w, run.id, enc.encode("response"));
  let msg = new Reader(await c.next());
  let tag = msg.text();
  while (tag === "started" || tag === "waiting") { msg = new Reader(await c.next()); tag = msg.text(); }
  assert.equal(tag, "origin");
  assert.equal(msg.nat(), 1);
  assert.equal(msg.text(), "alice");
  w.close(); c.close(); o.close();
  await broker.mf.dispose();
  ok("a volunteer is reported apart and named before its result");
}

// a deployment serves nobody until both token lists are set
for (const [clientTokens, workerTokens, status] of [["", "", 503], ["c", "", 503], ["c", "w", 426]]) {
  const deployed = await startBroker({ requireTokens: "1", clientTokens, workerTokens });
  assert.equal((await fetch(`http://127.0.0.1:${deployed.port}/`)).status, status);
  await deployed.mf.dispose();
}
ok("a deployment without token secrets refuses every request");

await mf.dispose();
await small.mf.dispose();
await secured.mf.dispose();
console.log("WORKERD BROKER OK");
process.exit(0);
