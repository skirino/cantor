#!/usr/bin/env bash
# The resident engine as a service (docs/design/planning/resident-engine.md): status, stop, kill, start on
# demand, idle exit, one owner per checkout, nothing for a client without the credential, a paused engine is not replaced
# and a dead one is.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT/tools/lib/e2e_tree.sh"
source "$ROOT/tools/lib/proc.sh"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
cantor="$DEV/bin/cantor"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE

work="$(cd "$(mktemp -d)" && pwd -P)"
export XDG_CACHE_HOME="$work/cache"
unset XDG_RUNTIME_DIR
server=""
services=()
cleanup() {
  [ -z "$server" ] || kill_tree "$server" KILL
  for p in ${services[@]+"${services[@]}"}; do kill_tree "$p"; done
  # engines that were started on demand
  cd "$work/other" 2>/dev/null && "$cantor" engine kill >/dev/null 2>&1 || true
  cd "$work/repo" 2>/dev/null && "$cantor" engine kill >/dev/null 2>&1 || true
  remove_tree "$work"
}
trap cleanup EXIT
fail() { echo "FAIL: $1" >&2; [ $# -lt 2 ] || cat "$2" >&2; exit 1; }
mkdir -p "$work/repo" && echo "# repo" >"$work/repo/cantor.toml"
cd "$work/repo"

start() {
  : >"$work/serve.out"
  "$cantor" engine serve >"$work/serve.out" 2>&1 &
  server=$!
  for _ in $(seq 1 100); do grep -q "engine ready" "$work/serve.out" && return 0; sleep 0.1; done
  fail "the engine did not become ready" "$work/serve.out"
}
status() { "$cantor" engine status >"$work/status.out" 2>&1; }

status && grep -qx "engine: not running" "$work/status.out" || fail "status without an engine" "$work/status.out"
start
status && grep -q "^engine: instance [0-9a-f]\{16\}, pid [0-9]*, no active sessions$" "$work/status.out" || fail "status" "$work/status.out"
ps -o command= -p "$(sed -n 's/.*, pid \([0-9]*\),.*/\1/p' "$work/status.out")" | grep -q "engine serve" || fail "the pid is not the engine's" "$work/status.out"
dir="$(echo "$XDG_CACHE_HOME"/cantor/run/engines/*)"
[ "$(ls -ld "$dir" | cut -c1-10)" = "drwx------" ] || fail "the directory is not private"
for f in credential ready; do [ "$(ls -l "$dir/$f" | cut -c1-10)" = "-rw-------" ] || fail "$f is not private"; done
if "$cantor" engine serve >"$work/second.out" 2>&1; then fail "a second engine started"; fi

# build, test and query run by the engine give what they give here, with the same exit status
cp -R "$ROOT"/test/e2e/hello-basic/01-first-build/tree/hello "$ROOT"/test/e2e/hello-test/01-pass/tree/t .
add_shell_tools hello-basic .
run() { # run <name> <args...>: the exit status goes to $code, the streams to <name>.out and <name>.err
  local name="$1"; shift
  code=0; "$cantor" "$@" >"$work/$name.out" 2>"$work/$name.err" || code=$?
}
# the engine is the default; --no-resident and CANTOR_NO_RESIDENT=1 do without it
"$cantor" engine stop >/dev/null 2>&1 || fail "stop before the default route"
wait "$server" || fail "the engine failed before the default route" "$work/serve.out"
server=""
run without build --no-resident //hello:shout
[ "$code" = 0 ] && status && grep -qx "engine: not running" "$work/status.out" || fail "--no-resident started an engine: $code" "$work/without.err"
CANTOR_NO_RESIDENT=1 run variable build //hello:shout
[ "$code" = 0 ] && status && grep -qx "engine: not running" "$work/status.out" || fail "CANTOR_NO_RESIDENT started an engine: $code" "$work/variable.err"
run default build //hello:shout
[ "$code" = 0 ] && grep -q "^starting the resident engine$" "$work/default.err" || fail "no engine by default: $code" "$work/default.err"
# what configures a program that a build starts is part of the engine's key
DOCKER_HOST="unix://$work/none.sock" run docker build //hello:shout
[ "$code" = 0 ] && grep -q "^starting the resident engine$" "$work/docker.err" || fail "another DOCKER_HOST used the same engine" "$work/docker.err"
"$cantor" engine stop >/dev/null 2>&1 || fail "stop of the engines by default"
start
run first build --resident //hello:shout
[ "$code" = 0 ] && grep -q "^built //hello:shout$" "$work/first.out" || fail "resident build" "$work/first.err"
run cached build --resident //hello:shout
run here build --no-resident //hello:shout
[ "$code" = 0 ] && diff "$work/cached.out" "$work/here.out" >&2 || fail "a resident build differs from a build here"
run tested test --resident //t:pass
[ "$code" = 0 ] && grep -q "^\[passed\]  //t:pass" "$work/tested.out" || fail "resident test" "$work/tested.err"
# what a session says on standard error reaches the client
run shown build --resident --show-output //hello:shout
run shown-here build --no-resident --show-output //hello:shout
[ "$code" = 0 ] && grep -q "^--- output of //hello:shout ---$" "$work/shown.err" && diff "$work/shown.err" "$work/shown-here.err" >&2 \
  || fail "--show-output differs" "$work/shown.err"
run queried query deps --resident //hello:shout
run asked query deps --no-resident //hello:shout
diff "$work/queried.out" "$work/asked.out" >&2 || fail "a resident query differs"
run missing build --resident //hello:nothing
[ "$code" = 2 ] && grep -q "undefined target" "$work/missing.err" || fail "an undefined target: $code" "$work/missing.err"
# from a directory inside the repository
(cd hello && "$cantor" build --resident :shout >"$work/relative.out" 2>&1) || fail "a relative label" "$work/relative.out"
# two sessions at once, each with its own output
"$cantor" build --resident //hello:shout >"$work/one.out" 2>&1 & one=$!
"$cantor" test --resident //t:pass >"$work/two.out" 2>&1 & two=$!
wait "$one" || fail "the first of two sessions" "$work/one.out"
wait "$two" || fail "the second of two sessions" "$work/two.out"
grep -q "//t:" "$work/one.out" && fail "the sessions' outputs are mixed" "$work/one.out"
grep -q "//hello:" "$work/two.out" && fail "the sessions' outputs are mixed" "$work/two.out"
status && grep -q "no active sessions" "$work/status.out" || fail "a session stayed" "$work/status.out"
# another environment has an engine of its own, started on demand
CANTOR_STORE="$work/other-store" "$cantor" build --resident //hello:shout >"$work/env.out" 2>&1 || fail "another environment" "$work/env.out"
grep -q "^starting the resident engine$" "$work/env.out" || fail "no engine was started" "$work/env.out"
CANTOR_STORE="$work/other-store" "$cantor" build --resident //hello:shout >"$work/env2.out" 2>&1 || fail "its second build" "$work/env2.out"
grep -q "starting the resident engine" "$work/env2.out" && fail "the engine was not reused" "$work/env2.out"
# an interrupt at a terminal reaches its process group: a started engine is in another one, and holds
# none of the client's streams
status
own="$(ps -o pgid= -p "$$" | tr -d ' ')"
started="$(sed -n 's/.*, pid \([0-9]*\),.*/\1/p' "$work/status.out")"
others=0
for p in $started; do
  [ "$(ps -o pgid= -p "$p" | tr -d ' ')" = "$own" ] || others=$((others + 1))
done
[ "$others" -ge 1 ] || fail "the started engine shares the process group" "$work/status.out"
CANTOR_STORE="$work/piped-store" timeout 60 "$cantor" build --resident //hello:shout 2>&1 | timeout 60 cat >"$work/piped.out" || fail "a piped command that starts an engine" "$work/piped.out"
grep -q "^built //hello:shout$" "$work/piped.out" || fail "its output" "$work/piped.out"
status && [ "$(grep -c "^engine: instance" "$work/status.out")" = 3 ] || fail "status of every engine" "$work/status.out"

# a peer without the credential: garbage, then an over-long frame; the engine stays and keeps its secret
port="$(cut -d' ' -f2 "$dir/ready")"
reply="$( (exec 3<>"/dev/tcp/127.0.0.1/$port"; printf '\0\0\0\0\0\0\0\5hello' >&3; timeout 5 cat <&3) | wc -c)"
[ "$reply" -eq 0 ] || fail "the engine answered a client that proved nothing"
(exec 3<>"/dev/tcp/127.0.0.1/$port"; printf '\177\377\377\377\377\377\377\377' >&3; timeout 5 cat <&3 >/dev/null) || true
cp "$dir/credential" "$work/credential"
printf '%064d' 0 >"$dir/credential"
if status; then fail "a wrong credential was accepted" "$work/status.out"; fi
cp "$work/credential" "$dir/credential"
status || fail "status after the refused clients" "$work/status.out"

"$cantor" engine stop >"$work/stop.out" 2>&1 && [ "$(grep -cx "engine: stopping" "$work/stop.out")" = 3 ] || fail "stop" "$work/stop.out"
wait "$server" || fail "the engine failed" "$work/serve.out"
server=""
[ -z "$(ls -A "$dir")" ] || fail "records left after stop"
# stop has finished: the next command starts an engine at once
run again build --resident //hello:shout
[ "$code" = 0 ] && grep -q "^starting the resident engine$" "$work/again.err" || fail "a command right after stop: $code" "$work/again.err"
"$cantor" engine stop >/dev/null 2>&1 || fail "stop of that engine"
status && grep -qx "engine: not running" "$work/status.out" || fail "status after stop" "$work/status.out"

# a paused engine still owns its records: it does not answer, and no other engine takes its place
start
kill_tree "$server" STOP
if status; then fail "status of a paused engine succeeded" "$work/status.out"; fi
grep -q "does not answer" "$work/status.out" || fail "no explanation" "$work/status.out"
if "$cantor" engine serve >"$work/second.out" 2>&1; then fail "a paused engine was replaced"; fi
kill_tree "$server" CONT
status || fail "status after the engine resumed" "$work/status.out"

# a killed engine: nothing listens on its port, so it is not running and another one takes its place
kill_tree "$server" KILL; wait "$server" 2>/dev/null || true; server=""
status && grep -qx "engine: not running" "$work/status.out" || fail "status of a dead engine" "$work/status.out"
[ -f "$dir/ready" ] || fail "status removed the records"
start
status && grep -q "^engine: instance" "$work/status.out" || fail "status of the replacement" "$work/status.out"
"$cantor" engine stop >/dev/null 2>&1 || fail "stop of the replacement"
wait "$server" || fail "the replacement failed" "$work/serve.out"
server=""

# the same while something else accepts on the port, as a process that the dead engine started can do with
# the socket it inherited
start
port="$(awk '{print $2}' "$dir/ready")"
kill_tree "$server" KILL; wait "$server" 2>/dev/null || true; server=""
python3 -c 'import socket, sys, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(); print("held", flush=True); time.sleep(600)' "$port" >"$work/holder.log" 2>&1 &
holder=$!
services+=($holder)
for _ in $(seq 1 50); do grep -q held "$work/holder.log" 2>/dev/null && break; sleep 0.1; done
grep -q held "$work/holder.log" || fail "the port was not taken" "$work/holder.log"
status && grep -qx "engine: not running" "$work/status.out" || fail "status of a dead engine whose port is open" "$work/status.out"
start
status && grep -q "^engine: instance" "$work/status.out" || fail "status of its replacement" "$work/status.out"
"$cantor" engine stop >/dev/null 2>&1 || fail "stop of its replacement"
wait "$server" || fail "its replacement failed" "$work/serve.out"
server=""
kill "$holder"

# an action that lasts, for stop and kill during a session
mkdir -p slow
cat >slow/BUILD.u <<'BUILD'
use lib.base
use cantor.dsl

targets : cantor.Configuration -> [cantor.TargetSpec]
targets =
  wait = target here "wait" (sh rootTools "sleep $(cat slow/seconds) && echo done > slow/out" |> reads (src here "seconds") |> out "out")
  targetsOf [wait]
BUILD
busy() { for _ in $(seq 1 200); do status; grep -q "active sessions: 1" "$work/status.out" && return 0; sleep 0.1; done; fail "no session started" "$work/status.out"; }
gone() { for _ in $(seq 1 100); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done; return 1; }
pid_of() { sed -n 's/^engine: instance [0-9a-f]*, pid \([0-9]*\),.*/\1/p' "$work/status.out"; }

# the resident route checks what a build read, too: an edit while it runs fails it
# (a duration of this run only: pgrep also sees what other test runs on the machine started)
seconds="4.$$"
echo "$seconds" >slow/seconds
"$cantor" build --resident //slow:wait >"$work/edited.out" 2>&1 & one=$!
for _ in $(seq 1 200); do pgrep -f "sleep $seconds\$" >/dev/null && break; sleep 0.1; done
pgrep -f "sleep $seconds\$" >/dev/null || fail "the action did not start" "$work/edited.out"
echo "-- edited" >>slow/BUILD.u
if wait "$one"; then fail "a build of edited sources succeeded" "$work/edited.out"; fi
grep -q "slow/BUILD.u changed during the build" "$work/edited.out" || fail "the edit is not named" "$work/edited.out"

# two checkouts have an engine each: both build at once, and stopping one leaves the other
mkdir -p "$work/other"
cp -R "$work/repo/cantor.toml" "$work/repo/hello" "$work/other/"
(cd "$work/other" && add_shell_tools hello-basic .)
"$cantor" build --resident //hello:shout >"$work/one.out" 2>&1 & one=$!
(cd "$work/other" && "$cantor" build --resident //hello:shout >"$work/two.out" 2>&1) || fail "the build of the second checkout" "$work/two.out"
wait "$one" || fail "the build of the first checkout" "$work/one.out"
status; first="$(pid_of)"
(cd "$work/other" && "$cantor" engine status >"$work/status.out" 2>&1); second="$(pid_of)"
[ -n "$first" ] && [ -n "$second" ] && [ "$first" != "$second" ] || fail "expected two engines: '$first' '$second'" "$work/status.out"
(cd "$work/other" && "$cantor" engine stop >"$work/stop.out" 2>&1) || fail "stop of the second checkout's engine" "$work/stop.out"
gone "$second" || fail "the stopped engine stayed"
kill -0 "$first" 2>/dev/null || fail "the other checkout's engine ended"

# stop lets the running session end, refuses new ones, and then the engine exits
echo 4 >slow/seconds
"$cantor" build --resident //slow:wait >"$work/drain.out" 2>&1 & one=$!
busy
engine="$(pid_of)"
code=0; "$cantor" engine stop >"$work/stop.out" 2>&1 || code=$?
[ "$code" = 1 ] && grep -q "^engine: draining: active sessions: 1" "$work/stop.out" || fail "stop during a session: $code" "$work/stop.out"
code=0; "$cantor" build --resident //hello:shout >"$work/refused.out" 2>&1 || code=$?
[ "$code" = 2 ] && grep -q "the engine is stopping" "$work/refused.out" || fail "a session while draining: $code" "$work/refused.out"
wait "$one" || fail "the session of a draining engine" "$work/drain.out"
gone "$engine" || fail "the drained engine stayed"

# kill ends the session and what it runs
echo 60.125 >slow/seconds
"$cantor" build --resident //slow:wait >"$work/killed.out" 2>&1 & one=$!
busy
engine="$(pid_of)"
for _ in $(seq 1 200); do pgrep -f "sleep 60.125" >/dev/null && break; sleep 0.1; done
pgrep -f "sleep 60.125" >/dev/null || fail "the action did not start" "$work/killed.out"
"$cantor" engine kill >"$work/kill.out" 2>&1 && grep -qx "engine: killed" "$work/kill.out" || fail "kill" "$work/kill.out"
if wait "$one"; then fail "the session of a killed engine succeeded" "$work/killed.out"; fi
grep -q "engine was lost" "$work/killed.out" || fail "no explanation" "$work/killed.out"
gone "$engine" || fail "the killed engine stayed"
for _ in $(seq 1 100); do pgrep -f "sleep 60.125" >/dev/null || break; sleep 0.1; done
if pgrep -f "sleep 60.125" >/dev/null; then pkill -f "sleep 60.125"; fail "the action outlived the engine"; fi

# a client that is interrupted or killed: its session is cancelled, the engine and other sessions go on
running() { pgrep -f "sleep $1" >/dev/null; }
started_action() { for _ in $(seq 1 200); do running "$1" && return 0; sleep 0.1; done; fail "the action did not start" "$work/cancelled.out"; }
ended_action() { for _ in $(seq 1 200); do running "$1" || return 0; sleep 0.1; done; pkill -f "sleep $1"; fail "$2" "$work/cancelled.out"; }
idle() { for _ in $(seq 1 200); do status; grep -q "no active sessions" "$work/status.out" && return 0; sleep 0.1; done; fail "a cancelled session stayed" "$work/status.out"; }
interrupt() { # interrupt <signal> <seconds of the action> <build arguments...>
  local signal="$1" seconds="$2" client code=0; shift 2
  echo "$seconds" >slow/seconds
  rm -rf cantor-out/slow
  "$cantor" build --resident "$@" //slow:wait >"$work/cancelled.out" 2>&1 & client=$!
  started_action "$seconds"
  kill "-$signal" "$(pgrep -P "$client")"
  wait "$client" || code=$?
  [ "$code" = 4 ] || fail "exit status of an interrupted client: $code" "$work/cancelled.out"
  ended_action "$seconds" "the action outlived its client"
  idle
  [ ! -e cantor-out/slow ] || fail "outputs of a cancelled session were written"
}
echo 61.25 >slow/seconds
"$cantor" build --resident //hello:shout >/dev/null 2>&1 || fail "a build before interruptions"
status; engine="$(pid_of)"
interrupt TERM 61.25
interrupt KILL 61.375
# Ctrl-C at a terminal signals the whole process group, the launcher included
echo 61.5 >slow/seconds
set -m; "$cantor" build --resident //slow:wait >"$work/cancelled.out" 2>&1 & client=$!; set +m
started_action 61.5
kill -INT -- "-$client"
code=0; wait "$client" || code=$?
[ "$code" = 4 ] || fail "exit status after Ctrl-C: $code" "$work/cancelled.out"
ended_action 61.5 "the action outlived Ctrl-C"
idle
# the others are not touched
echo 3.5 >slow/seconds
"$cantor" build --resident //slow:wait >"$work/other.out" 2>&1 & other=$!
started_action 3.5
"$cantor" test --resident //t:pass >"$work/quick.out" 2>&1 & client=$!
kill -TERM "$(pgrep -P "$client")" 2>/dev/null || true
wait "$client" 2>/dev/null || true
wait "$other" || fail "a session beside a cancelled one" "$work/other.out"
status; [ "$(pid_of)" = "$engine" ] || fail "the engine was replaced" "$work/status.out"
"$cantor" engine stop >/dev/null 2>&1 || fail "stop after the interruptions"

# an engine without sessions stops by itself
CANTOR_ENGINE_IDLE_SECONDS=2 "$cantor" build --resident //hello:shout >"$work/idle.out" 2>&1 || fail "a build before idling" "$work/idle.out"
status; engine="$(pid_of)"
[ -n "$engine" ] || fail "no idle engine" "$work/status.out"
gone "$engine" || fail "the idle engine stayed"
status && grep -qx "engine: not running" "$work/status.out" || fail "status after idling" "$work/status.out"
# an external broker and a remote store, both with credentials: the engine of that environment has them,
# no file of it does, and other credentials mean another engine
case "$(uname -sm)" in "Darwin arm64") platform=macos-arm64 ;; "Linux aarch64") platform=linux-arm64 ;; *) platform=linux-x86_64 ;; esac
python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIAENGINETEST engine-s3-secret >"$work/s3.log" 2>&1 &
services+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
store_port="$(awk '/listening/ {print $2}' "$work/s3.log")"
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
( sleep 3600 | CANTOR_BROKER_CLIENT_TOKENS=engine-client-token CANTOR_BROKER_WORKER_TOKENS=engine-pool-token "$DEV/bin/cantor-broker" 127.0.0.1 "$port" 3 >"$work/broker.out" 2>&1 ) &
services+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/broker.out" 2>/dev/null && break; sleep 0.1; done
export CANTOR_REMOTE_STORE="http://127.0.0.1:$store_port/cantor"
export CANTOR_S3_ACCESS_KEY=AKIAENGINETEST CANTOR_S3_SECRET_KEY=engine-s3-secret
mkdir -p "$work/worker-store"
CANTOR_WORKER_TOKEN=engine-pool-token "$DEV/bin/cantor-worker" "$work/worker-store" "127.0.0.1:$port" "$platform" >"$work/worker.out" 2>&1 &
services+=($!)
printf 'with credentials\n' >hello/input.txt
remote() { CANTOR_STORE="$work/client-store" CANTOR_BROKER_TOKEN="$1" "$cantor" build --resident --broker "127.0.0.1:$port" //hello:shout >"$work/remote.out" 2>&1; }
remote engine-client-token || { cat "$work/worker.out" >&2; fail "a resident build with credentials" "$work/remote.out"; }
grep -q "^\[ran\]     //hello:greeting" "$work/remote.out" || fail "nothing ran through the broker" "$work/remote.out"
grep -q "WITH CREDENTIALS" cantor-out/hello/shout/shout.txt || fail "wrong output through the broker" "$work/remote.out"
remote engine-client-token || fail "its second build" "$work/remote.out"
grep -q "starting the resident engine" "$work/remote.out" && fail "the engine was not reused" "$work/remote.out"
# a warning of the remote store reaches the client: an Action result that the bucket refuses
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-deny/action-cache/" >/dev/null
printf 'refused result\n' >hello/input.txt
remote engine-client-token || fail "a build whose result is refused" "$work/remote.out"
grep -q "^warning: the Action result was not written to the remote cache: .*answered 403" "$work/remote.out" \
  || fail "no warning of the remote store" "$work/remote.out"
curl -fsS -X POST "$CANTOR_REMOTE_STORE/__test-deny/off" >/dev/null
printf 'with credentials\n' >hello/input.txt
remote engine-client-token || fail "the build after it" "$work/remote.out"
code=0; remote other-token || code=$?
[ "$code" = 2 ] && grep -q "^starting the resident engine$" "$work/remote.out" && grep -q "unauthorized" "$work/remote.out" \
  || fail "other credentials: $code" "$work/remote.out"
# an interrupted client of an external broker: the broker is told, and the worker stops the command
export CANTOR_BROKER_TOKEN=engine-client-token CANTOR_STORE="$work/client-store"
interrupt TERM 62.25 --broker "127.0.0.1:$port"
echo 1.125 >slow/seconds
"$cantor" build --resident --broker "127.0.0.1:$port" //slow:wait >"$work/cancelled.out" 2>&1 || fail "the worker after a cancelled job" "$work/cancelled.out"
unset CANTOR_BROKER_TOKEN CANTOR_STORE
if grep -r -e engine-client-token -e engine-s3-secret -e AKIAENGINETEST -e other-token "$XDG_CACHE_HOME/cantor/run" >&2; then
  fail "a credential was written to a file of the engine"
fi
"$cantor" engine stop >"$work/stop.out" 2>&1 || fail "stop of the engines with credentials" "$work/stop.out"
echo "ENGINE SERVICE OK"
