// Runs the broker (tools/deploy/cloudflare/broker/broker.ts) on workerd through Miniflare and prints "listening <port>".
// Types are stripped by Node (the file uses only erasable TypeScript syntax); there is no build step.
import { readFileSync } from "node:fs";
import { stripTypeScriptTypes } from "node:module";
import { fileURLToPath } from "node:url";
import { Miniflare } from "miniflare";

export async function startBroker({ port = 0, waitSeconds = 5, limit = 128, reportSeconds = 3, clientTokens = "", workerTokens = "", observerTokens = "", volunteerTokens = "", requireTokens = "", pools = "", provisionSeconds = 600 } = {}) {
  const source = readFileSync(fileURLToPath(new URL("../../deploy/cloudflare/broker/broker.ts", import.meta.url)), "utf8");
  const mf = new Miniflare({
    modules: true,
    script: stripTypeScriptTypes(source),
    compatibilityDate: "2025-01-01",
    durableObjects: { BROKER: "Broker" },
    bindings: { WAIT_SECONDS: String(waitSeconds), LIMIT: String(limit), REPORT_SECONDS: String(reportSeconds), CLIENT_TOKENS: clientTokens, WORKER_TOKENS: workerTokens, OBSERVER_TOKENS: observerTokens, VOLUNTEER_TOKENS: volunteerTokens, REQUIRE_TOKENS: requireTokens, POOLS: pools, PROVISION_SECONDS: String(provisionSeconds) },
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
    limit: Number(process.env.LIMIT ?? 128),
    reportSeconds: Number(process.env.REPORT_SECONDS ?? 3),
    clientTokens: process.env.CANTOR_BROKER_CLIENT_TOKENS ?? "",
    workerTokens: process.env.CANTOR_BROKER_WORKER_TOKENS ?? "",
    volunteerTokens: process.env.CANTOR_BROKER_VOLUNTEER_TOKENS ?? "",
    observerTokens: process.env.CANTOR_BROKER_OBSERVER_TOKENS ?? "",
  });
  console.log(`listening ${port}`);
  process.stdin.resume();
  process.stdin.on("end", () => process.exit(0));
}
