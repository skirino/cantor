#!/usr/bin/env bash
# A build through a broker and a worker that were started separately (--broker): it works, it needs
# the worker, an unreachable broker is an error and does not fall back to a local pool.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$ROOT/scripts/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/src"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
case "$(uname -sm)" in "Darwin arm64") platform=macos-arm64 ;; "Linux aarch64") platform=linux-arm64 ;; *) platform=linux-x86_64 ;; esac

work="$(mktemp -d)"
pids=()
cleanup() { for p in ${pids[@]+"${pids[@]}"}; do kill "$p" 2>/dev/null || true; done; rm -rf "$work"; }
trap cleanup EXIT
cp -R "$ROOT/e2e/hello-basic/01-first-build/tree/." "$work/"
store="$work/.cantor/store"; mkdir -p "$store"
export CANTOR_STORE="$store"
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"

# the broker (waits 3 seconds for a worker) and one worker, both separate processes
sleep 3600 | "$DEV/bin/cantor-broker" 127.0.0.1 "$port" 3 >"$work/broker.out" 2>&1 &
pids+=($!)
for _ in $(seq 1 50); do grep -q listening "$work/broker.out" 2>/dev/null && break; sleep 0.1; done
"$DEV/bin/cantor-worker" "$store" "127.0.0.1:$port" "$platform" >"$work/worker.out" 2>&1 &
worker=$!; pids+=($worker)
sleep 1

cd "$work"
out="$("$DEV/bin/cantor" build --broker "127.0.0.1:$port" //hello:shout 2>&1)" || { echo "FAIL: build through the external broker: $out" >&2; exit 1; }
echo "$out" | grep -q "\[ran\]     //hello:greeting" || { echo "FAIL: nothing ran: $out" >&2; exit 1; }
grep -q "HELLO" cantor-out/hello/shout/shout.txt || { echo "FAIL: wrong output" >&2; exit 1; }

# without the worker, a build that has something to run waits and then fails: it did not run locally
kill "$worker"; sleep 1
printf 'changed\n' > hello/input.txt
if out="$("$DEV/bin/cantor" build --broker "127.0.0.1:$port" //hello:shout 2>&1)"; then echo "FAIL: built without a worker: $out" >&2; exit 1; fi
echo "$out" | grep -q "no worker is registered" || { echo "FAIL: expected the no-worker error: $out" >&2; exit 1; }

# an unreachable broker is an error
if out="$("$DEV/bin/cantor" build --broker 127.0.0.1:1 //hello:shout 2>&1)"; then echo "FAIL: built without a broker" >&2; exit 1; fi
echo "$out" | grep -q "cannot connect to the broker 127.0.0.1:1" || { echo "FAIL: expected the connection error: $out" >&2; exit 1; }
# so is a malformed endpoint
if out="$("$DEV/bin/cantor" build --broker nonsense //hello:shout 2>&1)"; then echo "FAIL" >&2; exit 1; fi
echo "$out" | grep -q "host:port" || { echo "FAIL: expected the endpoint error: $out" >&2; exit 1; }
echo "EXTERNAL BROKER OK"
