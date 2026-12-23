#!/usr/bin/env bash
# Interrupting a build stops the Actions it is running: a long-running command must not be left
# behind (docs/spec/execution/build-results.md, docs/design/distribution/broker.md).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/src"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE

work="$(mktemp -d)"
export XDG_CACHE_HOME="$work/.xdg-cache"
marker="28.4271"
cleanup() { pkill -f "sleep $marker" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT
mkdir -p "$work/s"
echo "# interrupt test" > "$work/cantor.toml"
cat > "$work/s/BUILD.u" <<'XEOF'
use lib.base
use cantor Label.Label ActionSpec.ActionSpec TargetSpec.TargetSpec

slow : cantor.TargetSpec
slow =
  TargetSpec
    (Label "//s:slow")
    []
    (ActionSpec ["/bin/sleep", "28.4271"] [] [] [] cantor.platform false 60)
    []
    None

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ = [slow]
XEOF

(cd "$work"; rc=0; "$DEV/bin/cantor" build //s:slow >/dev/null 2>&1 || rc=$?; echo $rc > "$work/status") &
# wait until the command is running (the first run compiles BUILD.u with UCM)
for _ in $(seq 1 600); do
  if pgrep -f "sleep $marker" >/dev/null; then break; fi
  sleep 0.2
done
if ! pgrep -f "sleep $marker" >/dev/null; then echo "FAIL: the Action never started" >&2; exit 1; fi

pkill -TERM -f "cantor-bin build //s:slow"
for _ in $(seq 1 100); do
  if ! pgrep -f "sleep $marker" >/dev/null; then break; fi
  sleep 0.1
done
if pgrep -f "sleep $marker" >/dev/null; then echo "FAIL: the Action is still running 10s after the interruption" >&2; exit 1; fi
for _ in $(seq 1 50); do [ -s "$work/status" ] && break; sleep 0.1; done
status="$(cat "$work/status" 2>/dev/null || echo none)"
if [ "$status" != "4" ]; then echo "FAIL: exit status $status, expected 4 (interrupted)" >&2; exit 1; fi
echo "INTERRUPT OK"
