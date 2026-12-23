import { execFile, execFileSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { Log, LogLevel, Miniflare, convertV4MiniflareOptions } from "miniflare";

const execFileAsync = promisify(execFile);

export function dockerSocket() {
  const configured = process.env.CANTOR_DOCKER_HOST ?? process.env.DOCKER_HOST;
  if (configured) return configured;
  if (process.platform === "darwin" && existsSync(`${process.env.HOME}/.colima/default/docker.sock`)) {
    return `unix://${process.env.HOME}/.colima/default/docker.sock`;
  }
  try {
    return execFileSync("docker", ["context", "inspect", "--format", "{{.Endpoints.docker.Host}}"], { encoding: "utf8" }).trim();
  } catch {
    return "unix:///var/run/docker.sock";
  }
}

let brokerInstance = 0;
export async function startBroker({ port = 0, imageName = process.env.BROKER_IMAGE ?? "cantor-miniflare-broker:linux-amd64", clientTokens = "", workerTokens = "", waitSeconds = 3 } = {}) {
  const script = readFileSync(fileURLToPath(new URL("./worker.mjs", import.meta.url)), "utf8");
  // Container names otherwise collide with uncleaned containers from an earlier crashed process.
  const workerName = `cantor-miniflare-broker-${process.pid}-${++brokerInstance}`;
  const mf = new Miniflare(convertV4MiniflareOptions({
    name: workerName,
    modules: true,
    script,
    compatibilityDate: "2026-07-30",
    durableObjects: {
      BROKER: {
        className: "BrokerContainer",
        container: { imageName },
      },
    },
    bindings: {
      CLIENT_TOKENS: clientTokens,
      WORKER_TOKENS: workerTokens,
      WAIT_SECONDS: String(waitSeconds),
    },
    containerEngine: dockerSocket(),
    log: new Log(process.env.CANTOR_MINIFLARE_DEBUG === "1" ? LogLevel.DEBUG : LogLevel.WARN),
    host: "127.0.0.1",
    port,
  }));
  const url = await mf.ready;
  let stopping;
  const stop = () => stopping ??= (async () => {
    let failure;
    try {
      const response = await fetch(`http://127.0.0.1:${url.port}/__spike/stop`, {
        method: "POST",
        signal: AbortSignal.timeout(10000),
      });
      if (!response.ok) throw new Error(`container cleanup returned ${response.status}: ${await response.text()}`);
    } catch (error) {
      failure = error;
    }
    try {
      await mf.dispose();
      // Disposal alone can leave the broker's egress sidecar behind after local container tests.
      const dockerOptions = {
        env: { ...process.env, DOCKER_HOST: dockerSocket() },
        timeout: 10000,
      };
      const { stdout } = await execFileAsync("docker", [
        "ps", "-aq", "--filter", `name=${workerName}`,
      ], dockerOptions);
      const ids = stdout.trim().split("\n").filter(Boolean);
      if (ids.length) await execFileAsync("docker", ["rm", "-f", ...ids], dockerOptions);
    } catch (error) {
      failure ??= error;
    }
    if (failure) throw failure;
  })();
  return { mf, port: Number(url.port), dockerSocket: dockerSocket(), stop };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const { port, dockerSocket: socket, stop } = await startBroker({
    port: Number(process.env.PORT ?? 0),
    clientTokens: process.env.CANTOR_BROKER_CLIENT_TOKENS ?? "",
    workerTokens: process.env.CANTOR_BROKER_WORKER_TOKENS ?? "",
    waitSeconds: Number(process.env.WAIT_SECONDS ?? 3),
  });
  console.log(`listening ${port}`);
  console.log(`docker ${socket}`);
  let closing = false;
  const close = async () => {
    if (closing) return;
    closing = true;
    await stop();
    process.exit(0);
  };
  process.once("SIGTERM", close);
  process.once("SIGINT", close);
  process.stdin.resume();
  process.stdin.on("end", close);
}
