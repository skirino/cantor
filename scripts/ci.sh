#!/usr/bin/env bash
# Run before committing: everything from a clean slate.
#   1. no untracked files in src/, test/ or scripts/ (a file that is not committed is invisible to others)
#   2. recreate the dev codebase from src/*.u and test/unit/*.u only (no stale definitions)
#   3. unit tests, launcher and interruption tests
#   4. end-to-end check with the real executables
#   5. with CANTOR_CI_LINUX=1: the Linux worker image, its unit tests and hello-linux (docker needed)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

untracked="$(git ls-files --others --exclude-standard src test scripts)"
if [ -n "$untracked" ]; then
  echo "CI FAILED: untracked files (git add them or remove them):" >&2
  echo "$untracked" >&2
  exit 1
fi

before="$(git status --porcelain src test scripts)"
stage_log="$(mktemp)"
logs="$(mktemp -d)"
stage() {
  local start end
  start="$(date +%s.%N)"
  "$@"
  end="$(date +%s.%N)"
  awk -v a="$start" -v b="$end" -v n="${*#"$ROOT"/scripts/}" 'BEGIN { printf "%8.1f  %s\n", b - a, n }' | tee -a "$stage_log"
}
# Runs a stage in the background; its output goes to a log that is printed when all have finished.
names=()
bg() {
  local name="${*#"$ROOT"/scripts/}"
  names+=("$name")
  (
    start="$(date +%s.%N)"
    rc=0
    "$@" > "$logs/${#names[@]}.log" 2>&1 || rc=$?
    end="$(date +%s.%N)"
    awk -v a="$start" -v b="$end" -v n="$name" -v rc="$rc" 'BEGIN { printf "%8.1f  %s%s\n", b - a, n, (rc == 0 ? "" : "  FAILED (exit " rc ")") }' > "$logs/${#names[@]}.time"
    echo "$rc" > "$logs/${#names[@]}.rc"
  ) &
}

# Sync and bundles once, serially; after that the stages only read the codebase and the bundles (the unit
# tests work on copies), so they run at the same time. The longest are started first.
stage "$ROOT/scripts/dev.sh" reset
stage "$ROOT/scripts/dev.sh" build
bg "$ROOT/scripts/test/package_test.sh"
bg "$ROOT/scripts/test/e2e.sh"
bg "$ROOT/scripts/dev.sh" test
bg "$ROOT/scripts/test/launcher_test.sh"
bg "$ROOT/scripts/test/interrupt_test.sh"
bg "$ROOT/scripts/test/pool_args_test.sh"
bg "$ROOT/scripts/test/external_broker_test.sh"
bg "$ROOT/scripts/test/remote_store_test.sh"
bg "$ROOT/scripts/test/remote_tree_pack_test.sh"
bg "$ROOT/scripts/test/fn_action_test.sh"
bg "$ROOT/scripts/test/miniflare_broker_test.sh"
bg "$ROOT/scripts/test/concurrent_builds_test.sh"
bg "$ROOT/scripts/test/codebase_snapshot_test.sh"
# opt-in: needs docker and the Linux worker image (a few minutes)
if [ "${CANTOR_CI_LINUX:-}" = "1" ]; then bg "$ROOT/scripts/test/linux_ci.sh"; fi
wait
failed=0
for ((i = 1; i <= ${#names[@]}; i++)); do
  echo "=== ${names[i-1]}"
  cat "$logs/$i.log"
  if [ "$(cat "$logs/$i.rc")" -ne 0 ]; then failed=1; fi
done
echo "CI stages (seconds; the parallel ones overlap):"
cat "$stage_log"
for ((i = 1; i <= ${#names[@]}; i++)); do cat "$logs/$i.time"; done
rm -rf "$stage_log" "$logs"
if [ "$failed" -ne 0 ]; then echo "CI FAILED: a stage failed (see its log above)" >&2; exit 1; fi

# the stages start brokers, workers and servers: none of them may outlive its script
sleep 2
# (shells are left out: the command line of the shell that runs ci.sh, or of whoever started it, can mention these names)
leftover="$(ps -eo pid,comm,command | awk '$2 !~ /(^|\/)(zsh|bash|sh|dash|fish)$/' | grep -E "cantor-broker|cantor-worker|workerd|s3_test_server" | grep -F "$ROOT" | grep -v grep || true)"
if [ -n "$leftover" ]; then
  echo "CI FAILED: processes of the tests are still running (a test script did not clean up):" >&2
  echo "$leftover" >&2
  exit 1
fi

after="$(git status --porcelain src test scripts)"
if [ "$before" != "$after" ]; then
  echo "CI FAILED: src/, test/ or scripts/ changed while running (UCM must not rewrite sources):" >&2
  diff <(echo "$before") <(echo "$after") >&2 || true
  exit 1
fi
echo "CI OK"
