#!/usr/bin/env bash
# The tokens of the local pool (cantor-u30e) must not be on any command line: the argument list of a process is
# visible to every user of the machine. While a build runs its Action, look at every process's arguments.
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

work="$(mktemp -d)"
export XDG_CACHE_HOME="$work/.xdg-cache"
marker="27.5183"
build_pid=""
stop_build() {
  pkill -TERM -f "cantor-bin build //pw:pwait" 2>/dev/null || true
  if [ -n "$build_pid" ]; then
    # SIGTERM lets the build tear down its local broker/worker and finish store writes. Reap the
    # launcher before removing its directory, with a hard bound if its own cleanup ever gets stuck.
    for _ in $(seq 1 100); do
      kill -0 "$build_pid" 2>/dev/null || break
      sleep 0.1
    done
    if kill -0 "$build_pid" 2>/dev/null; then kill_tree "$build_pid" KILL; fi
    wait "$build_pid" 2>/dev/null || true
    build_pid=""
  fi
}
cleanup() { pkill -f "sleep $marker" 2>/dev/null || true; stop_build; remove_tree "$work"; }
trap cleanup EXIT
mkdir -p "$work/pw"
echo "# pool args test" > "$work/cantor.toml"
cat > "$work/pw/BUILD.u" <<'XEOF'
use lib.base
use cantor Label.Label ActionSpec.command TargetSpec.ofAction

pwait : cantor.TargetSpec
pwait =
  ofAction
    (Label "//pw:pwait")
    []
    (cantor.ActionSpec.requiring ["host-commands"] (command ["/bin/sleep", "27.5183"] [] [] [] cantor.platform false 60))
    []
    None

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ = [pwait]
XEOF

(cd "$work"; "$DEV/bin/cantor" build //pw:pwait >/dev/null 2>&1 || true) &
build_pid=$!
for _ in $(seq 1 600); do
  if pgrep -f "sleep $marker" >/dev/null; then break; fi
  sleep 0.2
done
pgrep -f "sleep $marker" >/dev/null || { echo "FAIL: the Action never started" >&2; exit 1; }

args="$(ps -axo args)"
# (here-strings, not `echo | grep -q`: with pipefail grep -q's early exit makes echo die of SIGPIPE on a long listing)
if grep -E "CANTOR_(BROKER_CLIENT_TOKENS|BROKER_WORKER_TOKENS|WORKER_TOKEN|BROKER_TOKEN)=" <<< "$args" >/dev/null; then
  echo "FAIL: a token is on a command line:" >&2
  grep -E "CANTOR_(BROKER_CLIENT_TOKENS|BROKER_WORKER_TOKENS|WORKER_TOKEN|BROKER_TOKEN)=" <<< "$args" >&2
  exit 1
fi
# the new channel is in use: the broker and the worker were started to read their tokens from the standard input
grep -q "cantor-broker.*--tokens-from-stdin" <<< "$args" || { echo "FAIL: the broker was not started with --tokens-from-stdin" >&2; exit 1; }
grep -q "cantor-worker.*--token-from-stdin" <<< "$args" || { echo "FAIL: the worker was not started with --token-from-stdin" >&2; exit 1; }
# (not //s:slow: tools/test/interrupt_test.sh runs at the same time and pkills its own build by that name)
stop_build
echo "POOL ARGS OK"
