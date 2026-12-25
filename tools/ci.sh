#!/usr/bin/env bash
# Run before committing: everything from a clean slate.
#   1. no untracked files in packages/, test/ or tools/ (a file that is not committed is invisible to others)
#   2. recreate the dev codebase from packages/*/*.u and test/unit/*.u only (no stale definitions)
#   3. unit tests, launcher and interruption tests
#   4. end-to-end check with the real executables
#   5. with CANTOR_CI_LINUX=1: the Linux worker image, its unit tests and hello-linux (docker needed)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

untracked="$(git ls-files --others --exclude-standard packages test tools)"
if [ -n "$untracked" ]; then
  echo "CI FAILED: untracked files (git add them or remove them):" >&2
  echo "$untracked" >&2
  exit 1
fi

before="$(git status --porcelain packages test tools)"
stage_log="$(mktemp)"
stage() {
  local start end
  start="$(date +%s.%N)"
  "$@"
  end="$(date +%s.%N)"
  awk -v a="$start" -v b="$end" -v n="${*#"$ROOT"/tools/}" 'BEGIN { printf "%8.1f  %s\n", b - a, n }' | tee -a "$stage_log"
}
# Run the process-heavy suites serially. Starting every UCM, launchd service and Docker suite at once
# can exhaust the host's startup capacity and turn Action deadlines into noisy host-load failures.
stage python3 -I "$ROOT/tools/test/public_names_test.py" "$ROOT"
stage "$ROOT/tools/dev.sh" reset
stage "$ROOT/tools/dev.sh" build
stage "$ROOT/tools/dev.sh" check-packages
stage python3 -I "$ROOT/tools/test/public_types_test.py"
stage python3 -I "$ROOT/tools/test/api_report_test.py"
stage python3 -I "$ROOT/tools/api/check.py"
stage "$ROOT/tools/test/package_test.sh"
stage "$ROOT/tools/test/e2e.sh"
stage "$ROOT/tools/dev.sh" test
if [ "$(uname -s)" = Darwin ]; then stage python3 "$ROOT/tools/test/containment_death_test.py" "$ROOT"; fi
stage "$ROOT/tools/test/launcher_test.sh"
stage "$ROOT/tools/test/interrupt_test.sh"
stage "$ROOT/tools/test/pool_args_test.sh"
stage "$ROOT/tools/test/external_broker_test.sh"
stage "$ROOT/tools/test/remote_store_test.sh"
stage "$ROOT/tools/test/remote_tree_pack_test.sh"
stage "$ROOT/tools/test/fn_action_test.sh"
stage "$ROOT/tools/test/miniflare_broker_test.sh"
stage "$ROOT/tools/test/concurrent_builds_test.sh"
stage "$ROOT/tools/test/codebase_snapshot_test.sh"
stage "$ROOT/tools/test/shared_store_test.sh"
stage "$ROOT/tools/test/python_app_test.sh"
# opt-in: needs docker and the Linux worker image (a few minutes)
if [ "${CANTOR_CI_LINUX:-}" = "1" ]; then stage "$ROOT/tools/test/linux_ci.sh"; fi
cat "$stage_log"
rm -f "$stage_log"

# the stages start brokers, workers and servers: none of them may outlive its script
sleep 2
# (shells are left out: the command line of the shell that runs ci.sh, or of whoever started it, can mention these names)
leftover="$(ps -eo pid,comm,command | awk '$2 !~ /(^|\/)(zsh|bash|sh|dash|fish)$/' | grep -E "cantor-broker|cantor-worker|workerd|s3_test_server" | grep -F "$ROOT" | grep -v grep || true)"
if [ -n "$leftover" ]; then
  echo "CI FAILED: processes of the tests are still running (a test script did not clean up):" >&2
  echo "$leftover" >&2
  exit 1
fi

after="$(git status --porcelain packages test tools)"
if [ "$before" != "$after" ]; then
  echo "CI FAILED: packages/, test/ or tools/ changed while running (UCM must not rewrite sources):" >&2
  diff <(echo "$before") <(echo "$after") >&2 || true
  exit 1
fi
echo "CI OK"
