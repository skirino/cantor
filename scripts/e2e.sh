#!/usr/bin/env bash
# End-to-end check of the minimal vertical slice with the real executables:
#   build, rebuild (cache hit), edit the input (rerun), unrelated edit (no rerun).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$ROOT/scripts/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
CANTOR="$DEV/bin/cantor"

repo="$(mktemp -d)"
trap 'rm -rf "$repo"' EXIT
mkdir -p "$repo/hello"
printf 'hello\n' > "$repo/hello/input.txt"
printf 'other\n' > "$repo/hello/other_input.txt"
cd "$repo"

fail() { echo "E2E FAILED: $1" >&2; echo "--- output ---" >&2; echo "$out" >&2; exit 1; }
expect() { echo "$out" | grep -qF "$1" || fail "expected '$1'"; }
expect_not() { echo "$out" | grep -qF "$1" && fail "unexpected '$1'" || true; }

echo "1. first build runs both actions"
out="$("$CANTOR" build //hello:shout)"; echo "$out"
expect "[ran]    //hello:greeting"; expect "[ran]    //hello:shout"
[ "$(cat cantor-out/hello/shout/shout.txt)" = "HELLO" ] || fail "shout.txt content"

echo "2. second build is entirely cached"
out="$("$CANTOR" build //hello:shout)"; echo "$out"
expect "[cached] //hello:greeting"; expect "[cached] //hello:shout"; expect_not "[ran]"

echo "3. editing the input reruns both actions"
printf 'changed\n' > hello/input.txt
out="$("$CANTOR" build //hello:shout)"; echo "$out"
expect "[ran]    //hello:greeting"; expect "[ran]    //hello:shout"
[ "$(cat cantor-out/hello/shout/shout.txt)" = "CHANGED" ] || fail "shout.txt content after edit"

echo "4. editing an unrelated source reruns nothing"
printf 'other2\n' > hello/other_input.txt
out="$("$CANTOR" build //hello:shout)"; echo "$out"
expect "[cached] //hello:greeting"; expect "[cached] //hello:shout"; expect_not "[ran]"

echo "5. an undefined target fails"
if out="$("$CANTOR" build //hello:nope 2>&1)"; then fail "expected failure"; fi
echo "$out" | grep -q "undefined target" || fail "expected 'undefined target'"

echo "E2E OK"
