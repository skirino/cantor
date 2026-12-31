#!/usr/bin/env bash
# Baseline for cantor-it2: separate cold package loading from Action execution in a repository whose
# packages have three dependent, short Actions each. A cold query has the same compile/load work as a
# cold build but runs no Actions. The warm --cache=off build then measures execution/materialization
# without BUILD.u compilation. See docs/development/spikes/graph-load-pipelining.md.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR="$DEV/bin/cantor"
N="${1:-30}"
TRIALS="${2:-3}"

now() { python3 -c 'import time; print(time.time())'; }
elapsed() { python3 -c "print(f'{$2 - $1:.2f}')"; }
run() {
  local log="$1"
  shift
  "$@" >"$log" 2>&1 || { cat "$log" >&2; return 1; }
}

gen_package() {
  local dir="$1" i="$2"
  mkdir -p "$dir/p$i"
  echo "input $i" > "$dir/p$i/input.txt"
  cat > "$dir/p$i/BUILD.u" <<EOT
use lib.base
use cantor Label.Label ArtifactRef.SourceRef ArtifactRef.OutputRef ActionSpec.command TargetSpec.ofAction

copy : cantor.TargetSpec
copy =
  ofAction (Label "//p$i:copy") []
    (command ["/bin/cp", "p$i/input.txt", "p$i/copy-out.txt"] [SourceRef "p$i/input.txt"] [cantor.OutputDecl.OutputDecl "copy-out.txt" cantor.ArtifactForm.RegularFile] [] cantor.platform false 60)
    ["copy-out.txt"] None

upper : cantor.TargetSpec
upper =
  ofAction (Label "//p$i:upper") [Label "//p$i:copy"]
    (command ["/bin/sh", "-c", "/usr/bin/tr a-z A-Z < p$i/copy-out.txt > p$i/upper-out.txt"] [OutputRef (Label "//p$i:copy") "copy-out.txt"] [cantor.OutputDecl.OutputDecl "upper-out.txt" cantor.ArtifactForm.RegularFile] [] cantor.platform false 60)
    ["upper-out.txt"] None

twice : cantor.TargetSpec
twice =
  ofAction (Label "//p$i:twice") [Label "//p$i:upper"]
    (command ["/bin/sh", "-c", "/bin/cat p$i/upper-out.txt p$i/upper-out.txt > p$i/twice-out.txt"] [OutputRef (Label "//p$i:upper") "upper-out.txt"] [cantor.OutputDecl.OutputDecl "twice-out.txt" cantor.ArtifactForm.RegularFile] [] cantor.platform false 60)
    ["twice-out.txt"] None

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ = [copy, upper, twice]
EOT
}

printf '%-6s %12s %12s %14s %10s\n' trial cold-query cold-build warm-actions warm-hit
for trial in $(seq 1 "$TRIALS"); do
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  : > "$work/cantor.toml"
  for i in $(seq 1 "$N"); do gen_package "$work" "$i"; done
  export CANTOR_STORE="$work/.store"
  cd "$work"
  t0=$(now)
  run "$work/query.out" "$CANTOR" query validate
  t1=$(now)
  rm -rf "$CANTOR_STORE" "$work/cantor-out"
  t2=$(now)
  run "$work/build.out" "$CANTOR" build //...
  t3=$(now)
  t4=$(now)
  run "$work/actions.out" "$CANTOR" build --cache=off //...
  t5=$(now)
  t6=$(now)
  run "$work/hit.out" "$CANTOR" build //...
  t7=$(now)
  printf '%-6s %12s %12s %14s %10s\n' "$trial" "$(elapsed "$t0" "$t1")" "$(elapsed "$t2" "$t3")" "$(elapsed "$t4" "$t5")" "$(elapsed "$t6" "$t7")"
  cd "$ROOT"
  rm -rf "$work"
done
