#!/usr/bin/env bash
# Run before committing: everything from a clean slate.
#   1. no untracked files in src/, test/, scripts/ or e2e/ (a file that is not committed is invisible to others)
#   2. recreate the dev codebase from src/*.u and test/*.u only (no stale definitions)
#   3. unit tests, launcher and interruption tests
#   4. end-to-end check with the real executables
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

untracked="$(git ls-files --others --exclude-standard src test scripts e2e)"
if [ -n "$untracked" ]; then
  echo "CI FAILED: untracked files (git add them or remove them):" >&2
  echo "$untracked" >&2
  exit 1
fi

before="$(git status --porcelain src test scripts e2e)"
stage_log="$(mktemp)"
stage() {
  local start end
  start="$(date +%s.%N)"
  "$@"
  end="$(date +%s.%N)"
  awk -v a="$start" -v b="$end" -v n="${*#"$ROOT"/scripts/}" 'BEGIN { printf "%8.1f  %s\n", b - a, n }' | tee -a "$stage_log"
}
stage "$ROOT/scripts/dev.sh" reset
stage "$ROOT/scripts/dev.sh" test
stage "$ROOT/scripts/launcher_test.sh"
stage "$ROOT/scripts/interrupt_test.sh"
stage "$ROOT/scripts/package_test.sh"
stage "$ROOT/scripts/external_broker_test.sh"
stage "$ROOT/scripts/remote_store_test.sh"
stage "$ROOT/scripts/miniflare_broker_test.sh"
stage "$ROOT/scripts/e2e.sh"
echo "CI stages (seconds, in order):"
cat "$stage_log"
rm -f "$stage_log"

after="$(git status --porcelain src test scripts e2e)"
if [ "$before" != "$after" ]; then
  echo "CI FAILED: src/, test/, scripts/ or e2e/ changed while running (UCM must not rewrite sources):" >&2
  diff <(echo "$before") <(echo "$after") >&2 || true
  exit 1
fi
echo "CI OK"
