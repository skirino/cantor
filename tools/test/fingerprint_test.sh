#!/usr/bin/env bash
# `cantor fingerprint` over whole repositories (docs/spec/planning/target-fingerprint.md): the values depend on
# the platform, so they are compared with each other here, not with expected text. What changes a value is
# covered by test/unit/88_fingerprint_tests.u; this is what needs the frontend, an expansion or a function.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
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
export CANTOR_STORE="$work/store"
# a BUILD.u edited below must be compiled by the command that follows, not ahead of it by the engine
export CANTOR_PRECOMPILE_SECONDS=0

fail() { echo "FAIL: $1" >&2; cat "$work/err" >&2; exit 1; }

# fingerprint <name> <pattern>: runs in the current repository, keeps the lines in $work/<name>
fingerprint() { "$CANTOR" fingerprint "$2" >"$work/$1" 2>"$work/err" || fail "fingerprint $2 ($1)"; }

repository() { # <case> <step>: a copy of the tree of an e2e step
  mkdir -p "$work/$1"
  cp -R "$ROOT/test/e2e/$1/$2/tree/." "$work/$1/"
  add_shell_tools "$1" "$work/$1"
  cd "$work/$1"
}

echo "an expansion is evaluated, and nothing that it adds is built"
repository hello-expansion 01-expanded-target
fingerprint first //gen:all
[ "$(sed 's/^[0-9a-f]\{64\}  //' "$work/first" | tr '\n' ' ')" = "//gen:item-one //gen:item-two //gen:list " ] || fail "unexpected lines: $(cat "$work/first")"
grep -q '\[ran\] *//gen:list' "$work/err" || fail "the anchor was not built"
! grep -q '//gen:item' "$work/err" || fail "an added target was built"
[ ! -e cantor-out ] || fail "outputs were written"

echo "a comment in BUILD.u changes nothing"
echo '-- a comment' >>gen/BUILD.u
fingerprint commented //gen:all
grep -q 'compiled gen/BUILD.u' "$work/err" || fail "BUILD.u was not evaluated again"
cmp -s "$work/first" "$work/commented" || fail "a comment changed a fingerprint"

echo "a function Action is not published"
repository hello-fn 01-first-build
fingerprint fn //f:upper
fingerprint fn-again //f:upper
cmp -s "$work/fn" "$work/fn-again" || fail "a function Action gives another value the second time"
[ ! -e "$CANTOR_STORE/unison-objects" ] || fail "a closure was published"
echo "FINGERPRINT OK"
