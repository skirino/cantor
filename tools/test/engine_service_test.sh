#!/usr/bin/env bash
# The resident engine as a service (docs/design/planning/resident-engine.md): status and stop, one owner per
# checkout, nothing for a client without the credential, a paused engine is not replaced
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
cleanup() { [ -z "$server" ] || kill_tree "$server" KILL; remove_tree "$work"; }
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
status && grep -q "^engine: instance [0-9a-f]\{16\}, no active sessions$" "$work/status.out" || fail "status" "$work/status.out"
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
run first build --resident //hello:shout
[ "$code" = 0 ] && grep -q "^built //hello:shout$" "$work/first.out" || fail "resident build" "$work/first.err"
run cached build --resident //hello:shout
run here build //hello:shout
[ "$code" = 0 ] && diff "$work/cached.out" "$work/here.out" >&2 || fail "a resident build differs from a build here"
run tested test --resident //t:pass
[ "$code" = 0 ] && grep -q "^\[passed\]  //t:pass" "$work/tested.out" || fail "resident test" "$work/tested.err"
run queried query deps --resident //hello:shout
run asked query deps //hello:shout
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
# an environment with credentials, or another environment, does not use this engine
code=0; CANTOR_BROKER_TOKEN=x "$cantor" build --resident //hello:shout >"$work/token.out" 2>&1 || code=$?
[ "$code" = 2 ] && grep -q "credentials" "$work/token.out" || fail "credentials were not refused: $code" "$work/token.out"
code=0; CANTOR_STORE="$work/other-store" "$cantor" build --resident //hello:shout >"$work/env.out" 2>&1 || code=$?
[ "$code" = 2 ] && grep -q "no engine of this checkout and environment" "$work/env.out" || fail "another environment: $code" "$work/env.out"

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

"$cantor" engine stop >"$work/stop.out" 2>&1 && grep -qx "engine: stopping" "$work/stop.out" || fail "stop" "$work/stop.out"
wait "$server" || fail "the engine failed" "$work/serve.out"
server=""
[ -z "$(ls -A "$dir")" ] || fail "records left after stop"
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
echo "ENGINE SERVICE OK"
