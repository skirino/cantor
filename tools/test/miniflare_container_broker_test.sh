#!/usr/bin/env bash
# The unchanged Unison broker in a linux/amd64 container managed by workerd:
#   1. raw protocol, authentication, retry, early-publication and container lifecycle checks;
#   2. real Unison builds and an external Unison worker through the WebSocket/TCP bridge.
# Needs a Docker-compatible engine that can run linux/amd64 images (see the spike's README.md).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/e2e_tree.sh"
HERE="$ROOT/tools/test/miniflare-container-broker"
source "$ROOT/tools/lib/proc.sh"
cd "$HERE"
# The mise shims fail when no Node version is selected: use `mise exec` then.
if node --version >/dev/null 2>&1; then NODE=(node); NPM=(npm); else NODE=(mise exec -- node); NPM=(mise exec -- npm); fi
[ -d node_modules ] || "${NPM[@]}" ci --no-audit --no-fund

./build-image.sh
run_limited "${CANTOR_TIMEOUT:-180}" "${NODE[@]}" test.mjs

cd "$ROOT"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE
case "$(uname -sm)" in "Darwin arm64") platform=macos-arm64 ;; "Linux aarch64") platform=linux-arm64 ;; *) platform=linux-x86_64 ;; esac

work="$(mktemp -d)"
pids=()
cleanup() {
  local p watcher
  for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done
  # The launcher's signal handler destroys its container and removes both owned Docker containers.
  # Wait for that asynchronous cleanup, with a hard bound for a resistant process tree.
  (sleep 15; for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p" KILL; done) &
  watcher=$!
  for p in ${pids[@]+"${pids[@]}"}; do wait "$p" 2>/dev/null || true; done
  kill_tree "$watcher"; wait "$watcher" 2>/dev/null || true
  remove_tree "$work"
}
trap cleanup EXIT
mkdir "$work/basic" "$work/early"
cp -R "$ROOT/test/e2e/hello-basic/01-first-build/tree/." "$work/basic/"
cp -R "$ROOT/test/e2e/hello-early/01-overlap/tree/." "$work/early/"
add_shell_tools hello-basic "$work/basic"
add_shell_tools hello-early "$work/early"
store="$work/store"; mkdir -p "$store"
export CANTOR_STORE="$store"

# The container owns only broker memory. The build tool and external worker share this host store.
(sleep 3600 | CANTOR_BROKER_CLIENT_TOKENS=ci-token CANTOR_BROKER_WORKER_TOKENS=pool-token WAIT_SECONDS=2 "${NODE[@]}" "$HERE/run.mjs" >"$work/broker.out" 2>&1) &
broker=$!; pids+=("$broker")
for _ in $(seq 1 150); do grep -q listening "$work/broker.out" 2>/dev/null && break; sleep 0.2; done
port="$(awk '/listening/ {print $2}' "$work/broker.out")"
[ -n "$port" ] || { echo "FAIL: the container broker did not start" >&2; cat "$work/broker.out" >&2; exit 1; }
endpoint="ws://127.0.0.1:$port"

CANTOR_WORKER_TOKEN=pool-token "$DEV/bin/cantor-worker" "$store" "$endpoint" "$platform" >"$work/worker.out" 2>&1 &
worker=$!; pids+=("$worker")
CANTOR_WORKER_TOKEN=pool-token "$DEV/bin/cantor-worker" "$store" "$endpoint" "$platform" >"$work/worker2.out" 2>&1 &
worker2=$!; pids+=("$worker2")
sleep 1

cd "$work/basic"
out="$(CANTOR_BROKER_TOKEN=ci-token run_limited 120 "$DEV/bin/cantor" build --broker "$endpoint" //hello:shout 2>&1)" || {
  echo "FAIL: authenticated build through the container broker: $out" >&2; cat "$work/worker.out" "$work/worker2.out" >&2; exit 1;
}
echo "$out" | grep -q "\[ran\]     //hello:greeting" || { echo "FAIL: nothing ran: $out" >&2; exit 1; }
grep -q "HELLO" cantor-out/hello/shout/shout.txt || { echo "FAIL: wrong output" >&2; exit 1; }

cd "$work/early"
out="$(CANTOR_BROKER_TOKEN=ci-token run_limited 120 "$DEV/bin/cantor" build --broker "$endpoint" //early:proof 2>&1)" || {
  echo "FAIL: early-output build through the container broker: $out" >&2; cat "$work/worker.out" "$work/worker2.out" >&2; exit 1;
}
grep -q "dependent started before producer completion" cantor-out/early/proof/proof.txt || {
  echo "FAIL: the dependent did not consume the early output before producer completion: $out" >&2; exit 1;
}

# The real worker dying must not make the build tool fall back to local execution.
kill "$worker" "$worker2"
for _ in $(seq 1 50); do
  kill -0 "$worker" 2>/dev/null || kill -0 "$worker2" 2>/dev/null || break
  sleep 0.1
done
printf 'changed\n' > "$work/basic/hello/input.txt"
cd "$work/basic"
if out="$(CANTOR_BROKER_TOKEN=ci-token run_limited 120 "$DEV/bin/cantor" build --broker "$endpoint" //hello:shout 2>&1)"; then
  echo "FAIL: built without an external worker: $out" >&2; exit 1;
fi
echo "$out" | grep -q "no worker is registered" || { echo "FAIL: expected the no-worker error: $out" >&2; exit 1; }
echo "MINIFLARE CONTAINER BROKER BUILD OK"
