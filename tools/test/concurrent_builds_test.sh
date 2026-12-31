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

echo "a build after them is fully cached"
"$CANTOR" build //p:c > "$work/.again" 2>&1
grep -q "\[cached\]" "$work/.again" && ! grep -q "\[ran\]" "$work/.again" || { echo "FAIL: not cached after concurrent builds" >&2; cat "$work/.again" >&2; exit 1; }
echo "CONCURRENT BUILDS OK"
