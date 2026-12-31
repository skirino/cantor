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

# Waits for the Action's command; gives up at once when the build has ended without it.
wait_for_action() { # build-has-ended-command...
  for _ in $(seq 1 600); do
    pgrep -f "sleep $marker" >/dev/null && return 0
    if "$@"; then break; fi
    sleep 0.2
  done
  pgrep -f "sleep $marker" >/dev/null
}
never_started() { # what exit-status output-file
  echo "FAIL: $1 after ${SECONDS}s (build exit status: $2); its output:" >&2
  cat "$3" >&2
  exit 1
}

SECONDS=0
(cd "$work"; rc=0; "$DEV/bin/cantor" build //s:slow >"$work/first.out" 2>&1 || rc=$?; echo $rc > "$work/status") &
# the first run compiles BUILD.u with UCM
wait_for_action test -s "$work/status" ||
  never_started "the Action never started" "$(cat "$work/status" 2>/dev/null || echo "still running")" "$work/first.out"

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
SECONDS=0
set -m
(cd "$work" && exec "$DEV/bin/cantor" build //s:slow) >"$work/group.out" 2>&1 & client=$!
set +m
client_ended() { ! kill -0 "$client" 2>/dev/null; }
if ! wait_for_action client_ended; then
  code="still running"
  if client_ended; then code=0; wait "$client" || code=$?; fi
  never_started "the Action never started again" "$code" "$work/group.out"
fi
kill -INT -- "-$client"
code=0; wait "$client" || code=$?
[ "$code" = 4 ] || { echo "FAIL: exit status $code after Ctrl-C, expected 4: $(cat "$work/group.out")" >&2; exit 1; }
for _ in $(seq 1 100); do pgrep -f "sleep $marker" >/dev/null || break; sleep 0.1; done
! pgrep -f "sleep $marker" >/dev/null || { echo "FAIL: the Action is still running after Ctrl-C" >&2; exit 1; }
echo "INTERRUPT OK"
