#!/usr/bin/env bash
# What one small Action costs, by the number of files of a tree it takes as input (cantor-cjqc,
# docs/development/spikes/sub-actions.md):
#   tools/bench/action_overhead.sh [N ...]      files in the input tree; default: 0 100 1000 5000
# For each N a package of BENCH_ACTIONS (default 20) Actions that only write one small file, run one at a time.
# The tree is built first and is not part of the time. Also reported: a build that runs one such Action,
# whose difference gives the cost per Action without the cost of starting a build.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/proc.sh"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE
export CANTOR_FETCH_CACHE="${CANTOR_FETCH_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/cantor-dev/fetch}"
CANTOR="$DEV/bin/cantor"
ACTIONS="${BENCH_ACTIONS:-20}"
[ "$#" -gt 0 ] || set -- 0 100 1000 5000

work="$(mktemp -d)"
trap 'remove_tree "$work"' EXIT
export CANTOR_STORE="$work/store"
mkdir -p "$work/repo"
cd "$work/repo"
: >cantor.toml
cp "$ROOT/test/e2e/shell-tools.mise.lock" mise.lock
cp "$ROOT/test/e2e/shell-tools.BUILD.u" BUILD.u

# package <name> <files> <actions>
package() {
  mkdir -p "$1"
  python3 -I - "$1" "$2" "$3" "${BENCH_BARE:-}" >"$1/BUILD.u" <<'PY'
import sys
name, files, actions, bare = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4] != ""
out = ['use lib.base',
       'use cantor Label.Label ArtifactRef.OutputRef ActionSpec.command TargetSpec.ofAction', '']
def target(label, deps, argv, inputs, output, form):
    action = ('ofAction (Label "//%s:%s") [%s] (command [%s] [%s] '
              '[cantor.OutputDecl.OutputDecl "%s" cantor.ArtifactForm.%s] [] cantor.platform false 600) ["%s"] None'
              % (name, label, deps, ", ".join('"%s"' % a for a in argv), inputs, output, form, output))
    # BENCH_BARE: no tool bundle among the inputs, only the one static shell
    if bare and label != "tree":
        return "(%s)" % action
    return "(cantor.dsl.withTools cantor.dsl.rootTools (%s))" % action
targets = []
deps, inputs = "", ""
if files:
    script = "mkdir %s/t && cd %s/t && i=0; while [ $i -lt %d ]; do echo file $i >f$i; i=$((i+1)); done" % (name, name, files)
    targets.append(target("tree", "", ["./shell-tools/bin/sh", "-c", script], "", "t", "Tree"))
    deps = 'Label "//%s:tree"' % name
    inputs = 'OutputRef (Label "//%s:tree") "t"' % name
tree_deps = deps
for i in range(actions):
    deps = tree_deps
    argv = ["./shell-tools/bin/sh", "-c", "echo %d >%s/o%d" % (i, name, i)]
    if bare:
        argv[0] = "./shell-tools-bash"
    refs = inputs
    if bare:
        refs = ", ".join(x for x in ['OutputRef (Label "//:shell-tools-bash") "shell-tools-bash"', inputs] if x)
        deps = ", ".join(x for x in ['Label "//:shell-tools-bash"', deps] if x)
    targets.append(target("a%d" % i, deps, argv, refs, "o%d" % i, "RegularFile"))
out += ['targets : cantor.Configuration -> [cantor.TargetSpec]', 'targets _ =', '  [ ' + '\n  , '.join(targets), '  ]']
print("\n".join(out))
PY
}

seconds() { # command...: wall time of a successful command
  local a b
  a="$(date +%s.%N)"
  "$@" >"$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
  b="$(date +%s.%N)"
  awk -v a="$a" -v b="$b" 'BEGIN { printf "%.2f", b - a }'
}

printf '%8s %14s %14s %16s\n' files "1 action (s)" "$ACTIONS actions (s)" "per action (ms)"
for n in "$@"; do
  package "one$n" "$n" 1
  package "many$n" "$n" "$ACTIONS"
  # the tree and the tools are in the store, and the BUILD.u files compiled, before anything is timed
  for p in "one$n" "many$n"; do
    if [ "$n" -gt 0 ]; then "$CANTOR" build "//$p:tree" >"$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
    else "$CANTOR" query targets "//$p:all" >"$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
    fi
  done
  "$CANTOR" build //:shell-tools >"$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
  one="$(seconds "$CANTOR" build -j 1 --digest-only "//one$n:all")"
  many="$(seconds "$CANTOR" build -j 1 --digest-only "//many$n:all")"
  grep -c '^\[ran\]' "$work/log" | grep -qx "$ACTIONS" || { echo "not every action ran" >&2; cat "$work/log" >&2; exit 1; }
  printf '%8s %14s %14s %16s\n' "$n" "$one" "$many" "$(awk -v a="$one" -v b="$many" -v k="$ACTIONS" 'BEGIN { printf "%.0f", (b - a) * 1000 / (k - 1) }')"
done
