import { DurableObject } from "cloudflare:workers";

const BROKER_PORT = 8080;
const INACTIVITY_TIMEOUT_MS = 10 * 60 * 1000;
const MAX_FRAME_BYTES = 64 * 1024 * 1024;

function concat(parts) {
  const result = new Uint8Array(parts.reduce((length, part) => length + part.length, 0));
  let offset = 0;
  for (const part of parts) {
    result.set(part, offset);
    offset += part.length;
  }
  return result;
}

function nat(value) {
  const result = new Uint8Array(8);
  new DataView(result.buffer).setBigUint64(0, BigInt(value));
  return result;
}

function text(value) {
  const encoded = new TextEncoder().encode(value);
  return concat([nat(encoded.length), encoded]);
}

// Version zero is always invalid. A complete rejection verifies the broker, not just the sidecar,
// without registering a worker or creating any job state.
const READINESS_FRAME = (() => {
  const body = concat([text("hello-worker"), text("readiness"), nat(0), text("")]);
  return concat([nat(body.length), body]);
})();

function framedReader(reader) {
  let buffered = new Uint8Array(0);
  return async (length) => {
    while (buffered.byteLength < length) {
      const { done, value } = await reader.read();
      if (done) throw new Error("the broker TCP connection closed during a frame");
      const combined = new Uint8Array(buffered.byteLength + value.byteLength);
      combined.set(buffered);
      combined.set(value, buffered.byteLength);
      buffered = combined;
    }
    const bytes = buffered.slice(0, length);
    buffered = buffered.slice(length);
    return bytes;
  };
}

// The container speaks cantor's raw TCP protocol. This bridge preserves its 64-bit big-endian
// frame boundaries and propagates closure; it has no routing, authentication, queue, or job state.
async function bridgeWebSocket(ctx, container) {
  const pair = new WebSocketPair();
  const client = pair[0];
  const server = pair[1];
  // Do not hibernate a DO whose only live state is this connection's byte-stream pump.
  server.accept();
  const socket = container.getTcpPort(BROKER_PORT).connect("127.0.0.1:8080");
  await socket.opened;
  const readExactly = framedReader(socket.readable.getReader());
  const writer = socket.writable.getWriter();
  const closeSocket = async () => {
    // Force-closing immediately cancels the writer's EOF before workerd's container RPC delivers it.
    try { await writer.close(); } catch { /* the broker may already have closed it */ }
    await Promise.race([socket.closed.catch(() => {}), scheduler.wait(1000)]);
    await socket.close().catch(() => {});
  };
  let incoming = Promise.resolve();
  server.addEventListener("message", (event) => {
    incoming = incoming.then(async () => {
      const payload = typeof event.data === "string" ? null : new Uint8Array(
        typeof event.data.arrayBuffer === "function" ? await event.data.arrayBuffer() : event.data,
      );
      if (payload === null || payload.byteLength > MAX_FRAME_BYTES) {
        throw new Error("cantor requires a bounded binary WebSocket message");
      }
      await writer.write(nat(payload.byteLength));
      await writer.write(payload);
    }).catch(async () => {
      await closeSocket();
      server.close(1011, "broker bridge closed");
    });
  });
  const brokerToWebSocket = (async () => {
    try {
      for (;;) {
        const header = await readExactly(8);
        const length = Number(new DataView(header.buffer).getBigUint64(0));
        if (!Number.isSafeInteger(length) || length > MAX_FRAME_BYTES) {
          throw new Error("broker frame exceeds the bridge limit");
        }
        server.send(await readExactly(length));
      }
    } catch { /* closing or loss of either peer ends both directions */ }
    finally {
      await closeSocket();
      try { server.close(1000, "broker closed"); } catch { /* already closing */ }
    }
  })();
  const closed = new Promise((resolve) => {
    server.addEventListener("close", () => { void closeSocket().then(resolve); }, { once: true });
    server.addEventListener("error", () => { void closeSocket().then(resolve); }, { once: true });
  });
  ctx.waitUntil(Promise.allSettled([brokerToWebSocket, closed, incoming]));
  return new Response(null, { status: 101, webSocket: client });
}

export class BrokerContainer extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    if (ctx.container?.running) {
      void ctx.blockConcurrencyWhile(() => ctx.container.setInactivityTimeout(INACTIVITY_TIMEOUT_MS));
      this.observeExit();
    }
  }

  async fetch(request) {
    const url = new URL(request.url);
    // This unauthenticated control route exists only for the loopback functional spike. A deployed
    // service must not expose it as written. It deliberately has no snapshot or recovery operation.
    if (url.pathname === "/__spike/stop") {
      if (request.method !== "POST") return new Response("method not allowed\n", { status: 405 });
      if (this.ctx.container?.running) await this.ctx.container.destroy("local spike stop");
      return new Response("stopped\n");
    }
    if (url.pathname !== "/" && url.pathname !== "/health" && url.pathname !== "/ws") {
      return new Response("not found\n", { status: 404 });
    }
    const upgraded = request.headers.get("Upgrade")?.toLowerCase() === "websocket";
    const health = url.pathname === "/health";
    if (!upgraded && !health) {
      return new Response("cantor broker container: connect with a WebSocket\n", { status: 426 });
    }

    this.starting ??= this.startAndWaitForPort().finally(() => {
      this.starting = undefined;
    });
    await this.starting;
    if (upgraded) return bridgeWebSocket(this.ctx, this.ctx.container);
    return Response.json({ status: "ready", incarnation: this.incarnation });
  }

  async startAndWaitForPort() {
    const container = this.ctx.container;
    if (!container) throw new Error("the Durable Object has no container binding");
    if (!container.running) {
      this.incarnation = crypto.randomUUID();
      container.start({
        enableInternet: false,
        env: {
          CANTOR_BROKER_CLIENT_TOKENS: this.env.CLIENT_TOKENS ?? "",
          CANTOR_BROKER_WORKER_TOKENS: this.env.WORKER_TOKENS ?? "",
          CANTOR_BROKER_WAIT_SECONDS: this.env.WAIT_SECONDS ?? "3",
        },
      });
    }
    this.observeExit();
    await container.setInactivityTimeout(INACTIVITY_TIMEOUT_MS);
    const port = container.getTcpPort(BROKER_PORT);
    let lastError;
    for (let attempt = 0; attempt < 150; attempt++) {
      let socket;
      try {
        socket = port.connect("127.0.0.1:8080");
        await socket.opened;
        const readExactly = framedReader(socket.readable.getReader());
        const writer = socket.writable.getWriter();
        await writer.write(READINESS_FRAME);
        const header = await readExactly(8);
        const length = Number(new DataView(header.buffer).getBigUint64(0));
        if (!Number.isSafeInteger(length) || length > MAX_FRAME_BYTES) {
          throw new Error("invalid readiness response frame length");
        }
        const response = new TextDecoder().decode(await readExactly(length));
        if (!response.includes("protocol version 0 is not supported")) {
          throw new Error(`unexpected broker readiness response: ${response}`);
        }
        await socket.close();
        return;
      } catch (error) {
        lastError = error;
        if (socket) await socket.close().catch(() => {});
      }
      await scheduler.wait(200);
    }
    throw new Error("the broker did not complete its readiness exchange within 30 seconds", { cause: lastError });
  }

  observeExit() {
    if (this.monitoring) return;
    this.monitoring = this.ctx.container.monitor()
      .then(() => console.log("broker container exited"))
      .catch((error) => console.log(`broker container stopped: ${error}`))
      .finally(() => {
        this.monitoring = undefined;
      });
    this.ctx.waitUntil(this.monitoring);
  }
}

export default {
  async fetch(request, env) {
    return env.BROKER.get(env.BROKER.idFromName("local-unison-broker")).fetch(request);
  },
};
