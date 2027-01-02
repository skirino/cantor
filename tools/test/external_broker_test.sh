#!/usr/bin/env bash
# A build through a broker and a worker that were started separately (--broker): it works, it needs
# the worker, an unreachable broker is an error and does not fall back to a local pool.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/e2e_tree.sh"
source "$ROOT/tools/lib/proc.sh"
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
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"

# the broker (waits 3 seconds for a worker) and one worker, both separate processes
( sleep 3600 | "$DEV/bin/cantor-broker" 127.0.0.1 "$port" 3 >"$work/broker.out" 2>&1 ) &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/broker.out" 2>/dev/null && break; sleep 0.1; done
"$DEV/bin/cantor-worker" "$store" "127.0.0.1:$port" "$platform" >"$work/worker.out" 2>&1 &
worker=$!; pids+=($worker)
sleep 1

cd "$work"
out="$("$DEV/bin/cantor" build --broker "127.0.0.1:$port" //hello:shout 2>&1)" || { echo "FAIL: build through the external broker: $out" >&2; exit 1; }
echo "$out" | grep -q "\[ran\]     //hello:greeting" || { echo "FAIL: nothing ran: $out" >&2; exit 1; }
grep -q "HELLO" cantor-out/hello/shout/shout.txt || { echo "FAIL: wrong output" >&2; exit 1; }

# an open broker can be observed
"$DEV/bin/cantor-broker" observe 127.0.0.1 "$port" \
  | python3 -I -c 'import json,sys; o=json.load(sys.stdin); assert o["totals"]["completed"] >= 2 and o["pools"][0]["slots"]["registered"] == 1, o' \
  || { echo "FAIL: observation of the external broker" >&2; exit 1; }

# sub-Actions with the only worker and one job: the slot of the waiting Action is lent to them
cp -R "$ROOT/test/e2e/hello-sub-actions/01-first/tree/app" "$work/"
out="$("$DEV/bin/cantor" build --broker "127.0.0.1:$port" -j 1 //app:proof 2>&1)" || { echo "FAIL: sub-Actions through the external broker: $out" >&2; exit 1; }
echo "$out" | grep -q "4 ran, 0 cached" || { echo "FAIL: the sub-Actions did not run: $out" >&2; exit 1; }
cmp -s cantor-out/app/proof/result.txt "$ROOT/test/e2e/hello-sub-actions/01-first/expect.files/cantor-out/app/proof/result.txt" \
  || { echo "FAIL: wrong output with sub-Actions: $(cat cantor-out/app/proof/result.txt)" >&2; exit 1; }

# without the worker, a build that has something to run waits and then fails: it did not run locally
kill "$worker"; sleep 1
printf 'changed\n' > hello/input.txt
if out="$("$DEV/bin/cantor" build --broker "127.0.0.1:$port" //hello:shout 2>&1)"; then echo "FAIL: built without a worker: $out" >&2; exit 1; fi
echo "$out" | grep -q "no worker is registered" || { echo "FAIL: expected the no-worker error: $out" >&2; exit 1; }

# the build's own waiting time replaces the broker's (3 seconds), from the option or a settings file
if out="$("$DEV/bin/cantor" build --broker "127.0.0.1:$port" --worker-wait 1 //hello:shout 2>&1)"; then echo "FAIL: built without a worker: $out" >&2; exit 1; fi
echo "$out" | grep -q "(waited 1s)" || { echo "FAIL: --worker-wait did not reach the broker: $out" >&2; exit 1; }
printf 'worker-wait = "2"\n' >cantor.user.toml
if out="$("$DEV/bin/cantor" build --broker "127.0.0.1:$port" //hello:shout 2>&1)"; then echo "FAIL: built without a worker: $out" >&2; exit 1; fi
echo "$out" | grep -q "(waited 2s)" || { echo "FAIL: the worker-wait setting did not reach the broker: $out" >&2; exit 1; }
rm cantor.user.toml
# an unreachable broker is an error
if out="$("$DEV/bin/cantor" build --broker 127.0.0.1:1 //hello:shout 2>&1)"; then echo "FAIL: built without a broker" >&2; exit 1; fi
echo "$out" | grep -q "cannot connect to the broker 127.0.0.1:1" || { echo "FAIL: expected the connection error: $out" >&2; exit 1; }
# so is a malformed endpoint
if out="$("$DEV/bin/cantor" build --broker nonsense //hello:shout 2>&1)"; then echo "FAIL" >&2; exit 1; fi
echo "$out" | grep -q "host:port" || { echo "FAIL: expected the endpoint error: $out" >&2; exit 1; }
# a broker that is replaced while a build waits for it: the build reconnects and finishes, and a worker that
# was already connected serves the next broker too
port3="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
start_replaceable() {
  ( sleep 3600 | "$DEV/bin/cantor-broker" 127.0.0.1 "$port3" 60 100 1 >"$work/broker3.out" 2>&1 ) &
  broker3=$!; pids+=($broker3)
  for _ in $(seq 1 600); do grep -q listening "$work/broker3.out" 2>/dev/null && break; sleep 0.1; done
}
start_replaceable
printf 'replaced\n' > hello/input.txt
"$DEV/bin/cantor" build --broker "127.0.0.1:$port3" //hello:shout >"$work/replaced.out" 2>&1 &
build=$!; pids+=($build)
for _ in $(seq 1 600); do grep -q "\[waiting\]" "$work/replaced.out" 2>/dev/null && break; sleep 0.1; done
kill_tree "$broker3"; sleep 1
start_replaceable
"$DEV/bin/cantor-worker" "$store" "127.0.0.1:$port3" "$platform" >"$work/worker4.out" 2>&1 &
pids+=($!)
wait "$build" || { echo "FAIL: build across a broker replacement: $(cat "$work/replaced.out")" >&2; exit 1; }
grep -q "\[broker\] reconnected" "$work/replaced.out" || { echo "FAIL: did not reconnect: $(cat "$work/replaced.out")" >&2; exit 1; }
grep -q "REPLACED" cantor-out/hello/shout/shout.txt || { echo "FAIL: wrong output after the replacement" >&2; exit 1; }
kill_tree "$broker3"; sleep 1
start_replaceable
printf 'again\n' > hello/input.txt
out="$("$DEV/bin/cantor" build --broker "127.0.0.1:$port3" //hello:shout 2>&1)" || { echo "FAIL: the worker did not come back: $out $(cat "$work/worker4.out")" >&2; exit 1; }
grep -q "AGAIN" cantor-out/hello/shout/shout.txt || { echo "FAIL: wrong output from the returned worker" >&2; exit 1; }
# a broker with tokens: a build needs the client token, the worker needs the worker token
printf 'secret\n' > hello/input.txt
port2="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
( sleep 3600 | CANTOR_BROKER_CLIENT_TOKENS=ci-token CANTOR_BROKER_WORKER_TOKENS=pool-token "$DEV/bin/cantor-broker" 127.0.0.1 "$port2" 3 >"$work/broker2.out" 2>&1 ) &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/broker2.out" 2>/dev/null && break; sleep 0.1; done
if out="$("$DEV/bin/cantor" build --broker "127.0.0.1:$port2" //hello:shout 2>&1)"; then echo "FAIL: built without a token" >&2; exit 1; fi
echo "$out" | grep -q "the broker rejected this client: unauthorized" || { echo "FAIL: expected the unauthorized error: $out" >&2; exit 1; }
if out="$(CANTOR_BROKER_TOKEN=pool-token "$DEV/bin/cantor" build --broker "127.0.0.1:$port2" //hello:shout 2>&1)"; then echo "FAIL: a worker token was taken for a client token" >&2; exit 1; fi
CANTOR_WORKER_TOKEN=wrong "$DEV/bin/cantor-worker" "$store" "127.0.0.1:$port2" "$platform" >"$work/worker2.out" 2>&1 || true
grep -q "the broker rejected this worker: unauthorized" "$work/worker2.out" || { echo "FAIL: expected the worker to be rejected: $(cat "$work/worker2.out")" >&2; exit 1; }
CANTOR_WORKER_TOKEN=pool-token "$DEV/bin/cantor-worker" "$store" "127.0.0.1:$port2" "$platform" >"$work/worker3.out" 2>&1 &
pids+=($!)
sleep 1
out="$(CANTOR_BROKER_TOKEN=ci-token "$DEV/bin/cantor" build --broker "127.0.0.1:$port2" //hello:shout 2>&1)" || { echo "FAIL: build with the tokens: $out" >&2; cat "$work/worker3.out" >&2; exit 1; }
echo "$out" | grep -q "\[ran\]     //hello:greeting" || { echo "FAIL: nothing ran with the tokens: $out" >&2; exit 1; }
# a build for another platform than this machine's: the settings name the base environment of its workers
case "$platform" in linux-x86_64) other=macos-arm64 ;; *) other=linux-x86_64 ;; esac
cp cantor.toml cantor.toml.orig 2>/dev/null || : >cantor.toml.orig
if out="$(CANTOR_BROKER_TOKEN=ci-token "$DEV/bin/cantor" build --broker "127.0.0.1:$port2" --platform "$other" //hello:shout 2>&1)"; then echo "FAIL: built for $other without its base environment: $out" >&2; exit 1; fi
echo "$out" | grep -q "needs the base environment of its workers" || { echo "FAIL: expected the base environment error: $out" >&2; exit 1; }
# the stand-in worker runs on this machine, so it cannot run the bundle of the other platform: these two
# targets use host commands that both platforms have
cat >hello/BUILD.u <<'EOT'
use lib.base
use cantor.dsl

greeting =
  target here "greeting" (cmd ["/bin/cp", "hello/input.txt", "hello/greeting.txt"] |> reads (src here "input.txt") |> out "greeting.txt" |> requires "host-commands")

shout =
  target here "shout"
    (cmd ["/bin/sh", "-c", "/usr/bin/tr a-z A-Z < hello/greeting.txt > hello/shout.txt"]
      |> needs greeting "greeting.txt" |> out "shout.txt" |> requires "host-commands")

targets = targetsOf [greeting, shout]
EOT
CANTOR_BASE_ENVIRONMENT=test-base CANTOR_WORKER_TOKEN=pool-token "$DEV/bin/cantor-worker" "$store" "127.0.0.1:$port2" "$other" >"$work/worker5.out" 2>&1 &
pids+=($!)
printf '[base-environments]\n%s = "test-base"\n' "$other" >cantor.user.toml
printf 'another platform\n' >hello/input.txt
out="$(CANTOR_BROKER_TOKEN=ci-token "$DEV/bin/cantor" build --broker "127.0.0.1:$port2" --platform "$other" //hello:shout 2>&1)" || { echo "FAIL: build for $other: $out" >&2; cat "$work/worker5.out" >&2; exit 1; }
echo "$out" | grep -q "\[ran\]     //hello:greeting" || { echo "FAIL: nothing ran for $other: $out" >&2; exit 1; }
grep -q "ANOTHER PLATFORM" cantor-out/hello/shout/shout.txt || { echo "FAIL: wrong output for $other" >&2; exit 1; }
grep -q "cantor-worker: platform $other+test-base" "$work/worker5.out" || { echo "FAIL: the worker did not print its platform id" >&2; exit 1; }
printf '[base-environments]\n%s = "another-base"\n' "$other" >cantor.user.toml
if out="$(CANTOR_BROKER_TOKEN=ci-token "$DEV/bin/cantor" build --broker "127.0.0.1:$port2" --platform "$other" //hello:shout 2>&1)"; then echo "FAIL: a worker of another base environment was used: $out" >&2; exit 1; fi
echo "$out" | grep -q "no worker is registered for platform $other+another-base" || { echo "FAIL: expected the no-worker error: $out" >&2; exit 1; }
rm cantor.user.toml
echo "EXTERNAL BROKER OK"
