#!/usr/bin/env bash
# The resident engine compiles an edited BUILD.u before the next build asks for it
# (docs/design/planning/resident-engine.md, "Compiling edited build definitions ahead").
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
mkdir -p "$work/repo/p" "$work/repo/q"
cd "$work/repo"
echo "# precompile test" > cantor.toml

# define <package> <target> <argv of the Action, as Unison>
define() {
  cat > "$1/BUILD.u" <<XEOF
use lib.base
use cantor Label.Label ActionSpec.command TargetSpec.ofAction
use cantor.ActionSpec requiring

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ =
  [ ofAction (Label "//$1:$2") [] (requiring ["host-commands"] (command $3 [] [] [] cantor.platform false 120)) [] None ]
XEOF
}
define p one '["/usr/bin/true"]'
define q slow "[\"/bin/sleep\", \"$marker\"]"

step=""
fail() { echo "FAIL: $step: $1" >&2; cat "$work/out" >&2 2>/dev/null; exit 1; }
build() { "$CANTOR" build "$@" >"$work/out" 2>&1 || fail "cantor build $* failed"; }
compiled() { ls "$CANTOR_STORE/plan-cache/compile" | wc -l | tr -d ' '; }
more_than() { # count: within 30 s
  for _ in $(seq 1 300); do [ "$(compiled)" -gt "$1" ] && return 0; sleep 0.1; done
  return 1
}
cached() { grep -q "^\[frontend\] cached *$1/BUILD.u" "$work/out" || fail "$1/BUILD.u was not compiled ahead"; }

export CANTOR_PRECOMPILE_SECONDS=1
step="an edited BUILD.u is compiled before the build"
build //p:one
n="$(compiled)"
define p two '["/usr/bin/true", "two"]'
more_than "$n" || fail "nothing was compiled"
build //p:two
cached p

step="a build waits for the compile that is under way"
remove_tree "$CANTOR_STORE/plan-cache/tmp"
define p three '["/usr/bin/true", "three"]'
for _ in $(seq 1 300); do [ -n "$(ls "$CANTOR_STORE/plan-cache/tmp" 2>/dev/null)" ] && break; sleep 0.05; done
[ -n "$(ls "$CANTOR_STORE/plan-cache/tmp" 2>/dev/null)" ] || fail "no compile started"
build //p:three
cached p

step="nothing is compiled while a build runs"
"$CANTOR" build //q:slow >"$work/slow.out" 2>&1 & client=$!
for _ in $(seq 1 600); do pgrep -f "sleep $marker" >/dev/null && break; sleep 0.1; done
pgrep -f "sleep $marker" >/dev/null || fail "the Action did not start"
n="$(compiled)"
define p four '["/usr/bin/true", "four"]'
sleep 4
[ "$(compiled)" = "$n" ] || fail "compiled during a build"
pkill -f "sleep $marker"
wait "$client" || true
more_than "$n" || fail "nothing was compiled after the build"
build //p:four
cached p

step="a BUILD.u that does not compile is reported by the build"
echo 'targets = nonsense' > p/BUILD.u
sleep 4
"$CANTOR" build //p:four >"$work/out" 2>&1 && fail "the build succeeded"
grep -q "failed to compile" "$work/out" || fail "no compile error"
define p five '["/usr/bin/true", "five"]'
build //p:five

step="0 compiles nothing ahead"
"$CANTOR" engine kill >/dev/null 2>&1
export CANTOR_PRECOMPILE_SECONDS=0
build //p:five
n="$(compiled)"
define p six '["/usr/bin/true", "six"]'
sleep 4
[ "$(compiled)" = "$n" ] || fail "compiled ahead"
build //p:six
grep -q "^\[frontend\] compiled *p/BUILD.u" "$work/out" || fail "the build did not compile"

echo "PRECOMPILE OK"
