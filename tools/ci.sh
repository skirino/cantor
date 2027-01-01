#!/usr/bin/env bash
#   tools/ci.sh          full CI, run before merging into main. Everything from a clean slate, one run at a time on
#                        a machine.
#   tools/ci.sh --fast   for commits on a topic branch: build, unit tests, a few e2e cases, and the further stages
#                        that the files changed since main call for (CANTOR_CI_BASE names another base).
#   --list               print the stages that would run, and run nothing
# The full CI:
#   1. no untracked files in packages/, test/ or tools/ (a file that is not committed is invisible to others)
#   2. recreate the dev codebase from packages/*/*.u and test/unit/*.u only (no stale definitions)
#   3. unit tests, launcher and interruption tests
#   4. end-to-end check with the real executables
#   5. with CANTOR_CI_LINUX=1: the Linux worker image, its unit tests and hello-linux (docker needed)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

mode=full
list=
for arg in "$@"; do
  case "$arg" in
    --fast) mode=fast ;;
    --list) list=1 ;;
    *) echo "usage: tools/ci.sh [--fast] [--list]" >&2; exit 2 ;;
  esac
done

# In the order in which they run.
ALL_STAGES=(reset build check-packages public-types api-report api-check compat package e2e unit containment launcher
  interrupt pool-args engine-service retained-pool precompile external-broker volunteer remote-store remote-tree-pack fn-action miniflare
  concurrent-builds codebase-snapshot shared-store python-app merge-queue fingerprint source-edit linux)
CORE_E2E=(hello-basic hello-failures hello-test hello-cross-package hello-discovery hello-expansion hello-outputs
  hello-fn)

selected=" "
e2e_cases=()
want() { local s; for s in "$@"; do case "$selected" in *" $s "*) ;; *) selected+="$s " ;; esac; done; }
want_case() {
  [ -d "test/e2e/$1" ] || return 0
  case " ${e2e_cases[*]-} " in *" $1 "*) ;; *) e2e_cases+=("$1") ;; esac
}

# The stages of the fast mode that a changed file calls for. The full CI runs before a merge, so this only has to
# find the likely failures early.
select_for() {
  local name
  case "$1" in
    packages/cantor-internal/*)
      case "${1##*/}" in
        45_settings.u) want launcher package ;;
        49_s3.u|50_store.u|52_tree.u|54_acache.u|55_withdraw.u|56_gc.u) want remote-store remote-tree-pack shared-store volunteer ;;
        51_uo.u|57_fn.u) want fn-action ;;
        60_worker.u) want containment interrupt pool-args external-broker fn-action ;;
        61_link.u|62_broker.u) want pool-args external-broker miniflare retained-pool volunteer ;;
        62_retained.u) want retained-pool engine-service ;;
        63_handshake.u|64_engine_service.u|98_session.u) want engine-service retained-pool precompile ;;
        85_frontend.u|89_ahead.u) want precompile ;;
        80_engine.u) want interrupt concurrent-builds fingerprint source-edit ;;
        88_fingerprint.u) want fingerprint ;;
        85_frontend.u) want concurrent-builds codebase-snapshot source-edit ;;
        83_discovery.u|84_pattern.u|87_query.u) want source-edit ;;
        99_cli.u) want launcher interrupt pool-args engine-service retained-pool precompile source-edit ;;
      esac ;;
    packages/linux-worker-seccomp.json) want linux volunteer ;;
    packages/cantor-types/*|packages/cantor-api/*) want check-packages public-types api-report api-check compat ;;
    packages/cantor-python-*) want check-packages public-types api-report api-check python-app ;;
    packages/*) want check-packages public-types api-report api-check ;;
    test/compat/*) want compat ;;
    api/*|tools/api/*|tools/test/api_report_test.py|tools/test/public_types_test.py) want public-types api-report api-check ;;
    tools/packages.py) want check-packages ;;
    tools/merge_queue.sh) want merge-queue ;;
    tools/deploy/cloudflare/broker/*|tools/test/miniflare*) want miniflare ;;
    tools/cantor-launcher.sh|tools/release_sign.sh) want launcher package ;;
    tools/package.sh|tools/managed_hashes.py) want package ;;
    tools/macos/*|test/native/*) want containment ;;
    tools/lib/*) want launcher interrupt ;;
    tools/linux-worker/*|tools/test/linux*) want linux ;;
    test/e2e/*/*) name="${1#test/e2e/}"; want_case "${name%%/*}" ;;
    tools/test/containment_death_test.py) want containment ;;
    tools/test/*_test.sh)
      name="${1##*/}"; name="${name%_test.sh}"; name="${name//_/-}"
      case "$name" in miniflare-broker) name=miniflare ;; esac
      want "$name" ;;
  esac
}

if [ "$mode" = full ]; then
  want "${ALL_STAGES[@]}"
  if [ "${CANTOR_CI_LINUX:-}" != "1" ]; then selected="${selected/ linux / }"; fi
else
  base="${CANTOR_CI_BASE:-main}"
  # (against the merge base, including what is not committed yet)
  changed="$(git diff --name-only --no-renames "$(git merge-base "$base" HEAD)")"
  want build unit e2e
  for c in "${CORE_E2E[@]}"; do want_case "$c"; done
  while IFS= read -r f; do if [ -n "$f" ]; then select_for "$f"; fi; done <<<"$changed"
  # (the Linux stage needs docker and stays opt-in)
  if [ "${CANTOR_CI_LINUX:-}" != "1" ]; then selected="${selected// linux / }"; fi
fi

if [ -n "$list" ]; then
  for s in "${ALL_STAGES[@]}"; do
    case "$selected" in *" $s "*) ;; *) continue ;; esac
    if [ "$s" = e2e ] && [ "$mode" = fast ]; then echo "e2e ${e2e_cases[*]}"; else echo "$s"; fi
  done
  exit 0
fi

# One full run at a time on the machine: several at once stretch each other and miss Action deadlines. The lock is
# on a descriptor of this shell, so it ends with the run however that ends; stages do not inherit it.
if [ "$mode" = full ]; then
  lock="${CANTOR_CI_LOCK:-${XDG_CACHE_HOME:-$HOME/.cache}/cantor-dev/ci.lock}"
  mkdir -p "$(dirname "$lock")"
  exec 9>>"$lock"
  if ! python3 -I -c 'import fcntl; fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)' 2>/dev/null; then
    echo "waiting for the full CI of $(cat "$lock") to finish" >&2
    python3 -I -c 'import fcntl; fcntl.flock(9, fcntl.LOCK_EX)'
  fi
  echo "$ROOT (pid $$)" > "$lock"
fi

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
  "$@" 9>&-
  end="$(date +%s.%N)"
  awk -v a="$start" -v b="$end" -v n="${*#"$ROOT"/tools/}" 'BEGIN { printf "%8.1f  %s\n", b - a, n }' | tee -a "$stage_log"
}
run_stage() {
  case "$1" in
    reset) stage "$ROOT/tools/dev.sh" reset ;;
    build) stage "$ROOT/tools/dev.sh" build ;;
    check-packages) stage "$ROOT/tools/dev.sh" check-packages ;;
    public-types) stage python3 -I "$ROOT/tools/test/public_types_test.py" ;;
    api-report) stage python3 -I "$ROOT/tools/test/api_report_test.py" ;;
    api-check) stage python3 -I "$ROOT/tools/api/check.py" ;;
    compat) stage python3 -I "$ROOT/tools/test/compat_test.py" ;;
    e2e)
      if [ "$mode" = fast ]; then stage "$ROOT/tools/test/e2e.sh" "${e2e_cases[@]}"
      else stage "$ROOT/tools/test/e2e.sh"; fi ;;
    unit) stage "$ROOT/tools/dev.sh" test ;;
    containment)
      if [ "$(uname -s)" = Darwin ]; then stage python3 "$ROOT/tools/test/containment_death_test.py" "$ROOT"; fi ;;
    miniflare) stage "$ROOT/tools/test/miniflare_broker_test.sh" ;;
    # opt-in: needs docker and the Linux worker image (a few minutes)
    linux) stage "$ROOT/tools/test/linux_ci.sh" ;;
    package|launcher|interrupt|pool-args|engine-service|retained-pool|precompile|external-broker|volunteer|remote-store|remote-tree-pack|fn-action|concurrent-builds|codebase-snapshot|shared-store|python-app|merge-queue|fingerprint|source-edit)
      stage "$ROOT/tools/test/${1//-/_}_test.sh" ;;
    *) echo "CI FAILED: unknown stage $1" >&2; exit 1 ;;
  esac
}

# Run the process-heavy suites serially. Starting every UCM, launchd service and Docker suite at once
# can exhaust the host's startup capacity and turn Action deadlines into noisy host-load failures.
# (the stage list is read from descriptor 3, so that a stage cannot consume it through its standard input)
while IFS= read -r -u 3 s; do
  case "$selected" in *" $s "*) run_stage "$s" 3<&- ;; esac
done 3< <(printf '%s\n' "${ALL_STAGES[@]}")
cat "$stage_log"
rm -f "$stage_log"

# the stages start brokers, workers and servers: none of them may outlive its script
sleep 2
# (shells are left out: the command line of the shell that runs ci.sh, or of whoever started it, can mention these names)
leftover="$(ps -eo pid,comm,command | awk '$2 !~ /(^|\/)(zsh|bash|sh|dash|fish)$/' | grep -E "cantor-broker|cantor-worker|workerd|s3_test_server" | grep -F "$ROOT/" | grep -v grep || true)"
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
if [ "$mode" = fast ]; then echo "FAST CI OK (run tools/ci.sh before merging into main)"; else echo "CI OK"; fi
