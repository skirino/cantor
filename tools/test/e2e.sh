#!/usr/bin/env bash
# End-to-end tests: run the real executables against file trees stored under test/e2e/.
#
#   tools/test/e2e.sh              run every case
#   tools/test/e2e.sh hello-basic  run the named case(s)
#   E2E_JOBS=N tools/test/e2e.sh   run N cases at the same time (default 4; 1 = in order)
#   CANTOR_E2E_TIMEOUT=N        fail a foreground step after N seconds (default 600)
#   E2E_DIR=<dir>               take the cases from <dir> (relative to the repository) instead of test/e2e
#   UPDATE=1 tools/test/e2e.sh     rewrite expect.out from the actual output (review the diff!)
#
# A case may have a `requires` file, or the case is skipped. One requirement per line:
#   <command>   must exist;  env:NAME   must be set;  url:URL   must be reachable (curl -I).
# Layout (see test/e2e/README.md):
#   test/e2e/<case>/<NN-step>/remove          optional: paths (one per line, relative to the work directory) deleted before tree/ is copied
#   test/e2e/<case>/env                       optional: NAME=VALUE lines set for every step ($HOME, $RUN_ID expand); a CANTOR_STORE is removed afterwards
#   test/e2e/<case>/isolate-codebase          optional: use a private snapshot of the frontend codebase
#   test/e2e/<case>/<NN-step>/tree/...        files copied over the work directory before the step
#   test/e2e/<case>/<NN-step>/command         arguments of `cantor` (one line)
#   test/e2e/<case>/<NN-step>/cwd             optional: directory (relative to the work directory) to run in
#   test/e2e/<case>/<NN-step>/expect.out      exact stdout ($WORK stands for the work directory)
#   test/e2e/<case>/<NN-step>/expect.err      optional: lines that must appear in stderr
#   test/e2e/<case>/<NN-step>/expect.err-not optional: lines that must NOT appear in stderr
#   test/e2e/<case>/<NN-step>/expect.absent   optional: paths or globs (one per line, relative to the work directory) that must not exist
#   test/e2e/<case>/<NN-step>/expect.exit     optional: expected exit status (default 0)
#   test/e2e/<case>/<NN-step>/expect.executable optional: paths (one per line, relative to the work directory) that must be executable
#   test/e2e/<case>/<NN-step>/expect.files/   optional: files that must exist in the work directory with this content
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT/tools/lib/proc.sh"
# the steps use the resident engine, as users do
export CANTOR_ENGINE_IDLE_SECONDS="${CANTOR_ENGINE_IDLE_SECONDS:-30}"
# Steps expect the build to compile the BUILD.u files they have just written: an engine that compiles them
# ahead would sometimes get there first.
export CANTOR_PRECOMPILE_SECONDS=0
if [ -n "${CANTOR_E2E_BIN:-}" ]; then
  # an installed cantor (tools/package.sh): its launcher sets the rest up itself
  CANTOR="$CANTOR_E2E_BIN"
  E2E_CODEBASE_SOURCE="$(cd "$(dirname "$CANTOR_E2E_BIN")/../share/codebase" && pwd -P)"
else
  "$ROOT/tools/dev.sh" build >/dev/null
  DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
  export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
  CANTOR="$DEV/bin/cantor"
  # The frontend runs UCM against the dev codebase (it contains the cantor definitions).
  export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
  E2E_CODEBASE_SOURCE="$DEV/codebase"
  export CANTOR_LIB_DIR="$ROOT/packages"
  export CANTOR_UCM="$(command -v ucm || mise which ucm)"
  CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
  export CANTOR_UCM_RELEASE
fi

# the shell tool bundle is downloaded once per machine and taken from here afterwards
export CANTOR_FETCH_CACHE="${CANTOR_FETCH_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/cantor-dev/fetch}"

# A case whose `shell-tools` file says "seeded" gets a root BUILD.u with the bundle (unless it has its own)
# and a default store that already holds it: assembled once per run, and no part of what the case expects.
seed=""
seed_bundle() {
  seed="$(mktemp -d)"
  mkdir -p "$seed/repo"
  echo '# repo' >"$seed/repo/cantor.toml"
  cp "$ROOT/test/e2e/shell-tools.mise.lock" "$seed/repo/mise.lock"
  cp "$ROOT/test/e2e/shell-tools.BUILD.u" "$seed/repo/BUILD.u"
  # (without the resident engine, whose pool would outlive the run)
  (cd "$seed/repo" && env CANTOR_NO_RESIDENT=1 CANTOR_STORE="$seed/store" "$CANTOR" build //:shell-tools >"$seed/log" 2>&1) || { cat "$seed/log" >&2; exit 1; }
}
seeded() { [ -f "$1/shell-tools" ] && grep -qx seeded "$1/shell-tools"; }
# the default store of a repository that is no git work tree (docs/design/storage/local-store.md)
default_store() { printf '%s/.xdg-cache/cantor/store/%s' "$1" "$(printf 'cantor-store-v1\ndir\n%s' "$(cd "$1" && pwd -P)" | sha256sum | cut -d' ' -f1)"; }

CASES="$ROOT/${E2E_DIR:-test/e2e}"
if [ "$#" -gt 0 ]; then cases=("$@"); else cases=($(cd "$CASES" && ls -d */ | tr -d /)); fi

# elapsed seconds (GNU date): one line per case and per step, ranked at the end
now() { date +%s.%N; }
elapsed() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", b - a }'; }
timings="$(mktemp)"
e2e_start="$(now)"
fail() { echo "  FAIL: $1"; failures=$((failures + 1)); }

run_step() {
  local case_dir="$1" step="$2" work="$3"
  local sdir="$case_dir/$step"
  if [ -f "$sdir/remove" ]; then
    while IFS= read -r line; do
      case "$line" in
        "") ;;
        /*|*..*) fail "$step: remove: path must be relative and stay in the work directory: $line" ;;
        *) rm -rf "${work:?}/$line" ;;
      esac
    done < "$sdir/remove"
  fi
  if [ -d "$sdir/tree" ]; then
    # replace files (not overwrite): an existing file would keep its old mode
    (cd "$sdir/tree" && find . -type f) | while IFS= read -r f; do rm -f "$work/$f"; done
    cp -R "$sdir/tree/." "$work/"
  fi
  if seeded "$case_dir" && [ ! -e "$work/BUILD.u" ]; then
    cp "$ROOT/test/e2e/shell-tools.BUILD.u" "$work/BUILD.u"
    : >"$work/.e2e.own-root"
  fi
  if [ -f "$case_dir/shell-tools" ]; then
    local pins="$ROOT/test/e2e/shell-tools.mise.lock"
    if [ ! -e "$work/mise.lock" ]; then cp "$pins" "$work/mise.lock"
    elif ! grep -q 'robxu9/bash-static' "$work/mise.lock"; then sed -n '/^\[/,$p' "$pins" >> "$work/mise.lock"
    fi
  fi
  local out="$work/.e2e.out" err="$work/.e2e.err" code=0
  # optional case-level environment (the case's `env` file): NAME=VALUE lines, $HOME and $RUN_ID expand
  local envs=() codebase_env=()
  # the default store is in the user's cache: keep it with the case (a packaged run sets its own cache)
  if [ -z "${CANTOR_E2E_BIN:-}" ]; then envs+=("XDG_CACHE_HOME=$work/.xdg-cache"); fi
  if [ -n "${4:-}" ]; then codebase_env=("CANTOR_FRONTEND_CODEBASE=$4"); fi
  if [ -f "$case_dir/env" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] && envs+=("$(RUN_ID="$(basename "$work")" eval "echo \"$line\"")")
    done < "$case_dir/env"
  fi
  # shellcheck disable=SC2046
  local cwd="."
  if [ -f "$sdir/cwd" ]; then cwd="$(tr -d '[:space:]' < "$sdir/cwd")"; fi
  # `delay`: seconds to wait first, for a step that depends on the age of files (kept in whole seconds)
  if [ -f "$sdir/delay" ]; then sleep "$(tr -d '[:space:]' < "$sdir/delay")"; fi
  (cd "$work/$cwd" && run_limited "${CANTOR_E2E_TIMEOUT:-600}" env ${envs[@]+"${envs[@]}"} ${codebase_env[@]+"${codebase_env[@]}"} "$CANTOR" $(cat "$sdir/command")) >"$out" 2>"$err" || code=$?
  if [ "$code" -eq 124 ]; then printf 'cantor step timed out after %s seconds\n' "${CANTOR_E2E_TIMEOUT:-600}" >> "$err"; fi
  local actual
  # the packages of the shell tool bundle differ by platform and version: not part of what a case expects
  local hidden=(-e '/:shell-tools-conda-/d')
  if seeded "$case_dir"; then
    hidden+=(-e '/\/\/:shell-tools/d')
    if [ -e "$work/.e2e.own-root" ]; then hidden+=(-e '/^\[frontend\] [a-z]* *BUILD\.u$/d'); fi
  fi
  actual="$(sed -e "s|$work|\$WORK|g" "${hidden[@]}" "$out")"
  # `normalize`: sed -E expressions for what differs by platform or with the bundle's size
  if [ -f "$case_dir/normalize" ]; then actual="$(printf '%s' "$actual" | sed -E -f "$case_dir/normalize")"; fi

  local want_code=0
  if [ -f "$sdir/expect.exit" ]; then want_code="$(tr -d '[:space:]' < "$sdir/expect.exit")"; fi
  if [ "$code" -ne "$want_code" ]; then fail "$step: exit status $code, expected $want_code"; head -n 20 "$err" | sed "s/^/    | /" >&2; fi

  if [ -n "${UPDATE:-}" ]; then
    if [ -n "$actual" ]; then printf '%s\n' "$actual" > "$sdir/expect.out"; fi
  elif [ -f "$sdir/expect.out" ]; then
    if [ "$actual" != "$(cat "$sdir/expect.out")" ]; then
      fail "$step: stdout differs from expect.out"
      diff <(cat "$sdir/expect.out") <(echo "$actual") | sed 's/^/    /' >&2 || true
    fi
  elif [ -n "$actual" ]; then
    fail "$step: unexpected stdout (no expect.out)"
  fi

  if [ -f "$sdir/expect.err" ]; then
    while IFS= read -r line; do
      if [ -n "$line" ] && ! grep -qF -- "$line" "$err"; then
        fail "$step: stderr lacks: $line"
        sed "s/^/    | actual stderr: /" "$err" | head -20   # the cause of a flaky failure is lost otherwise (cantor-4coo)
      fi
    done < "$sdir/expect.err"
  fi

  if [ -f "$sdir/expect.err-not" ]; then
    while IFS= read -r line; do
      if [ -n "$line" ] && grep -qF -- "$line" "$err"; then fail "$step: stderr unexpectedly has: $line"; fi
    done < "$sdir/expect.err-not"
  fi

  if [ -f "$sdir/expect.executable" ]; then
    while IFS= read -r line; do
      if [ -n "$line" ] && [ ! -x "$work/$line" ]; then fail "$step: $line must be executable"; fi
    done < "$sdir/expect.executable"
  fi

  if [ -f "$sdir/expect.absent" ]; then
    while IFS= read -r line; do
      if [ -n "$line" ] && compgen -G "$work/$line" >/dev/null; then fail "$step: $line must not exist"; fi
    done < "$sdir/expect.absent"
  fi

  if [ -d "$sdir/expect.files" ]; then
    local f
    while IFS= read -r f; do
      if [ ! -f "$work/$f" ]; then fail "$step: missing file $f"
      elif ! cmp -s "$sdir/expect.files/$f" "$work/$f"; then fail "$step: content of $f differs"
      fi
    done < <(cd "$sdir/expect.files" && find . -type f | sed 's|^\./||')
  fi
}

# One case: its report goes to stdout, its failure count to $res/<case>.failures. `fail` counts into the
# local `failures` (bash scoping is dynamic), so cases can run as parallel jobs.
run_case() {
  local c="$1" failures=0
  case_dir="$CASES/$c"
  missing=""
  if [ -f "$case_dir/requires" ]; then
    while IFS= read -r cmd; do
      case "$cmd" in
        "") ;;
        env:*) envname="${cmd#env:}"; if [ -z "${!envname:-}" ]; then missing="$cmd"; fi ;;
        url:*) if ! curl -fsI -m 10 "${cmd#url:}" >/dev/null 2>&1; then missing="$cmd"; fi ;;
        *) if ! command -v "$cmd" >/dev/null 2>&1; then missing="$cmd"; fi ;;
      esac
    done < "$case_dir/requires"
  fi
  if [ -n "$missing" ]; then echo "case $c (skipped: needs $missing)"; return 0; fi
  echo "case $c"
  case_start="$(now)"
  work="$(cd "$(mktemp -d)" && pwd -P)"
  isolated_codebase=""
  if [ -f "$case_dir/isolate-codebase" ]; then
    isolated_codebase="$work/.frontend-codebase"
    "$ROOT/tools/codebase_snapshot.sh" "$E2E_CODEBASE_SOURCE" "$isolated_codebase"
  fi
  # `libs`: packages of this repository that the case uses as libraries of its own tree (rules/<name>)
  if [ -f "$case_dir/libs" ]; then
    mkdir -p "$work/rules"
    while IFS= read -r lib; do
      [ -n "$lib" ] && cp -R "$ROOT/packages/$lib" "$work/rules/"
    done < "$case_dir/libs"
  fi
  if [ -n "$seed" ] && seeded "$case_dir" && ! grep -qs '^CANTOR_STORE=' "$case_dir/env"; then
    mkdir -p "$(dirname "$(default_store "$work")")"
    cp -a --reflink=auto "$seed/store" "$(default_store "$work")"
  fi
  for step in $(cd "$case_dir" && ls -d [0-9]*/ | tr -d /); do
    step_start="$(now)"
    run_step "$case_dir" "$step" "$work" "$isolated_codebase"
    step_time="$(elapsed "$step_start" "$(now)")"
    echo "  $step (${step_time}s)"
    echo "step $step_time $c/$step" >> "$timings"
  done
  # the engines that the steps started (others exit when idle, see CANTOR_ENGINE_IDLE_SECONDS above)
  (cd "$work" && env XDG_CACHE_HOME="$work/.xdg-cache" "$CANTOR" engine kill) >/dev/null 2>&1 || true
  remove_tree "$work"
  case_time="$(elapsed "$case_start" "$(now)")"
  echo "  total ${case_time}s"
  echo "case $case_time $c" >> "$timings"
  # a case that puts the store outside the work directory (env: CANTOR_STORE=...) leaves it for us to remove
  if [ -f "$case_dir/env" ]; then
    while IFS= read -r line; do
      case "$line" in CANTOR_STORE=*) remove_tree "$(RUN_ID="$(basename "$work")" eval "echo \"${line#CANTOR_STORE=}\"")" ;; esac
    done < "$case_dir/env"
  fi
  echo "$failures" > "$res/$c.failures"
}

for c in "${cases[@]}"; do
  if [ ! -d "$CASES/$c" ]; then echo "no such case: $c" >&2; exit 2; fi
done
# E2E_JOBS cases run at the same time (each has its own work directory and store); the report of a case is
# printed when it has finished, so with more than one job the order of the cases varies.
jobs_max="${E2E_JOBS:-4}"
if [ -z "${CANTOR_E2E_BIN:-}" ]; then
  for c in "${cases[@]}"; do
    if seeded "$CASES/$c"; then seed_bundle; break; fi
  done
fi
res="$(mktemp -d)"
for c in "${cases[@]}"; do
  while [ "$(jobs -rp | wc -l)" -ge "$jobs_max" ]; do wait -n || true; done
  (
    # not `run_case || ...`: that would switch `set -e` off inside it. A case that dies still shows its log.
    trap 'rc=$?; cat "$res/$c.log"; [ "$rc" -eq 0 ] || { echo "  FAIL: case $c stopped with status $rc"; echo 1 > "$res/$c.failures"; }' EXIT
    run_case "$c" > "$res/$c.log" 2>&1
  ) &
done
wait
failures=0
for f in "$res"/*.failures; do [ -e "$f" ] && failures=$((failures + $(cat "$f"))); done
rm -rf "$res"
if [ -n "$seed" ]; then chmod -R u+w "$seed" && rm -rf "$seed"; fi

echo "slowest cases (seconds):"
{ grep '^case ' "$timings" || true; } | sort -k2 -n -r | head -10 | awk '{ printf "  %8s  %s\n", $2, $3 }'
echo "slowest steps (seconds):"
{ grep '^step ' "$timings" || true; } | sort -k2 -n -r | head -10 | awk '{ printf "  %8s  %s\n", $2, $3 }'
echo "total: $(elapsed "$e2e_start" "$(now)")s"
rm -f "$timings"

if [ "$failures" -ne 0 ]; then echo "E2E FAILED ($failures)" >&2; exit 1; fi
echo "E2E OK"
