#!/usr/bin/env bash
# The default store (CANTOR_STORE unset) is in the user's cache, one per repository: linked git worktrees
# share it; clones, other repositories and nested cantor repositories do not.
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
unset CANTOR_STORE

work="$(cd "$(mktemp -d)" && pwd -P)"
trap 'remove_tree "$work"' EXIT
export XDG_CACHE_HOME="$work/cache"
fail() { echo "FAIL: $1" >&2; cat "$work/out" >&2 || true; exit 1; }
build() { (cd "$1" && "$CANTOR" build //hello:shout >"$work/out" 2>&1) || fail "build in $1"; }
stores() { ls "$XDG_CACHE_HOME/cantor/store" | wc -l | tr -d ' '; }
expect() { [ "$(stores)" = "$1" ] || fail "$2: $(stores) stores, expected $1"; }
ran() { grep -q '\[ran\]' "$work/out" || fail "$1: nothing ran"; }
cached() { grep -q '\[cached\]' "$work/out" && ! grep -q '\[ran\]' "$work/out" || fail "$1: not cached"; }
git_() { git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }

tree="$ROOT/test/e2e/hello-basic/01-first-build/tree"
mkdir -p "$work/main"
cp -R "$tree/." "$work/main/"
add_shell_tools hello-basic "$work/main"
git_ -C "$work/main" init -q
git_ -C "$work/main" add -A
git_ -C "$work/main" commit -qm initial
git_ -C "$work/main" worktree add -q "$work/linked"

build "$work/main"; ran "main worktree"; expect 1 "main worktree"
build "$work/linked"; cached "linked worktree"; expect 1 "linked worktree"
[ -n "$(ls "$work/linked/cantor-out/hello/shout")" ] || fail "no output in the linked worktree"
[ ! -e "$work/main/.cantor" ] && [ ! -e "$work/linked/.cantor" ] || fail "a .cantor directory was created"

git_ clone -q "$work/main" "$work/clone"
build "$work/clone"; ran "clone"; expect 2 "clone"

mkdir -p "$work/main/nested"
cp -R "$tree/." "$work/main/nested/"
add_shell_tools hello-basic "$work/main/nested"
build "$work/main/nested"; expect 3 "nested repository"

mkdir -p "$work/plain"
cp -R "$tree/." "$work/plain/"
add_shell_tools hello-basic "$work/plain"
build "$work/plain"; ran "directory without git"; expect 4 "directory without git"

(cd "$work/linked/hello" && "$CANTOR" gc --dry-run >"$work/out" 2>&1) || fail "gc from a package directory"
expect 4 "gc"
echo "SHARED STORE OK"
