#!/usr/bin/env bash
# Cold-start measurements of the frontend (docs/development/spikes/cold-start.md):
#   tools/bench/cold_start.sh [N packages ...]      default: 1 10 30
# For each N: a repository of N packages (three targets each) is loaded with `cantor query validate`
#   cold    empty store: every BUILD.u is compiled by UCM
#   warm    the same again: bundles and instantiations come from plan-cache/
#   edit    one BUILD.u changed: one compile
#   lib     a library source file (packages/) changed by a comment: the fingerprint changes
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
[ "$#" -gt 0 ] || set -- 1 10 30

now() { python3 -c 'import time; print(time.time())'; }
elapsed() { python3 -c "print(f'{$2 - $1:6.2f}s')"; }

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

printf '%-9s %10s %10s %10s %10s\n' packages cold warm edit lib
for n in "$@"; do
  work="$(mktemp -d)"; libcopy="$(mktemp -d)"
  trap 'rm -rf "$work" "$libcopy"' EXIT
  : > "$work/cantor.toml"
  for i in $(seq 1 "$n"); do gen_package "$work" "$i"; done
  export CANTOR_STORE="$work/.store"
  cd "$work"
  t0=$(now); "$CANTOR" query validate >/dev/null 2>&1; t1=$(now)
  "$CANTOR" query validate >/dev/null 2>&1; t2=$(now)
  echo "-- edited" >> p1/BUILD.u
  "$CANTOR" query validate >/dev/null 2>&1; t3=$(now)
  cp -R "$ROOT"/packages/. "$libcopy/"; echo "-- changed" >> "$libcopy/cantor-internal/00_smoke.u"
  CANTOR_LIB_DIR="$libcopy" "$CANTOR" query validate >/dev/null 2>&1; t4=$(now)
  printf '%-9s %10s %10s %10s %10s\n' "$n" "$(elapsed "$t0" "$t1")" "$(elapsed "$t1" "$t2")" "$(elapsed "$t2" "$t3")" "$(elapsed "$t3" "$t4")"
  cd "$ROOT"; rm -rf "$work" "$libcopy"
done
