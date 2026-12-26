#!/usr/bin/env bash
# The resident engine as a service (docs/design/planning/resident-engine.md): status and stop, one owner per
# checkout, nothing for a client without the credential, and records of an engine that is gone are kept.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT/tools/lib/proc.sh"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
cantor="$DEV/bin/cantor"

work="$(cd "$(mktemp -d)" && pwd -P)"
export XDG_CACHE_HOME="$work/cache"
unset XDG_RUNTIME_DIR
server=""
cleanup() { [ -z "$server" ] || kill_tree "$server" KILL; rm -rf "$work"; }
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

# an engine that was killed: its records stay, and no other engine takes its place
start
kill_tree "$server" KILL; wait "$server" 2>/dev/null || true; server=""
if status; then fail "status of a dead engine succeeded" "$work/status.out"; fi
grep -q "does not answer" "$work/status.out" || fail "no explanation" "$work/status.out"
if "$cantor" engine serve >"$work/second.out" 2>&1; then fail "a dead engine's records were taken over"; fi
[ -f "$dir/ready" ] || fail "the records were removed"
echo "ENGINE SERVICE OK"
