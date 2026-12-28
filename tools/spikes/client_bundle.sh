#!/usr/bin/env bash
# Spike (cantor-71l5): size and startup of a client-only bundle against cantor-bin, both doing
# `query targets` through `cantor engine serve`. Usage: tools/spikes/client_bundle.sh [runs]
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT/tools/lib/proc.sh"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
UCM="$(command -v ucm || mise which ucm)"
work="$(mktemp -d)"
pids=()
cleanup() { for p in ${pids[@]+"${pids[@]}"}; do kill_tree "$p"; done; rm -rf "$work"; }
trap cleanup EXIT

printf '``` ucm\ncantor/main> load %s\ncantor/main> add\ncantor/main> bundle cantor.spike.client %s\ncantor/main> bundle cantor.spike.hello %s\ncantor/main> bundle cantor.spike.idle %s\ncantor/main> bundle cantor.spike.identity %s\n```\n' \
  "$ROOT/tools/spikes/client_bundle.u" "$work/client" "$work/hello" "$work/idle" "$work/identity" > "$work/build.md"
cp -R "$DEV/codebase" "$work/codebase"
"$UCM" -C "$work/codebase" transcript.in-place "$work/build.md" >"$work/build.log" 2>&1 || { tail -30 "$work/build.log"; exit 1; }

export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker" CANTOR_FRONTEND_CODEBASE="$DEV/codebase" CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$UCM"
# part of the engine key, as the launcher sets it
export CANTOR_BIN="$DEV/bin/cantor-bin"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE
repo="$work/repo"
cp -R "$ROOT/test/e2e/hello-basic/01-first-build/tree/." "$repo"
source "$ROOT/tools/lib/e2e_tree.sh"
add_shell_tools hello-basic "$repo"
export CANTOR_STORE="$work/store"
cd "$repo"
"$DEV/bin/cantor" engine serve >"$work/serve.log" 2>&1 &
pids+=($!)
for _ in $(seq 1 100); do "$DEV/bin/cantor" engine status 2>/dev/null | grep -qv 'not running' && break; sleep 0.2; done
"$DEV/bin/cantor" query targets --resident
"$work/client" query targets

ls -l "$work/hello" "$work/idle" "$work/client" "$DEV/bin/cantor-bin" | awk '{print $5, $NF}'
python3 - "${1:-15}" "$work" "$DEV" <<'PY'
import statistics, subprocess, sys, time
runs, work, dev = int(sys.argv[1]), sys.argv[2], sys.argv[3]
for name, cmd in [("hello bundle", [work + "/hello"]),
                  ("client code loaded, no connection", [work + "/idle"]),
                  ("engine key only", [work + "/identity"]),
                  ("shasum of cantor-bin", ["shasum", "-a", "256", dev + "/bin/cantor-bin"]),
                  ("client bundle, query targets", [work + "/client", "query", "targets"]),
                  ("cantor-bin version", [dev + "/bin/cantor-bin", "version"]),
                  ("cantor, query targets --resident", [dev + "/bin/cantor", "query", "targets", "--resident"])]:
    times = []
    for _ in range(runs):
        t = time.monotonic()
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        times.append(time.monotonic() - t)
    print(f"{name}: median {statistics.median(times):.3f} s, min {min(times):.3f} s")
PY
uptime
