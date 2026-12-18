// The behaviour of the Unison broker (src/73_broker_tests.u), checked against the workerd broker with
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
class Reader {
  at = 0;
  constructor(buf) { this.buf = buf; }
  nat() { const n = Number(new DataView(this.buf.buffer, this.buf.byteOffset + this.at, 8).getBigUint64(0)); this.at += 8; return n; }
  bytes() { const n = this.nat(); const o = this.buf.slice(this.at, this.at + n); this.at += n; return o; }
  text() { return dec.decode(this.bytes()); }
}

const { mf, port } = await startBroker({ waitSeconds: 1 });
const url = `ws://127.0.0.1:${port}/`;

function connect() {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url);
    ws.binaryType = "arraybuffer";
    const inbox = [];
    const waiting = [];
    let closed = false;
    ws.onmessage = (ev) => {
      const m = new Uint8Array(ev.data);
      const w = waiting.shift();
      if (w) w(m); else inbox.push(m);
    };
    ws.onclose = () => { closed = true; for (const w of waiting.splice(0)) w(null); };
    ws.onopen = () => resolve({
      send: (m) => ws.send(m),
      next: (ms = 8000) => new Promise((res, rej) => {
        if (inbox.length) return res(inbox.shift());
        if (closed) return res(null);
        const t = setTimeout(() => rej(new Error("timed out waiting for a message")), ms);
        waiting.push((m) => { clearTimeout(t); res(m); });
      }),
      close: () => ws.close(),
      get closed() { return closed; },
    });
    ws.onerror = () => reject(new Error("cannot connect"));
  });
}

const client = async () => { const c = await connect(); c.send(text("hello-client")); return c; };
const worker = async (platform, version = 1) => { const w = await connect(); w.send(concat([text("hello-worker"), text(platform), nat(version)])); return w; };
const submit = (c, id, platform, lease, request) => c.send(concat([text("submit"), nat(id), text(platform), nat(lease), bytes(request)]));
const parseRun = (m) => { const r = new Reader(m); assert.equal(r.text(), "run"); return { id: r.nat(), request: r.bytes() }; };
const done = (w, id, response) => w.send(concat([text("done"), nat(id), bytes(response)]));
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

// a job for a platform nobody serves fails instead of waiting for ever
{
  const c = await client();
  submit(c, 0, "nobody", 60, enc.encode("x"));
  const { response } = parseResult(await c.next());
  assert.match(errorText(response), /no worker is registered for platform nobody/);
  c.close();
  ok("a job for a platform with no worker fails");
}

// a job is run by a worker of its platform and the answer returns to the client
{
  const w = await worker("p1");
  const c = await client();
  submit(c, 7, "p1", 60, enc.encode("request-bytes"));
  const run = parseRun(await w.next());
  assert.equal(dec.decode(run.request), "request-bytes");
  done(w, run.id, enc.encode("response-bytes"));
  const result = parseResult(await c.next());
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
  assert.equal(dec.decode(parseResult(await a.next()).response), "answer:from-a");
  assert.equal(dec.decode(parseResult(await b.next()).response), "answer:from-b");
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
  assert.equal(dec.decode(parseResult(await c.next()).response), "second");
  w2.close(); c.close();
  ok("a job whose worker went away is run again by another worker");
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
  const { response } = parseResult(await c.next());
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
  assert.equal(dec.decode(parseResult(await c.next()).response), "done late");
  healthy.close(); c.close();
  ok("a job whose worker hangs is run again when the lease runs out");
}

await mf.dispose();
console.log("WORKERD BROKER OK");
process.exit(0);
