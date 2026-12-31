#!/usr/bin/env bash
# Builds that run at the same time in one repository (one store, one cantor-out) do not corrupt each other:
# docs/spec/execution/local-execution.md. Cold start (every build compiles BUILD.u and runs the Actions) and
# overlapping target sets, then the results are the same as those of a build that runs alone.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/proc.sh"
source "$ROOT/tools/lib/e2e_tree.sh"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE
CANTOR="$DEV/bin/cantor"

work="$(mktemp -d)"
trap 'remove_tree "$work"' EXIT
cp -R "$ROOT/test/e2e/hello-parallel/01-diamond-in-parallel/tree/." "$work/"
add_shell_tools hello-parallel "$work"
cd "$work"
export XDG_CACHE_HOME="$work/.xdg-cache"

run_all() { # name target... : starts one build per argument group in the background
  local pids=() i=0
  for t in "$@"; do
    i=$((i + 1))
    ( "$CANTOR" build -j 3 $t > "$work/.out.$i" 2> "$work/.err.$i" ) &
    pids+=($!)
  done
  local failed=0
  for p in "${pids[@]}"; do wait "$p" || failed=1; done
  if [ "$failed" -ne 0 ]; then
    echo "FAIL: a concurrent build failed" >&2
    for f in "$work"/.err.*; do echo "--- $f" >&2; head -n 15 "$f" >&2; done
    exit 1
  fi
}

echo "cold: four builds of the same target at once"
run_all //p:c //p:c //p:c //p:c
expected="$(cat cantor-out/p/c/*)"

echo "overlapping targets at once, after removing the outputs and the store"
rm -rf cantor-out "$XDG_CACHE_HOME"
run_all //p:c //p:b //p:c //p:a
[ "$(cat cantor-out/p/c/*)" = "$expected" ] || { echo "FAIL: output differs after concurrent builds" >&2; exit 1; }

echo "the same outputs, already there, rewritten at once: a file and a tree, by processes and by the engine"
mkdir -p t
cat > t/BUILD.u <<'BUILD'
use lib.base
use cantor.dsl

targets : cantor.Configuration -> [cantor.TargetSpec]
targets =
  many = target here "many" (sh rootTools "mkdir -p t/out/d && for i in $(seq 1 200); do echo $i > t/out/d/$i; done" |> outTree "out")
  one = target here "one" (sh rootTools "echo one > t/file" |> out "file")
  targetsOf [many, one]
BUILD
"$CANTOR" build //t:many //t:one > "$work/.again" 2>&1 || { echo "FAIL: the tree does not build" >&2; cat "$work/.again" >&2; exit 1; }
# (CANTOR_NO_RESIDENT=1 is set above: without a flag each process builds by itself)
for route in "" --resident; do
  for round in 1 2 3; do
    run_all "$route //t:many //t:one" "$route //t:many //t:one" "$route //t:many //t:one" "$route //t:many //t:one"
  done
done
"$CANTOR" engine kill >/dev/null 2>&1 || true
[ "$(ls cantor-out/t/many/out/d | wc -l)" -eq 200 ] && [ "$(cat cantor-out/t/one/file)" = one ] \
  || { echo "FAIL: wrong outputs after concurrent rewrites" >&2; exit 1; }
[ -z "$(find cantor-out -name '*.tmp-*' -o -name '*.old-*')" ] || { echo "FAIL: leftovers in cantor-out" >&2; find cantor-out -name '*.tmp-*' -o -name '*.old-*' >&2; exit 1; }

echo "a build after them is fully cached"
"$CANTOR" build //p:c > "$work/.again" 2>&1
grep -q "\[cached\]" "$work/.again" && ! grep -q "\[ran\]" "$work/.again" || { echo "FAIL: not cached after concurrent builds" >&2; cat "$work/.again" >&2; exit 1; }
echo "CONCURRENT BUILDS OK"
