#!/usr/bin/env bash
# The broker as a Worker + Durable Object on workerd (tools/test/miniflare-broker/, run through Miniflare):
#   1. the protocol checks of tools/test/miniflare-broker/test.mjs (raw WebSocket clients and workers)
#   2. a real build: the Unison worker and the Unison build tool talk to it through ws://
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/e2e_tree.sh"
source "$ROOT/tools/lib/proc.sh"
cd "$ROOT/tools/test/miniflare-broker"
# the mise shims fail when no Node version is selected: use `mise exec` then
if node --version >/dev/null 2>&1; then NODE=(node); NPM=(npm); else NODE=(mise exec -- node); NPM=(mise exec -- npm); fi
[ -d node_modules ] || "${NPM[@]}" ci --no-audit --no-fund >/dev/null 2>&1 || "${NPM[@]}" ci --no-audit --no-fund

"${NODE[@]}" test.mjs 2>&1 | grep -v ExperimentalWarning | grep -v "trace-warnings"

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
cleanup() { for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done; remove_tree "$work"; }
trap cleanup EXIT
cp -R "$ROOT/test/e2e/hello-basic/01-first-build/tree/." "$work/"
add_shell_tools hello-basic "$work"
store="$work/.cantor/store"; mkdir -p "$store"
export CANTOR_STORE="$store"

# the broker on workerd (waits 3 seconds for a worker); its lifetime is tied to its standard input
(cd "$ROOT/tools/test/miniflare-broker" && sleep 3600 | WAIT_SECONDS=3 "${NODE[@]}" run.mjs >"$work/broker.out" 2>&1) >/dev/null 2>&1 &
pids+=($!)
for _ in $(seq 1 100); do grep -q listening "$work/broker.out" 2>/dev/null && break; sleep 0.2; done
port="$(awk '/listening/ {print $2}' "$work/broker.out")"
[ -n "$port" ] || { echo "FAIL: the workerd broker did not start" >&2; cat "$work/broker.out" >&2; exit 1; }
endpoint="ws://127.0.0.1:$port"

"$DEV/bin/cantor-worker" "$store" "$endpoint" "$platform" >"$work/worker.out" 2>&1 &
worker=$!; pids+=($worker)
sleep 1

cd "$work"
out="$("$DEV/bin/cantor" build --broker "$endpoint" //hello:shout 2>&1)" || { echo "FAIL: build through the workerd broker: $out" >&2; cat "$work/worker.out" >&2; exit 1; }
echo "$out" | grep -q "\[ran\]     //hello:greeting" || { echo "FAIL: nothing ran: $out" >&2; exit 1; }
grep -q "HELLO" cantor-out/hello/shout/shout.txt || { echo "FAIL: wrong output" >&2; exit 1; }
observed="$("$DEV/bin/cantor-broker" observe "ws://127.0.0.1" "$port" 2>&1)" || { echo "FAIL: observation of the workerd broker: $observed" >&2; exit 1; }
# every Action that ran was a job of the broker (how many depends on the shell tool bundle)
ran="$(echo "$out" | grep -c '^\[ran\]')"
echo "$observed" | grep -qE "\"completed\":$ran[,}]" || { echo "FAIL: $ran Actions ran, but the observation is: $observed" >&2; exit 1; }

kill "$worker"; sleep 1
printf 'changed\n' > hello/input.txt
if out="$("$DEV/bin/cantor" build --broker "$endpoint" //hello:shout 2>&1)"; then echo "FAIL: built without a worker: $out" >&2; exit 1; fi
echo "$out" | grep -q "no worker is registered" || { echo "FAIL: expected the no-worker error: $out" >&2; exit 1; }
echo "WORKERD BROKER BUILD OK"
