#!/usr/bin/env bash
# A function declared in BUILD.u is published by the build tool, not by BUILD.u evaluation. A worker
# with an empty local store loads it from the remote store; publication is deduplicated and reused.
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

work="$(mktemp -d)"
pids=()
cleanup() { for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done; rm -rf "$work"; }
trap cleanup EXIT
cp -R "$ROOT/test/e2e/hello-fn/01-first-build/tree/." "$work/"
cd "$work"
# Populate the compile and instantiation caches without a remote. The cached raw function value must
# still be able to publish into a newly configured bucket (a local envelope is not enough).
CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" build //f:upper >"$work/local.out" 2>&1 || { echo "FAIL: local-only function build"; cat "$work/local.out"; exit 1; }
find "$work/store-a/plan-cache/instantiation" -type f | grep -q . || { echo "FAIL: no instantiation cache was written"; exit 1; }

python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIATESTKEY testsecret >"$work/s3.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 50); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
port="$(awk '/listening/ {print $2}' "$work/s3.log")"
[ -n "$port" ] || { echo "FAIL: the test server did not start" >&2; exit 1; }
export CANTOR_REMOTE_STORE="http://127.0.0.1:$port/cantor"
export CANTOR_S3_ACCESS_KEY=AKIATESTKEY CANTOR_S3_SECRET_KEY=testsecret

CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" build //f:upper //f:again >"$work/first.out" 2>&1 || { echo "FAIL: publication from cached local plan"; cat "$work/first.out"; exit 1; }
grep -q '\[frontend\] cached   f/BUILD.u' "$work/first.out" || { echo "FAIL: the remote build did not reuse the local plan cache"; cat "$work/first.out"; exit 1; }
grep -q "AB" cantor-out/f/upper/out || { echo "FAIL: wrong function output"; cat "$work/first.out"; exit 1; }
grep -q "^PUT unison-objects/" "$work/s3.log" || { echo "FAIL: no function closure was uploaded"; cat "$work/s3.log"; exit 1; }
# The targets use two partially applied functions because their declared outputs differ: each closure
# object has one create-only PUT, not one per build or target.
grep '^PUT unison-objects/' "$work/s3.log" >"$work/first-puts"
duplicates="$(awk '{print $2}' "$work/first-puts" | sort | uniq -d)"
[ -z "$duplicates" ] || { echo "FAIL: closure objects were uploaded more than once: $duplicates"; exit 1; }
uploads="$(wc -l <"$work/first-puts" | tr -d ' ')"
[ "$uploads" = "2" ] || { echo "FAIL: two functions were not uploaded as exactly two closure objects (got $uploads)"; cat "$work/first-puts"; exit 1; }
CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" build //f:upper //f:again >"$work/cached.out" 2>&1 || { echo "FAIL: cached function build"; cat "$work/cached.out"; exit 1; }
now="$(grep -c '^PUT unison-objects/' "$work/s3.log" || true)"
[ "$now" = "$uploads" ] || { echo "FAIL: a cached build republished the closure"; grep '^PUT unison-objects/' "$work/s3.log"; exit 1; }

# Force an execution with no local objects. The remote Action Cache is read-only, this input is new,
# and the worker must fetch the one packed function object without per-definition requests.
printf 'Xy\nZz' >f/input.txt
before_gets="$(grep -c '^GET unison-objects/' "$work/s3.log" || true)"
CANTOR_STORE="$work/store-b" "$DEV/bin/cantor" build --cache=ro //f:upper >"$work/empty.out" 2>&1 || { echo "FAIL: function build from an empty local store"; cat "$work/empty.out"; exit 1; }
grep -q '\[ran\]     //f:upper' "$work/empty.out" || { echo "FAIL: the empty worker store did not execute"; cat "$work/empty.out"; exit 1; }
printf 'XY\nZZ\n' >"$work/expected"
cmp -s "$work/expected" cantor-out/f/upper/out || { echo "FAIL: wrong output after remote closure loading"; cat "$work/empty.out"; exit 1; }
after_gets="$(grep -c '^GET unison-objects/' "$work/s3.log" || true)"
[ "$((after_gets - before_gets))" = "1" ] || { echo "FAIL: cold closure loading used $((after_gets - before_gets)) object GETs instead of one"; grep '^GET unison-objects/' "$work/s3.log"; exit 1; }

# A semantic edit creates another function digest, another key and another execution.
sed -i.bak 's/Text.toUppercase/Text.toLowercase/' f/BUILD.u && rm f/BUILD.u.bak
CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" build //f:upper >"$work/edited.out" 2>&1 || { echo "FAIL: edited function build"; cat "$work/edited.out"; exit 1; }
grep -q '\[ran\]     //f:upper' "$work/edited.out" || { echo "FAIL: editing the function did not change the Action key"; cat "$work/edited.out"; exit 1; }
printf 'xy\nzz\n' >"$work/expected"
cmp -s "$work/expected" cantor-out/f/upper/out || { echo "FAIL: wrong output after editing the function"; cat "$work/edited.out"; exit 1; }
echo "FUNCTION ACTION OK"
