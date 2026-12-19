#!/usr/bin/env bash
# Measures the client-side I/O against a remote store with a latency (docs/development/spikes/client-io.md):
# one target with a tree of 200 files and 40 independent targets; a first build uploads everything, a second
# build with an empty local store fetches it. usage: scripts/bench_remote_io.sh [latency ms, default 30]
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/scripts/lib/proc.sh"
"$ROOT/scripts/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker" CANTOR_FRONTEND_CODEBASE="$DEV/codebase" CANTOR_LIB_DIR="$ROOT/src"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
latency="${1:-30}"
work="$(mktemp -d)"
pids=()
trap 'for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done; rm -rf "$work"' EXIT
mkdir -p "$work/big" "$work/many"
echo "# bench" > "$work/cantor.toml"
cat > "$work/big/BUILD.u" <<'XEOF'
use lib.base
use cantor Label.Label ActionSpec.ActionSpec TargetSpec.TargetSpec

tree : cantor.TargetSpec
tree =
  TargetSpec
    (Label "//big:tree")
    []
    (ActionSpec
      ["/bin/sh", "-c", "mkdir out && i=0 && while [ $i -lt 200 ]; do echo $i > out/f$i.txt; i=$((i+1)); done"]
      []
      ["out"]
      []
      cantor.platform
      false
      120)
    ["out"]
    None

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ = [tree]
XEOF
python3 - "$work/many/BUILD.u" <<'PYEOF'
import sys
lines = ['use lib.base', 'use cantor Label.Label ActionSpec.ActionSpec TargetSpec.TargetSpec', '']
for i in range(40):
    lines += [f't{i} : cantor.TargetSpec', f't{i} =', '  TargetSpec', f'    (Label "//many:t{i}")', '    []',
              '    (ActionSpec', f'      ["/bin/sh", "-c", "echo {i} > out.txt"]', '      []', '      ["out.txt"]', '      []', '      cantor.platform', '      false', '      60)',
              '    ["out.txt"]', '    None', '']
lines += ['targets : cantor.Configuration -> [cantor.TargetSpec]', 'targets _ = [' + ', '.join(f't{i}' for i in range(40)) + ']']
open(sys.argv[1], 'w').write('\n'.join(lines) + '\n')
PYEOF
S3_TEST_LATENCY_MS="$latency" python3 "$ROOT/scripts/s3_test_server.py" cantor AKIATESTKEY testsecret >"$work/s3.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 50); do grep -q listening "$work/s3.log" 2>/dev/null && break; sleep 0.1; done
export CANTOR_REMOTE_STORE="http://127.0.0.1:$(awk '/listening/ {print $2}' "$work/s3.log")/cantor"
export CANTOR_S3_ACCESS_KEY=AKIATESTKEY CANTOR_S3_SECRET_KEY=testsecret
cd "$work"
now() { date +%s.%N; }
t() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", b - a }'; }
targets="//big:tree //many:t0 //many:t1 //many:t2 //many:t3 //many:t4 //many:t5 //many:t6 //many:t7 //many:t8 //many:t9"
all="$targets $(for i in $(seq 10 39); do printf '//many:t%s ' $i; done)"
# the BUILD.u files are compiled once, outside the measurement
CANTOR_STORE="$work/store-warm" "$DEV/bin/cantor" query validate //big/... //many/... >/dev/null 2>&1 || true
s=$(now); CANTOR_STORE="$work/store-a" "$DEV/bin/cantor" build -j "${BENCH_JOBS:-8}" $all >/dev/null 2>&1; e=$(now)
echo "latency ${latency} ms: first build (runs and uploads): $(t "$s" "$e") s, requests $(wc -l < "$work/s3.log")"
rm -rf cantor-out
s=$(now); CANTOR_STORE="$work/store-b" "$DEV/bin/cantor" build -j "${BENCH_JOBS:-8}" $all >/dev/null 2>&1; e=$(now)
echo "latency ${latency} ms: second build (empty local store, everything from the bucket): $(t "$s" "$e") s"
rm -rf cantor-out
s=$(now); CANTOR_STORE="$work/store-b" "$DEV/bin/cantor" build -j "${BENCH_JOBS:-8}" $all >/dev/null 2>&1; e=$(now)
echo "latency ${latency} ms: third build (local store already has everything: the fixed cost of the build tool): $(t "$s" "$e") s"
