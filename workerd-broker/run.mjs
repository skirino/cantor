// Runs the broker (broker.ts) on workerd through Miniflare and prints "listening <port>".
// Types are stripped by Node (the file uses only erasable TypeScript syntax); there is no build step.
import { readFileSync } from "node:fs";
import { stripTypeScriptTypes } from "node:module";
import { fileURLToPath } from "node:url";
import { Miniflare } from "miniflare";

export async function startBroker({ port = 0, waitSeconds = 5 } = {}) {
  const source = readFileSync(fileURLToPath(new URL("./broker.ts", import.meta.url)), "utf8");
  const mf = new Miniflare({
    modules: true,
    script: stripTypeScriptTypes(source),
    compatibilityDate: "2025-01-01",
    durableObjects: { BROKER: "Broker" },
    bindings: { WAIT_SECONDS: String(waitSeconds) },
    host: "127.0.0.1",
    port,
  });
  const url = await mf.ready;
  return { mf, port: Number(url.port) };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const { port } = await startBroker({
    port: Number(process.env.PORT ?? 0),
    waitSeconds: Number(process.env.WAIT_SECONDS ?? 5),
  });
  console.log(`listening ${port}`);
  process.stdin.resume();
  process.stdin.on("end", () => process.exit(0));
}
