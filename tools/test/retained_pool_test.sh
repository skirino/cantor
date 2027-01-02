#!/usr/bin/env bash
# The local pools that the resident engine keeps between builds (docs/design/planning/resident-engine.md):
# reused, repaired, retired, and not used where a build needs a pool of its own. Grants of the broker are
# unit tests (cantor.tests.brokerGrants).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT/tools/lib/proc.sh"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE
unset CANTOR_NO_RESIDENT CANTOR_REMOTE_STORE CANTOR_REMOTE_CONTROL_STORE CANTOR_BROKER
export CANTOR_ENGINE_IDLE_SECONDS=120
CANTOR="$DEV/bin/cantor"

work="$(mktemp -d)"
export CANTOR_STORE="$work/store"
marker="27.$$"
cleanup() {
  (cd "$work/repo" 2>/dev/null && "$CANTOR" engine kill >/dev/null 2>&1) || true
  pkill -f "sleep $marker" 2>/dev/null || true
  remove_tree "$work"
}
trap cleanup EXIT
mkdir -p "$work/repo/p"
cd "$work/repo"
echo "# retained pool test" > cantor.toml
cat > p/BUILD.u <<'XEOF'
use lib.base
use cantor Label.Label ActionSpec.command TargetSpec.ofAction
use cantor.ActionSpec requiring
use cantor.ArtifactRef

run : Text -> [Text] -> [cantor.ArtifactRef] -> cantor.TargetSpec
run name argv inputs =
  ofAction
    (Label ("//p:" ++ name))
    []
    (requiring ["host-commands"] (command argv inputs [] [] cantor.platform false 120))
    []
    None

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ =
  [ run "quick" ["/usr/bin/true"] [SourceRef "p/input"]
  , run "other" ["/usr/bin/true", "other"] [SourceRef "p/input"]
  , run "slow" ["/bin/sleep", "@MARKER@"] [SourceRef "p/input"]
  , ofAction
      (Label "//p:copy")
      []
      (requiring ["host-commands"] (command ["/bin/cp", "p/input", "p/copied"] [SourceRef "p/input"] [cantor.OutputDecl.OutputDecl "copied" cantor.ArtifactForm.RegularFile] [] cantor.platform false 120))
      ["copied"]
      None
  ]
XEOF
sed -i "s/@MARKER@/$marker/" p/BUILD.u

n=0
step=""
fail() { echo "FAIL: $step: $1" >&2; cat "$work/out" >&2 2>/dev/null; "$CANTOR" engine status >&2 || true; exit 1; }
# a build that has to run its Actions
build() {
  n=$((n + 1)); echo "$n" > p/input
  "$CANTOR" build "$@" >"$work/out" 2>&1 || fail "cantor build $* failed"
}
status() { "$CANTOR" engine status 2>&1; }
engine_pid() { status | sed -n 's/^engine: instance [0-9a-f]*, pid \([0-9]*\),.*/\1/p' | head -1; }
brokers() { pgrep -P "$(engine_pid)" -f cantor-broker | sort | tr '\n' ' ' || true; }
workers() { pgrep -P "$(engine_pid)" -f cantor-worker | sort | tr '\n' ' ' || true; }
count() { wc -w <<<"$1" | tr -d ' '; }
gone() { # pid... : all have ended within 20 s
  for _ in $(seq 1 200); do
    local alive=0
    for p in "$@"; do if kill -0 "$p" 2>/dev/null; then alive=1; fi; done
    [ "$alive" = 0 ] && return 0
    sleep 0.1
  done
  return 1
}

step="reuse"
build -j 3 //p:quick
b="$(brokers)"; w="$(workers)"
[ "$(count "$b")" = 1 ] && [ "$(count "$w")" = 3 ] || fail "expected one broker and three workers, got '$b' '$w'"
status | grep -q "local pools: 1 (3 workers, 0 builds)" || fail "status does not show the pool"
build -j 3 //p:quick //p:other
build -j 1 //p:quick
[ "$(brokers)" = "$b" ] && [ "$(workers)" = "$w" ] || fail "the pool was not reused"
build -j 4 //p:quick
[ "$(brokers)" = "$b" ] && [ "$(count "$(workers)")" = 4 ] || fail "the pool did not grow to -j 4"

step="a worker that ended is replaced"
w="$(workers)"; kill -9 ${w%% *}; gone ${w%% *} || fail "the worker did not end"
build -j 4 //p:quick
[ "$(brokers)" = "$b" ] && [ "$(count "$(workers)")" = 4 ] || fail "workers: '$(workers)'"

step="a broker that ended: a new pool"
w="$(workers)"; kill -9 $b; gone $b $w || fail "the workers of the lost broker stayed"
build -j 3 //p:quick
[ "$(count "$(brokers)")" = 1 ] && [ "$(brokers)" != "$b" ] || fail "no new broker"

# as an install replaces it: another file (macOS kills what is started from a file that was changed while it ran)
replace_worker() {
  cp -p "$DEV/bin/cantor-worker" "$work/worker.copy"
  touch "$work/worker.copy"
  mv "$work/worker.copy" "$DEV/bin/cantor-worker"
}

step="a replaced executable: a new pool"
b="$(brokers)"
sleep 1; replace_worker
build -j 3 //p:quick
[ "$(brokers)" != "$b" ] && gone $b || fail "the pool of the old executable stayed"

step="a pool in use whose executable was replaced is set aside, not stopped"
b="$(brokers)"
echo aside > p/input
"$CANTOR" build -j 3 //p:slow >"$work/slow.out" 2>&1 & client=$!
for _ in $(seq 1 300); do pgrep -f "sleep $marker" >/dev/null && break; sleep 0.1; done
pgrep -f "sleep $marker" >/dev/null || fail "the Action did not start"
sleep 1; replace_worker
"$CANTOR" build -j 3 //p:quick >"$work/out" 2>&1 || fail "the build beside it failed"
[ "$(count "$(brokers)")" = 2 ] || fail "expected the old and a new broker: '$(brokers)'"
pgrep -f "sleep $marker" >/dev/null || fail "the running Action was stopped"
pkill -f "sleep $marker"
wait "$client" || true
for _ in $(seq 1 200); do [ "$(count "$(brokers)")" = 1 ] && break; sleep 0.1; done
[ "$(count "$(brokers)")" = 1 ] && [ "$(brokers)" != "$b" ] || fail "the old pool stayed: '$(brokers)'"

step="an interrupted build keeps the pool and stops its Action"
b="$(brokers)"
echo interrupted > p/input
set -m
"$CANTOR" build -j 3 //p:slow >"$work/out" 2>&1 &
client=$!
set +m
for _ in $(seq 1 300); do pgrep -f "sleep $marker" >/dev/null && break; sleep 0.1; done
pgrep -f "sleep $marker" >/dev/null || fail "the Action did not start"
status | grep -q "1 builds)" || fail "status does not count the build"
kill -INT -- "-$client"
wait "$client" && fail "the interrupted build succeeded"
for _ in $(seq 1 100); do pgrep -f "sleep $marker" >/dev/null || break; sleep 0.1; done
! pgrep -f "sleep $marker" >/dev/null || fail "the Action is still running"
for _ in $(seq 1 100); do status | grep -q "0 builds)" && break; sleep 0.1; done
status | grep -q "0 builds)" || fail "the session still holds the pool"
build -j 3 //p:quick
[ "$(brokers)" = "$b" ] || fail "the pool was replaced"

step="two builds at once share the pool"
echo together > p/input
"$CANTOR" build -j 3 //p:quick >"$work/first" 2>&1 & first=$!
"$CANTOR" build -j 3 //p:other >"$work/out" 2>&1 || fail "the second build failed"
wait "$first" || { cat "$work/first" >&2; fail "the first build failed"; }
[ "$(brokers)" = "$b" ] && [ "$(count "$(workers)")" = 3 ] || fail "workers: '$(workers)'"

step="builds that need a pool of their own"
w="$(workers)"
build --cache=off //p:quick
build --no-resident //p:quick
CANTOR_POOL_WORKERS=2 build --no-resident //p:quick
[ "$(brokers)" = "$b" ] && [ "$(workers)" = "$w" ] || fail "the engine's pool changed"
status | grep -q "local pools: 1 (" || fail "another pool appeared"

step="stop leaves nothing behind"
"$CANTOR" engine stop >"$work/out" 2>&1 || fail "engine stop"
gone $b $w || fail "processes of the pool stayed"

step="kill cancels what runs and leaves nothing behind"
build -j 3 //p:quick
b="$(brokers)"; w="$(workers)"
echo killed > p/input
"$CANTOR" build -j 3 //p:slow >"$work/out" 2>&1 & client=$!
for _ in $(seq 1 300); do pgrep -f "sleep $marker" >/dev/null && break; sleep 0.1; done
"$CANTOR" engine kill >"$work/kill" 2>&1 || fail "engine kill"
wait "$client" && fail "the build of the killed engine succeeded"
gone $b $w || fail "processes of the pool stayed"
for _ in $(seq 1 200); do pgrep -f "sleep $marker" >/dev/null || break; sleep 0.1; done
! pgrep -f "sleep $marker" >/dev/null || fail "the Action is still running"

step="a -j beyond the budget is served by a pool of the build"
export CANTOR_POOL_WORKERS=2
build -j 3 //p:quick
[ -z "$(brokers)" ] || fail "a pool was kept"
build -j 2 //p:quick
[ "$(count "$(workers)")" = 2 ] || fail "workers: '$(workers)'"
"$CANTOR" engine kill >/dev/null 2>&1
unset CANTOR_POOL_WORKERS

step="an idle pool is retired"
export CANTOR_POOL_IDLE_SECONDS=2
build -j 3 //p:quick
b="$(brokers)"; w="$(workers)"
[ -n "$b" ] || fail "no pool"
gone $b $w || fail "the idle pool stayed"
status | grep -q "local pools" && fail "status still shows a pool"
build -j 3 //p:quick

step="a cold pool and a reused one give the same output"
"$CANTOR" engine kill >/dev/null 2>&1
unset CANTOR_POOL_IDLE_SECONDS
echo same > p/input
"$CANTOR" build -j 3 //p:copy >"$work/out" 2>&1 || fail "cold build"
cp cantor-out/p/copy/copied "$work/cold"
remove_tree "$CANTOR_STORE/action-cache"
"$CANTOR" build -j 3 //p:copy >"$work/out" 2>&1 || fail "warm build"
grep -q "^\[ran\] *//p:copy" "$work/out" || fail "the second build did not run the Action"
cmp "$work/cold" cantor-out/p/copy/copied || fail "outputs differ"

step="pools of different stores side by side; an idle one makes room"
b="$(brokers)"
remove_tree "$CANTOR_STORE"
build -j 3 //p:quick
[ "$(count "$(brokers)")" = 2 ] && [ "$(count "$(workers)")" = 6 ] || fail "expected two pools: '$(brokers)' '$(workers)'"
"$CANTOR" engine kill >/dev/null 2>&1
export CANTOR_POOL_WORKERS=4
build -j 3 //p:quick
b="$(brokers)"
remove_tree "$CANTOR_STORE"
build -j 3 //p:quick
[ "$(count "$(brokers)")" = 1 ] && [ "$(brokers)" != "$b" ] && [ "$(count "$(workers)")" = 3 ] || fail "the idle pool stayed: '$(brokers)' '$(workers)'"
unset CANTOR_POOL_WORKERS

step="too many builds on one pool"
"$CANTOR" engine kill >/dev/null 2>&1
export CANTOR_POOL_SESSIONS=1
echo crowded > p/input
"$CANTOR" build -j 3 //p:slow >"$work/slow.out" 2>&1 & client=$!
for _ in $(seq 1 300); do pgrep -f "sleep $marker" >/dev/null && break; sleep 0.1; done
pgrep -f "sleep $marker" >/dev/null || fail "the Action did not start"
"$CANTOR" build -j 3 //p:quick >"$work/out" 2>&1 && fail "a second build was admitted"
grep -q "too many builds share" "$work/out" || fail "no explanation"
pkill -f "sleep $marker"
wait "$client" || true
"$CANTOR" engine kill >/dev/null 2>&1
unset CANTOR_POOL_SESSIONS

step="a worker above the memory limit: the pool goes when the build has ended"
export CANTOR_POOL_WORKER_RSS_MB=1
build -j 3 //p:quick
for _ in $(seq 1 100); do [ -z "$(brokers)$(workers)" ] && break; sleep 0.1; done
[ -z "$(brokers)$(workers)" ] || fail "the pool stayed: '$(brokers)' '$(workers)'"
unset CANTOR_POOL_WORKER_RSS_MB

step="a remote store: its credentials stay with the build"
"$CANTOR" engine kill >/dev/null 2>&1
unset CANTOR_POOL_IDLE_SECONDS
python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIAPOOLTEST pool-s3-secret >"$work/s3.log" 2>&1 &
s3=$!
for _ in $(seq 1 600); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
export CANTOR_REMOTE_STORE="http://127.0.0.1:$(awk '/listening/ {print $2}' "$work/s3.log")/cantor"
export CANTOR_S3_ACCESS_KEY=AKIAPOOLTEST CANTOR_S3_SECRET_KEY=pool-s3-secret
build -j 3 //p:quick
[ -z "$(workers)" ] || fail "a pool was kept"
status | grep -q "local pools" && fail "status shows a pool"
"$CANTOR" engine kill >/dev/null 2>&1
kill "$s3"

echo "RETAINED POOL OK"
