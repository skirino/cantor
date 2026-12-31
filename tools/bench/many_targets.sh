#!/usr/bin/env bash
# Scale of discovery and the engine (cantor-3oin, docs/development/spikes/many-targets.md):
#   tools/bench/many_targets.sh [N ...]      default: 200 1000 2000
# One discovery process returns N tiny targets as N/10 chains of 10 plus one target that depends on the chain ends.
# Reported per N: a cold build (the discovery process runs in it), the same build again (all cached),
# with the elapsed time and the peak memory of the cantor process (BSD time -l, bytes).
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
JOBS="${BENCH_JOBS:-8}"   # the default of cantor is -j 1 (one local worker)
[ "$#" -gt 0 ] || set -- 200 1000 2000

for n in "$@"; do
  work="$(mktemp -d)"
  export CANTOR_STORE="$work/store"
  mkdir -p "$work/repo/big"
  cd "$work/repo"
  : > cantor.toml
  git init -q . 2>/dev/null || true
  echo "$n" > big/n.txt
  echo '{"command": ["big/gen.py"], "interpreter": {"tool": "python", "path": "python/bin/python3"}}' > big/DISCOVER.json
  cp "$ROOT/test/e2e/rust-workspace/01-build-all/tree/mise.lock" .
  cat > big/gen.py <<'PY'
#!/usr/bin/env python3
import json
n = int(open("big/n.txt").read())
chains, length = n // 10, 10
ENV = {"PATH": "/usr/bin:/bin"}
ts = []
def cmd(label, argv, inputs, outputs):
    ts.append({"label": label, "kind": "cantor.command", "kind_version": 1,
               "attributes": {"argv": argv, "inputs": inputs, "outputs": outputs, "env": ENV, "timeout": 60}})
tails = []
for c in range(chains):
    for i in range(length):
        lab = "//big:c%d_%d" % (c, i)
        ins = [{"as": "prev", "target": "//big:c%d_%d" % (c, i - 1), "output": "o"}] if i else []
        cmd(lab, ["/bin/sh", "-c", "%s echo %d-%d >> o" % ("cat prev > o;" if i else ": > o;", c, i)], ins, ["o"])
    tails.append({"as": "t%d" % c, "target": "//big:c%d_%d" % (c, length - 1), "output": "o"})
cmd("//big:final", ["/bin/sh", "-c", "cat t* > o"], tails, ["o"])
print(json.dumps({"protocol_version": 1, "targets": ts, "read_set": {"files": ["big/n.txt"], "directories": [], "missing": []}}))
PY
  chmod +x big/gen.py
  timed() { # label, command...
    local label="$1"; shift
    local out="$work/time.txt"
    local t0 t1
    t0="$(date +%s.%N)"
    /usr/bin/time -l -o "$out" "$@" > "$work/last.out" 2> "$work/last.err" || { echo "FAILED: $label"; tail -5 "$work/last.err"; return 1; }
    t1="$(date +%s.%N)"
    printf '  %-16s %7.1f s   peak %6d MB\n' "$label" "$(awk -v a="$t0" -v b="$t1" 'BEGIN{print b-a}')" \
      "$(awk '/maximum resident/ {print int($1/1048576)}' "$out")"
  }
  echo "N=$n targets"
  timed "build cold -j$JOBS" "$CANTOR" build -j "$JOBS" //big:final
  timed "build cached" "$CANTOR" build -j "$JOBS" //big:final
  cd "$ROOT"
  rm -rf "$work"
done
