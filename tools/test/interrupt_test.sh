#!/usr/bin/env bash
# Interrupting a build stops the Actions it is running: a long-running command must not be left
# behind (docs/spec/execution/build-results.md, docs/design/distribution/broker.md).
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
# unique per run: runs of other worktrees must neither satisfy the waits below nor be killed
marker="28.$$"
trap 'echo "FAIL: interrupt_test.sh: command failed at line $LINENO" >&2' ERR
cleanup() { pkill -f "sleep $marker" 2>/dev/null || true; remove_tree "$work"; }
trap cleanup EXIT
mkdir -p "$work/s"
echo "# interrupt test" > "$work/cantor.toml"
cat > "$work/s/BUILD.u" <<'XEOF'
use lib.base
use cantor Label.Label ActionSpec.command TargetSpec.ofAction

slow : cantor.TargetSpec
slow =
  ofAction
    (Label "//s:slow")
    []
    (cantor.ActionSpec.requiring ["host-commands"] (command ["/bin/sleep", "@MARKER@"] [] [] [] cantor.platform false 60))
    []
    None

targets : cantor.Configuration -> [cantor.TargetSpec]
targets _ = [slow]
XEOF
sed -i.bak "s/@MARKER@/$marker/" "$work/s/BUILD.u" && rm -f "$work/s/BUILD.u.bak"

(cd "$work"; rc=0; "$DEV/bin/cantor" build //s:slow >/dev/null 2>&1 || rc=$?; echo $rc > "$work/status") &
# wait until the command is running (the first run compiles BUILD.u with UCM)
for _ in $(seq 1 600); do
  if pgrep -f "sleep $marker" >/dev/null; then break; fi
  sleep 0.2
done
if ! pgrep -f "sleep $marker" >/dev/null; then echo "FAIL: the Action never started" >&2; exit 1; fi

pkill -TERM -f "$DEV/bin/cantor-bin build //s:slow" || { echo "FAIL: no running build to interrupt" >&2; exit 1; }
for _ in $(seq 1 100); do
  if ! pgrep -f "sleep $marker" >/dev/null; then break; fi
  sleep 0.1
done
if pgrep -f "sleep $marker" >/dev/null; then echo "FAIL: the Action is still running 10s after the interruption" >&2; exit 1; fi
for _ in $(seq 1 50); do [ -s "$work/status" ] && break; sleep 0.1; done
status="$(cat "$work/status" 2>/dev/null || echo none)"
if [ "$status" != "4" ]; then echo "FAIL: exit status $status, expected 4 (interrupted)" >&2; exit 1; fi
# Ctrl-C at a terminal signals the whole process group, the launcher included
set -m
(cd "$work" && exec "$DEV/bin/cantor" build //s:slow) >"$work/group.out" 2>&1 & client=$!
set +m
for _ in $(seq 1 600); do pgrep -f "sleep $marker" >/dev/null && break; sleep 0.2; done
pgrep -f "sleep $marker" >/dev/null || { echo "FAIL: the Action never started again" >&2; exit 1; }
kill -INT -- "-$client"
code=0; wait "$client" || code=$?
[ "$code" = 4 ] || { echo "FAIL: exit status $code after Ctrl-C, expected 4: $(cat "$work/group.out")" >&2; exit 1; }
for _ in $(seq 1 100); do pgrep -f "sleep $marker" >/dev/null || break; sleep 0.1; done
! pgrep -f "sleep $marker" >/dev/null || { echo "FAIL: the Action is still running after Ctrl-C" >&2; exit 1; }
echo "INTERRUPT OK"
