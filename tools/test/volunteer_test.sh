#!/usr/bin/env bash
# Results of a volunteer's worker (docs/design/execution/volunteer-workers.md): the Action Cache records whose
# they are, and `cantor cache withdraw <name>` takes them out of the remote cache for good.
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

fail() { echo "FAIL: $1" >&2; [ -z "${2:-}" ] || cat "$2" >&2; exit 1; }

S3_TEST_CONTROL_BUCKET=control S3_TEST_READER=AKIAWORKER:worker-secret-key python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIATESTKEY testsecret >"$work/s3.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
s3port="$(awk '/listening/ {print $2}' "$work/s3.log")"
[ -n "$s3port" ] || fail "the test server did not start" "$work/s3.log"
export CANTOR_REMOTE_STORE="http://127.0.0.1:$s3port/cantor"
export CANTOR_REMOTE_CONTROL_STORE="http://127.0.0.1:$s3port/control"
export CANTOR_S3_ACCESS_KEY=AKIATESTKEY CANTOR_S3_SECRET_KEY=testsecret

port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
( sleep 3600 | CANTOR_BROKER_CLIENT_TOKENS=client-secret CANTOR_BROKER_WORKER_TOKENS=worker-secret \
  CANTOR_BROKER_VOLUNTEER_TOKENS=alice=alice-secret "$DEV/bin/cantor-broker" 127.0.0.1 "$port" 3 >"$work/broker.out" 2>&1 ) &
pids+=($!)
for _ in $(seq 1 600); do grep -q listening "$work/broker.out" 2>/dev/null && break; sleep 0.1; done
CANTOR_WORKER_TOKEN=alice-secret "$DEV/bin/cantor-worker" "$work/worker-store" "127.0.0.1:$port" "$platform" >"$work/worker.out" 2>&1 &
worker=$!; pids+=($worker)
export CANTOR_BROKER_TOKEN=client-secret

cd "$work"
# build <store> <output>
build() { CANTOR_STORE="$work/$1" "$DEV/bin/cantor" build --broker "127.0.0.1:$port" //hello:shout >"$work/$2" 2>&1 || fail "build with $1" "$work/$2"; }

build store-a a.out
grep -q "\[ran\]     //hello:greeting" a.out || fail "the volunteer ran nothing" a.out
record="$(grep -n '^PUT control:action-cache-origin/alice/' s3.log | head -n 1)"
[ -n "$record" ] || fail "no record of origin" s3.log
hex="${record##*/}"; hex="${hex%% *}"
entry_line="$(grep -n "^PUT control:action-cache/../$hex " s3.log | head -n 1 | cut -d: -f1)"
[ -n "$entry_line" ] && [ "${record%%:*}" -lt "$entry_line" ] || fail "the record is not written before the entry" s3.log

# another machine takes the results from the cache, and keeps a copy
build store-b b.out
grep -q "\[cached\]  //hello:greeting" b.out || fail "the second machine did not hit" b.out

CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" cache withdraw alice >withdraw.out 2>&1 || fail "withdraw" withdraw.out
records="$(grep -c '^PUT control:action-cache-origin/alice/' s3.log)"
grep -q "^withdrew $records Action Cache entries of alice$" withdraw.out || fail "expected $records entries withdrawn" withdraw.out
[ "$(grep -c '^DELETE control:action-cache/' s3.log)" = "$records" ] || fail "the entries were not deleted" s3.log

# the machine with the copy does not upload it again, also when it next checks it against the bucket
touch -d '3 days ago' store-b/action-cache/*/*
before="$(grep -c '^PUT control:action-cache/' s3.log)"
rm -rf cantor-out
CANTOR_REMOTE_REFRESH_DAYS=15 build store-b b2.out
grep -q '^HEAD control:action-cache-withdrawn/' s3.log || fail "the withdrawal was not looked up" s3.log
[ "$(grep -c '^PUT control:action-cache/' s3.log)" = "$before" ] || fail "a withdrawn entry was uploaded again" s3.log

# and an empty machine runs the Actions again
rm -rf cantor-out
build store-c c.out
grep -q "\[ran\]     //hello:greeting" c.out || fail "a withdrawn result was used" c.out

# a worker that the store refuses does not start
kill_tree "$worker"
if CANTOR_S3_SECRET_KEY=wrong CANTOR_WORKER_TOKEN=worker-secret "$DEV/bin/cantor-worker" "$work/bad-store" "127.0.0.1:$port" "$platform" >bad-worker.out 2>&1; then
  fail "a worker with a wrong storage key started" bad-worker.out
fi
grep -q "the credential was refused" bad-worker.out || fail "expected the refusal" bad-worker.out

# one whose credential is revoked while it serves ends, and its job goes to another worker
CANTOR_S3_ACCESS_KEY=AKIAWORKER CANTOR_S3_SECRET_KEY=worker-secret-key CANTOR_WORKER_TOKEN=alice-secret \
  "$DEV/bin/cantor-worker" "$work/revoked-store" "127.0.0.1:$port" "$platform" >revoked.out 2>&1 &
revoked=$!; pids+=($revoked)
sleep 2
curl -fsS -X POST "http://127.0.0.1:$s3port/cantor/__test-revoke/AKIAWORKER" >/dev/null
printf 'changed\n' >hello/input.txt
CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" build --broker "127.0.0.1:$port" //hello:shout >revoke-build.out 2>&1 &
job=$!; pids+=($job)
for _ in $(seq 1 100); do kill -0 "$revoked" 2>/dev/null || break; sleep 0.2; done
! kill -0 "$revoked" 2>/dev/null || fail "the refused worker did not end" revoked.out
grep -q "cannot use the object store" revoked.out || fail "expected the reason" revoked.out
CANTOR_WORKER_TOKEN=worker-secret "$DEV/bin/cantor-worker" "$work/good-store" "127.0.0.1:$port" "$platform" >good.out 2>&1 &
pids+=($!)
wait "$job" || fail "the job was not given to another worker" revoke-build.out

if CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" cache withdraw '../x' >bad.out 2>&1; then fail "a bad name was accepted" bad.out; fi
echo "VOLUNTEER OK"
