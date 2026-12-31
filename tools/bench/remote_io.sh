#!/usr/bin/env bash
# Measures the client-side I/O against a remote store with a latency (docs/development/spikes/client-io.md):
# one target with a tree and independent one-file targets; a first build uploads everything, a second build
# with an empty local store fetches it. usage: tools/bench/remote_io.sh [latency ms, default 30]
# BENCH_TREE_FILES, BENCH_MANY_TARGETS, BENCH_JOBS and CANTOR_IO_JOBS select the workload and concurrency.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/proc.sh"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker" CANTOR_FRONTEND_CODEBASE="$DEV/codebase" CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
latency="${1:-30}"
tree_files="${BENCH_TREE_FILES:-200}"
many_targets="${BENCH_MANY_TARGETS:-40}"
[[ "$tree_files" =~ ^[1-9][0-9]*$ && "$many_targets" =~ ^[0-9]+$ ]] || {
  echo "BENCH_TREE_FILES must be positive and BENCH_MANY_TARGETS non-negative" >&2
  exit 2
}
work="$(mktemp -d)"
pids=()
trap 'for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done; rm -rf "$work"' EXIT
mkdir -p "$work/big" "$work/many"
echo "# bench" > "$work/cantor.toml"
cat > "$work/big/BUILD.u" <<'XEOF'
use lib.base
use cantor Label.Label ActionSpec.command TargetSpec.ofAction

tree : cantor.TargetSpec
tree =
  ofAction
    (Label "//big:tree")
    []
    (command
      ["/bin/sh", "-c", "mkdir big/out && i=0 && while [ $i -lt __TREE_FILES__ ]; do echo $i > big/out/f$i.txt; i=$((i+1)); done"]
      []
      [cantor.OutputDecl.OutputDecl "out" cantor.ArtifactForm.Tree]
      []
      cantor.platform
      false
      120)
    ["out"]
    None

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ = [tree]
XEOF
sed -i "s/__TREE_FILES__/$tree_files/g" "$work/big/BUILD.u"
python3 - "$work/many/BUILD.u" "$many_targets" <<'PYEOF'
import sys
count = int(sys.argv[2])
lines = ['use lib.base', 'use cantor Label.Label ActionSpec.command TargetSpec.ofAction', '']
for i in range(count):
    lines += [f't{i} : cantor.TargetSpec', f't{i} =', '  TargetSpec', f'    (Label "//many:t{i}")', '    []',
              '    (command', f'      ["/bin/sh", "-c", "echo {i} > many/out-{i}.txt"]', '      []', f'      [cantor.OutputDecl.OutputDecl "out-{i}.txt" cantor.ArtifactForm.RegularFile]', '      []', '      cantor.platform', '      false', '      60)',
              f'    ["out-{i}.txt"]', '    None', '']
lines += ['targets : cantor.Configuration -> [cantor.TargetSpec]', 'targets _ = [' + ', '.join(f't{i}' for i in range(count)) + ']']
open(sys.argv[1], 'w').write('\n'.join(lines) + '\n')
PYEOF
S3_TEST_LATENCY_MS="$latency" python3 "$ROOT/tools/test/s3_test_server.py" cantor AKIATESTKEY testsecret >"$work/s3.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 50); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
export CANTOR_REMOTE_STORE="http://127.0.0.1:$(awk '/listening/ {print $2}' "$work/s3.log")/cantor"
export CANTOR_S3_ACCESS_KEY=AKIATESTKEY CANTOR_S3_SECRET_KEY=testsecret
cd "$work"
now() { date +%s.%N; }
t() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", b - a }'; }
all=//big:tree
packages=//big/...
for ((i = 0; i < many_targets; i++)); do
  all="$all //many:t$i"
done
if ((many_targets > 0)); then packages="$packages //many/..."; fi
# The BUILD.u files are compiled once, outside the measurement.
CANTOR_STORE="$work/store-warm" "$DEV/bin/cantor" query validate $packages >/dev/null 2>&1 || true
requests() { wc -l < "$work/s3.log"; }
check_tree() {
  printf '%s\n' "$((tree_files - 1))" | cmp -s - "cantor-out/big/tree/out/f$((tree_files - 1)).txt"
}
echo "tree files $tree_files, other targets $many_targets, build jobs ${BENCH_JOBS:-8}, I/O jobs ${CANTOR_IO_JOBS:-8}, packs ${CANTOR_TREE_PACKS:-1}"
before=$(requests)
s=$(now); CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" build -j "${BENCH_JOBS:-8}" $all >/dev/null; e=$(now)
after=$(requests); check_tree
echo "latency ${latency} ms: first build (runs and uploads): $(t "$s" "$e") s, requests $((after - before))"
rm -rf cantor-out
before=$after
s=$(now); CANTOR_STORE="$work/store-b" "$DEV/bin/cantor" build -j "${BENCH_JOBS:-8}" $all >/dev/null; e=$(now)
after=$(requests); check_tree
echo "latency ${latency} ms: second build (empty local store, everything from the bucket): $(t "$s" "$e") s, requests $((after - before))"
rm -rf cantor-out
before=$after
s=$(now); CANTOR_STORE="$work/store-b" "$DEV/bin/cantor" build -j "${BENCH_JOBS:-8}" $all >/dev/null; e=$(now)
after=$(requests); check_tree
echo "latency ${latency} ms: third build (local store already has everything: the fixed cost of the build tool): $(t "$s" "$e") s, requests $((after - before))"
