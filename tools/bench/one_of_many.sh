#!/usr/bin/env bash
# One target out of many packages (docs/development/spikes/many-targets.md): only the closure of the requested
# target may be loaded (BUILD.u compiled, Actions run), so the time must not depend on the number of other packages.
#   tools/bench/one_of_many.sh [N ...]      default: 10 60
# Per N: a repository of N independent packages; `cantor build //p1:copy` with an empty store (cold), then
# the same build of every package (`//...` is not used: all labels are listed) for comparison.
# Reported: seconds.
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
[ "$#" -gt 0 ] || set -- 10 60

run() { # label, store, args...
  local label="$1" store="$2"; shift 2
  local t0 t1
  t0="$(date +%s.%N)"
  CANTOR_STORE="$store" "$CANTOR" "$@" > "$work/last.out" 2>&1 || { echo "FAILED: $label"; tail -5 "$work/last.out"; exit 1; }
  t1="$(date +%s.%N)"
  printf '  %-26s %6.1f s\n' "$label" "$(awk -v a="$t0" -v b="$t1" 'BEGIN{print b-a}')"
}

for n in "$@"; do
  work="$(mktemp -d)"
  mkdir "$work/repo"
  cd "$work/repo"
  : > cantor.toml
  git init -q .
  labels=()
  for i in $(seq 1 "$n"); do
    mkdir "p$i"
    echo "$i" > "p$i/in.txt"
    cat > "p$i/BUILD.u" <<EOT
use lib.base
use cantor Label.Label ArtifactRef.SourceRef ActionSpec.command TargetSpec.ofAction

copy : cantor.TargetSpec
copy =
  ofAction (Label "//p${i}:copy") []
    (command ["/bin/cp", "p${i}/in.txt", "p${i}/out.txt"] [SourceRef "p${i}/in.txt"] [cantor.OutputDecl.OutputDecl "out.txt" cantor.ArtifactForm.RegularFile] [] cantor.platform false 60)
    ["out.txt"] None

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ = [copy]
EOT
    labels+=("//p${i}:copy")
  done
  echo "N=$n packages"
  run "build one target (cold)" "$work/s1" build -j 4 //p1:copy
  run "build all targets (cold)" "$work/s2" build -j 4 "${labels[@]}"
  cd "$ROOT"
  rm -rf "$work"
done
