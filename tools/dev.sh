#!/usr/bin/env bash
# Dev workflow for the cantor-build Unison project.
#   tools/dev.sh setup   create the dev codebase (once)
#   tools/dev.sh reset   delete and recreate the dev codebase (packages/*/*.u is the source of truth)
#   tools/dev.sh sync    load the engine's packages in dependency order, then test/unit/*.u, into the codebase
#                        (CANTOR_NO_TESTS=1: the packages only)
#   tools/dev.sh check-packages   compile each package with only its dependencies
#   tools/dev.sh test    sync, then run all tests (cantor.tests.*)
#   tools/dev.sh build   sync, then bundle cantor and cantor-worker into .cantor-dev/bin
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
CB="$DEV/codebase"
PROJECT="cantor"
BRANCH="main"

# ucm comes from mise (mise.toml pins the Unison version).
if command -v ucm >/dev/null 2>&1; then
  UCM=(ucm)
else
  UCM=(mise exec -- ucm)
fi

# Capture the runtime identity at build time; workers must not rediscover UCM from PATH when they execute.
ucm_release() {
  local release
  release="$("${UCM[@]}" version 2>/dev/null | sed -n 's/^ucm version: \([^ ]*\).*/\1/p')"
  case "$release" in
    ""|*[[:space:],]*) echo "dev.sh: cannot determine a valid UCM release from '${UCM[*]} version'" >&2; return 1 ;;
  esac
  printf '%s\n' "$release"
}

write_ucm_release() {
  printf '%s\n' "$CANTOR_UCM_RELEASE" > "$DEV/bin/.ucm-release.tmp.$$"
  mv -f "$DEV/bin/.ucm-release.tmp.$$" "$DEV/bin/.ucm-release"
}

# The sources of the packages, dependencies first.
package_files() {
  local listed
  listed="$(python3 -I "$ROOT/tools/packages.py" files)" || return 1
  printf '%s\n' "$listed"
}

# Guard against hung transcripts (e.g. a test that blocks on a pipe) with the shared process-tree runner.
source "$ROOT/tools/lib/proc.sh"

strip_ansi() { sed 's/\x1b\[[0-9;]*m//g'; }

# Runs a transcript against the dev codebase; fails if UCM reports a failed stanza.
run_transcript() {
  local md="$1" cb="${2:-$CB}" rc=0 attempt=1
  local out="${md%.md}.output.md"
  local errfile="${md%.md}.stderr"
  while true; do
    # a stale output must never be taken for the result of this run (a killed or timed-out ucm writes nothing)
    rm -f "$out"
    rc=0
    (cd "$ROOT" && run_limited "${CANTOR_TIMEOUT:-600}" "${UCM[@]}" -C "$cb" transcript.in-place "$md" >/dev/null 2>"$errfile") || rc=$?
    if [ "$rc" -ne 0 ] && [ ! -s "$out" ] && [ "$attempt" -lt 20 ] && grep -q "Unable to acquire lock file:.*credentials.json.lock" "$errfile"; then
      # Concurrent UCM processes can contend for this startup-only lock; do not retry a transcript failure.
      sleep "$(awk -v n="$attempt" 'BEGIN { printf "%.2f", n * 0.25 }')"
      attempt=$((attempt + 1))
    else
      break
    fi
  done
  if [ ! -s "$out" ]; then
    echo "ucm did not run the transcript $md (exit $rc$( [ "$rc" -eq 124 ] && echo ", timed out"))" >&2
    strip_ansi < "$errfile" | tail -n 15 >&2
    return 1
  fi
  if grep -q "The transcript failed" "$out"; then
    strip_ansi < "$out" | sed -n '/The transcript failed/,$p' >&2
    return 1
  fi
}

# A codebase with the project created and @unison/base installed. Creating it needs the network and
# takes a while, so it is kept (shared by all worktrees) and copied by setup/reset. It is keyed by the
# UCM version; delete it to pick up a newer @unison/base.
# The Share libraries of the codebase, pinned. Base is installed as lib.base, the name the sources use: not by
# `project.create`, which takes whatever release is the latest. The sources refer to lib.unison_json_<version>
# with the dots as underscores: change them together with JSON_RELEASE. The template is keyed by both.
BASE_RELEASE="9.0.0"
JSON_RELEASE="1.4.2"

template_dir() {
  local v
  v="$("${UCM[@]}" version 2>/dev/null | tr -c 'A-Za-z0-9.\n' '_' | head -1)"
  echo "${CANTOR_DEV_TEMPLATE:-${XDG_CACHE_HOME:-$HOME/.cache}/cantor-build/template-${v:-unknown}-base${BASE_RELEASE}-json${JSON_RELEASE}}"
}

make_template() {
  local tpl="$1" tmp
  tmp="$tpl.tmp.$$"
  rm -rf "$tmp"; mkdir -p "$(dirname "$tpl")" "$tmp"
  local CB="$tmp/codebase"
  local md="$tmp/setup.md"
  cat > "$md" <<EOT
\`\`\`ucm
scratch/main> project.create-empty $PROJECT
$PROJECT/$BRANCH> lib.install @unison/base/releases/$BASE_RELEASE
$PROJECT/$BRANCH> move.namespace lib.unison_base_${BASE_RELEASE//./_} lib.base
$PROJECT/$BRANCH> lib.install @unison/json/releases/$JSON_RELEASE
\`\`\`
EOT
  if run_transcript "$md"; then
    rm -rf "$tpl"; mv "$tmp" "$tpl"
  else
    rm -rf "$tmp"; return 1
  fi
}

cmd_setup() {
  mkdir -p "$DEV"
  if [ -d "$CB" ]; then echo "codebase exists: $CB"; return; fi
  local tpl
  tpl="$(template_dir)"
  if [ ! -d "$tpl/codebase" ]; then make_template "$tpl"; fi
  cp -R "$tpl/codebase" "$CB"
  echo "created codebase: $CB"
}

# Snapshots of the codebase, keyed by the hash of the template and of the files loaded so far: a sync
# restores the longest prefix that is cached and loads only the rest. The files are loaded in order, so a
# snapshot after file k is exactly what a full load up to k would leave (a clean slate in content).
# Checkpoints: every 8 files, after the last package file (that is what a package without tests needs) and at the end.
SYNC_CACHE="${CANTOR_SYNC_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/cantor-dev/sync}"
SYNC_CACHE_KEEP="${CANTOR_SYNC_CACHE_KEEP:-40}"

# What the codebase was loaded from: a copy of every file in $DEV/loaded and their names in order in its "files".
# It is removed while the codebase changes, so an interrupted load is followed by a full one.
LOADED="$DEV/loaded"
# Present when the codebase was updated in place: it can differ from a clean load (see incremental_load).
DIRTY="$DEV/incremental"

record_loaded() {
  rm -rf "$LOADED.tmp"; mkdir -p "$LOADED.tmp"
  local f
  for f in "$@"; do
    cp "$f" "$LOADED.tmp/$(load_name "$f")"
    load_name "$f" >> "$LOADED.tmp/files"
  done
  template_dir > "$LOADED.tmp/template"
  rm -rf "$LOADED"; mv "$LOADED.tmp" "$LOADED"
}

# (packages can have files of the same name, so a copy is named after its directory as well)
load_name() { echo "$(basename "$(dirname "$1")")-$(basename "$1")"; }

# The first word of every line that starts in the first column (after `unique type` and the like): a superset of
# the names that a file defines.
heads() {
  sed -nE 's/^(unique(\[[^]]*\])? +|structural +)?(type +|ability +)?([^ \t:=|{}-][^ \t:=]*).*/\4/p' "$1" | LC_ALL=C sort -u
}

# The type and ability declarations of a file.
declarations() {
  awk '/^[ \t]*(--.*)?$/ { next } /^[^ \t]/ { on = /^((unique(\[[^]]*\])?|structural) +)?(type|ability) / } on' "$1"
}

# Loads only the changed files into the codebase as it is; UCM's `update` carries a change to the dependents,
# including those of later files. Fails, so that the caller does a full load, when that may not give what a full
# load gives: a file or a definition is gone, a type or ability changed, or UCM rejects the update. A clean load
# can still differ (a new name that makes a short name in an unchanged file ambiguous): the full CI resets.
incremental_load() {
  [ "${CANTOR_SYNC_INCREMENTAL:-1}" = 1 ] && [ -d "$CB" ] && [ -f "$LOADED/files" ] || return 1
  [ "$(cat "$LOADED/template")" = "$(template_dir)" ] || return 1
  local f name old names=" "
  for f in "$@"; do names+="$(load_name "$f") "; done
  while IFS= read -r name; do
    case "$names" in *" $name "*) ;; *) return 1 ;; esac
  done < "$LOADED/files"
  local -a changed=()
  for f in "$@"; do
    old="$LOADED/$(load_name "$f")"
    if [ -f "$old" ]; then
      if cmp -s "$old" "$f"; then continue; fi
      [ -z "$(LC_ALL=C comm -23 <(heads "$old") <(heads "$f"))" ] || return 1
      cmp -s <(declarations "$old") <(declarations "$f") || return 1
    fi
    changed+=("$f")
  done
  local md="$DEV/sync.md"
  rm -rf "$DEV/load"; mkdir -p "$DEV/load"
  {
    echo '```ucm'
    for f in ${changed[@]+"${changed[@]}"}; do
      cp "$f" "$DEV/load/$(load_name "$f")"
      echo "$PROJECT/$BRANCH> load $DEV/load/$(load_name "$f")"
      echo "$PROJECT/$BRANCH> update"
    done
    echo '```'
  } > "$md"
  rm -rf "$LOADED"
  if [ "${#changed[@]}" -gt 0 ]; then
    : > "$DIRTY"
    run_transcript "$md" 2>"$DEV/incremental.log" || return 1
  fi
  echo "sync: updated in place from ${#changed[@]} changed files" >&2
  record_loaded "$@"
}

cmd_sync_load() {
  local tpl key
  tpl="$(template_dir)"; key="$(basename "$tpl")"
  # UCM may rewrite (or even delete) a file it loads when the file redefines names that other
  # definitions depend on. Load copies, so the sources are never touched.
  rm -rf "$DEV/load"; mkdir -p "$DEV/load"
  local listed
  listed="$(package_files)" || return 1
  local -a files=() copies=()
  local f
  while IFS= read -r f; do files+=("$f"); done <<<"$listed"
  local nsrc=${#files[@]}
  if [ -z "${CANTOR_NO_TESTS:-}" ]; then files+=("$ROOT"/test/unit/*.u); fi
  local -a files_in_order=("${files[@]}")
  if incremental_load "${files_in_order[@]}"; then return 0; fi
  [ -d "$CB" ] || cmd_setup
  rm -rf "$LOADED" "$DEV/load"; rm -f "$DIRTY"; mkdir -p "$DEV/load"
  local n=${#files[@]} i
  for ((i = 0; i < n; i++)); do
    copies[i]="$DEV/load/$(load_name "${files[i]}")"
    cp "${files[i]}" "${copies[i]}"
  done
  # hashes[k] = the key of the codebase after the first k files
  local -a hashes=()
  # (the "v2" salt retired the snapshots that an earlier dev.sh could have saved after a killed ucm)
  hashes[0]="$(echo "$key v2" | sha256sum | cut -d' ' -f1)"
  for ((i = 1; i <= n; i++)); do
    hashes[i]="$( { echo "${hashes[i-1]}"; echo "${files[i-1]#"$ROOT"/}"; cat "${files[i-1]}"; } | sha256sum | cut -d' ' -f1)"
  done
  mkdir -p "$SYNC_CACHE"
  local start=0
  for ((i = n; i >= 1; i--)); do
    if [ -d "$SYNC_CACHE/${hashes[i]}" ]; then start=$i; break; fi
  done
  rm -rf "$CB"
  if [ "$start" -gt 0 ]; then
    cp -R "$SYNC_CACHE/${hashes[start]}" "$CB"
    touch "$SYNC_CACHE/${hashes[start]}"
    echo "sync: restored the snapshot after $start of $n files" >&2
  else
    cmd_setup >/dev/null
  fi
  local end md="$DEV/sync.md"
  while [ "$start" -lt "$n" ]; do
    end=$((start + 8)); end=$((end - end % 8))
    if [ "$start" -lt "$nsrc" ] && [ "$end" -gt "$nsrc" ]; then end=$nsrc; fi
    if [ "$end" -gt "$n" ]; then end=$n; fi
    {
      echo '```ucm'
      for ((i = start; i < end; i++)); do
        echo "$PROJECT/$BRANCH> load ${copies[i]}"
        echo "$PROJECT/$BRANCH> update"
      done
      echo '```'
    } > "$md"
    if ! run_transcript "$md"; then
      echo "sync failed in the files $((start + 1))..$end of $n (nothing is cached for them)" >&2
      return 1
    fi
    # every `update` of the segment must have been applied: a snapshot is only saved for a complete segment
    applied="$(strip_ansi < "${md%.md}.output.md" | grep -c '^ *Done\.$' || true)"
    if [ "$applied" -ne $((end - start)) ]; then
      echo "sync: $applied of $((end - start)) updates were applied in the files $((start + 1))..$end (nothing is cached for them)" >&2
      return 1
    fi
    if [ ! -d "$SYNC_CACHE/${hashes[end]}" ]; then
      rm -rf "$SYNC_CACHE/.tmp-$$"
      cp -R "$CB" "$SYNC_CACHE/.tmp-$$"
      rm -f "$SYNC_CACHE/.tmp-$$/.unison/v2/unison.lockfile"
      mv "$SYNC_CACHE/.tmp-$$" "$SYNC_CACHE/${hashes[end]}"
    fi
    start=$end
  done
  record_loaded "${files[@]}"
  # keep the newest snapshots only
  (cd "$SYNC_CACHE" && ls -t | tail -n +$((SYNC_CACHE_KEEP + 1)) | xargs -r rm -rf)
}

# Seconds of the suites that take 2 or more (measured serially, 2026-12-24); the others count 1. Only used to
# balance the jobs.
suite_weight() {
  case "$1" in
    cantor.tests.fnAction) echo 31 ;;
    cantor.tests.macosContainment) echo 16 ;;
    cantor.tests.brokerFailures|cantor.tests.macosFunctionContainment) echo 15 ;;
    cantor.tests.fetchCancellation) echo 12 ;;
    cantor.tests.brokerSharing) echo 11 ;;
    cantor.tests.worker) echo 9 ;;
    cantor.tests.workerEarlyExecution|cantor.tests.engineParallel|cantor.tests.expansion|cantor.tests.testrun) echo 6 ;;
    cantor.tests.broker|cantor.tests.acache|cantor.tests.engine) echo 5 ;;
    cantor.tests.sandbox) echo 4 ;;
    cantor.tests.engineAliases) echo 3 ;;
    cantor.tests.mode|cantor.tests.engineErrors|cantor.tests.engineEarlyLocalWorkers|cantor.tests.treeAction) echo 2 ;;
    cantor.tests.snapshot|cantor.tests.engineKeepGoing|cantor.tests.brokerAuth) echo 2 ;;
    *) echo 1 ;;
  esac
}

# The suites run in CANTOR_TEST_JOBS (default 4) UCM processes at the same time, each on its own copy of
# the codebase (UCM locks a codebase), and the suites are spread over the jobs by weight.
# report_stopped_suite <job> <suite of the job>...
report_stopped_suite() {
  local job="$1" marks=0
  shift
  if [ -f "$DEV/test-$job.progress" ]; then marks="$(wc -c < "$DEV/test-$job.progress")"; fi
  if [ "$marks" -ge 1 ] && [ "$marks" -le "$#" ]; then
    echo "test job $job stopped in ${!marks} (suite $((marks)) of $#)" >&2
  else
    echo "test job $job stopped before its first suite" >&2
  fi
}

cmd_test() {
  cmd_build >/dev/null
  export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
  export CANTOR_TEST_CONTAINMENT_FIXTURE="$DEV/test-bin/containment-fixture"
  export CANTOR_TEST_FUNCTION_FIXTURE="$DEV/bin/cantor-function-fixture"
  local jobs="${CANTOR_TEST_JOBS:-4}" t i best
  local tests
  tests=$(grep -ho '^cantor\.tests\.[A-Za-z0-9_.]*' "$ROOT"/test/unit/*.u | sort -u)
  local -a load=() lists=()
  for ((i = 0; i < jobs; i++)); do load[i]=0; lists[i]=""; done
  # heaviest first, each to the job with the least load so far
  for t in $(for t in $tests; do echo "$(suite_weight "$t") $t"; done | sort -rn | cut -d' ' -f2); do
    best=0
    for ((i = 1; i < jobs; i++)); do if [ "${load[i]}" -lt "${load[best]}" ]; then best=$i; fi; done
    load[best]=$((load[best] + $(suite_weight "$t")))
    # every other job runs lightest first, so that the heaviest suites do not all start at once
    if ((best % 2)); then lists[best]="$t ${lists[best]}"; else lists[best]="${lists[best]} $t"; fi
  done
  local pids=() failed=0
  for ((i = 0; i < jobs; i++)); do
    [ -n "${lists[i]}" ] || continue
    local md="$DEV/test-$i.md" cb="$DEV/test-codebase-$i"
    rm -rf "$cb"; cp -R "$CB" "$cb"; rm -f "$cb/.unison/v2/unison.lockfile"
    {
      echo '```ucm'
      for t in ${lists[i]}; do
        echo "$PROJECT/$BRANCH> run cantor.test.progressMark"
        echo "$PROJECT/$BRANCH> io.test $t"
      done
      echo '```'
    } > "$md"
    rm -f "$DEV/test-$i.progress"
    (
      export CANTOR_TEST_PROGRESS="$DEV/test-$i.progress"
      run_transcript "$md" "$cb" || { report_stopped_suite "$i" ${lists[i]}; exit 1; }
    ) &
    pids+=($!)
  done
  for p in "${pids[@]}"; do wait "$p" || failed=1; done
  local out
  for ((i = 0; i < jobs; i++)); do
    out="$DEV/test-$i.output.md"
    [ -f "$out" ] || continue
    strip_ansi < "$out" | grep -E "◉|✗|✅|🚫|test\(s\)" || true
    if strip_ansi < "$out" | grep -qE "✗|🚫"; then failed=1; fi
    rm -rf "$DEV/test-codebase-$i"
  done
  if [ "$failed" -ne 0 ]; then
    echo "TESTS FAILED" >&2
    return 1
  fi
}

# Loading every file into UCM takes a long time, so a stamp of the loaded files (and of whether the tests
# are included) lets a sync of an unchanged tree be skipped; reset and a failed sync remove it.
cmd_sync() {
  local want stamp="$DEV/synced" listed
  listed="$(package_files)" || return 1
  local -a files=()
  local f
  while IFS= read -r f; do files+=("$f"); done <<<"$listed"
  if [ -z "${CANTOR_NO_TESTS:-}" ]; then files+=("$ROOT"/test/unit/*.u); fi
  want="$(cat "${files[@]}" | sha256sum | cut -d' ' -f1)-${CANTOR_NO_TESTS:-tests}"
  if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ] && [ ! -e "$DEV/sync-failed" ] && [ -d "$CB" ]; then
    return 0
  fi
  rm -f "$stamp"
  # two syncs in one dev directory would overwrite each other's copies of the files and transcripts: take a lock
  local lock="$DEV/sync.lock" waited=0
  mkdir -p "$DEV"
  until mkdir "$lock" 2>/dev/null; do
    if [ -f "$lock/pid" ] && ! kill -0 "$(cat "$lock/pid")" 2>/dev/null; then rm -rf "$lock"; continue; fi
    sleep 1; waited=$((waited + 1))
    if [ "$waited" -ge 1800 ]; then echo "dev.sh: another sync holds $lock" >&2; return 1; fi
  done
  echo $$ > "$lock/pid"
  # (another sync may have finished the same work while we waited)
  if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ] && [ -d "$CB" ]; then rm -rf "$lock"; return 0; fi
  local rc=0
  cmd_sync_load || rc=$?
  rm -rf "$lock"
  [ "$rc" -eq 0 ] || return "$rc"
  echo "$want" > "$stamp"
}

# Bundles shared by every dev directory: package.sh builds in a fresh one and reset forgets the stamp,
# and both would otherwise bundle unchanged sources again.
BUNDLE_CACHE="${CANTOR_BUNDLE_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/cantor-dev/bundles}"
BUNDLE_CACHE_KEEP="${CANTOR_BUNDLE_CACHE_KEEP:-10}"

# bundle <file in $DEV/bin> <entry point> <cache key>
bundle() {
  local name="$1" entry="$2" cached="$BUNDLE_CACHE/$3/$1" out="$DEV/bin/$1"
  if [ -f "$cached" ]; then
    cp "$cached" "$out.tmp.$$"
    chmod +x "$out.tmp.$$"
    mv -f "$out.tmp.$$" "$out"
    touch "$BUNDLE_CACHE/$3"
    echo "built: $out (cached bundle)"
    return 0
  fi
  (cd "$ROOT" && "${UCM[@]}" -C "$CB" bundle "$PROJECT/$BRANCH:$entry" "$out" >/dev/null)
  # the cache is shared with clean builds (the full CI): nothing from a codebase updated in place goes into it
  if [ ! -e "$DIRTY" ]; then
    mkdir -p "$BUNDLE_CACHE/$3"
    cp "$out" "$cached.tmp.$$"
    mv -f "$cached.tmp.$$" "$cached"
  fi
  echo "built: $out"
}

# The bundles depend on the package sources only (not on test/), on the UCM release and on the pinned libraries, and
# `ucm bundle` takes about 40 s each, so a stamp lets the many scripts that call `dev.sh build` skip it.
cmd_build() {
  cmd_sync
  CANTOR_UCM_RELEASE="$(ucm_release)"
  export CANTOR_UCM_RELEASE
  mkdir -p "$DEV/bin"
  if [ "$(uname -s)" = Darwin ]; then
    for helper in cantor-containment cantor-supervisor; do
      source="$ROOT/tools/macos/proc_manage/${helper//-/_}.c"
      output="$DEV/bin/$helper.tmp.$$"
      libraries=()
      [ "$helper" != cantor-containment ] || libraries=(-lbsm)
      clang -Wall -Wextra -Werror -O2 "$source" "${libraries[@]}" -o "$output"
      mv -f "$output" "$DEV/bin/$helper"
    done
    mkdir -p "$DEV/test-bin"
    clang -Wall -Wextra -Werror -O2 "$ROOT/test/native/containment_fixture.c" -o "$DEV/test-bin/containment-fixture.tmp.$$"
    mv -f "$DEV/test-bin/containment-fixture.tmp.$$" "$DEV/test-bin/containment-fixture"
    clang -Wall -Wextra -Werror -O2 "$ROOT/test/native/containment_function_fixture.c" -o "$DEV/bin/cantor-function-fixture.tmp.$$"
    mv -f "$DEV/bin/cantor-function-fixture.tmp.$$" "$DEV/bin/cantor-function-fixture"
  fi
  # not rewritten when it is the same: scripts that run in parallel execute this file while they call build
  if ! cmp -s "$ROOT/tools/cantor-launcher.sh" "$DEV/bin/cantor"; then
    cp "$ROOT/tools/cantor-launcher.sh" "$DEV/bin/cantor"
    chmod +x "$DEV/bin/cantor"
  fi
  local stamp="$DEV/bin/.built" want
  local listed
  listed="$(package_files)" || return 1
  local -a files=()
  local f
  while IFS= read -r f; do files+=("$f"); done <<<"$listed"
  want="$(cat "${files[@]}" | sha256sum | cut -d' ' -f1)-ucm=$CANTOR_UCM_RELEASE"
  if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ] && [ -x "$DEV/bin/cantor-bin" ] && [ -f "$DEV/bin/cantor-bin.sha256" ] && [ -x "$DEV/bin/cantor-client" ] && [ -x "$DEV/bin/cantor-worker" ] && [ -x "$DEV/bin/cantor-broker" ]; then
    write_ucm_release
    echo "built: $DEV/bin (up to date)"
    return 0
  fi
  rm -f "$stamp"
  local key
  key="$(basename "$(template_dir)")-$(printf '%s' "$want" | sha256sum | cut -d' ' -f1)"
  rm -f "$DEV/bin/cantor-bin.sha256"
  bundle cantor-bin cantor.internal.main "$key"
  # part of the key of a resident engine, so that a command does not hash the whole executable
  sha256sum "$DEV/bin/cantor-bin" | cut -d' ' -f1 >"$DEV/bin/cantor-bin.sha256.tmp.$$"
  mv -f "$DEV/bin/cantor-bin.sha256.tmp.$$" "$DEV/bin/cantor-bin.sha256"
  bundle cantor-client cantor.internal.client.main "$key"
  if grep -q '^cantor\.internal\.broker\.main' "${files[@]}" 2>/dev/null; then
    bundle cantor-broker cantor.internal.broker.main "$key"
  fi
  if grep -q '^cantor\.internal\.worker\.main' "${files[@]}" 2>/dev/null; then
    bundle cantor-worker cantor.internal.worker.main "$key"
  fi
  (cd "$BUNDLE_CACHE" && ls -t | tail -n +$((BUNDLE_CACHE_KEEP + 1)) | xargs -r rm -rf)
  write_ucm_release
  echo "$want" > "$stamp"
}

cmd_reset() {
  # The dev codebase is derived state (the sources are the source of truth); recreate it from scratch.
  rm -f "$DEV/sync-failed" "$DEV/bin/.built" "$DEV/synced" "$DIRTY"
  rm -rf "$LOADED"
  [ -n "$CB" ] && rm -rf "$CB"
  cmd_setup
}

# Each package compiled where only its dependencies exist: a reference to anything else fails.
cmd_check_packages() {
  mkdir -p "$DEV"
  local tpl cb="$DEV/pkg-codebase" md="$DEV/pkg-check.md"
  tpl="$(template_dir)"
  if [ ! -d "$tpl/codebase" ]; then make_template "$tpl"; fi
  python3 -I "$ROOT/tools/packages.py" transcript > "$md" || return 1
  # a success is remembered for exactly these commands, sources and libraries, in any worktree
  local key stamp
  key="$({ basename "$tpl"; sed "s|$ROOT/||g" "$md"; (cd "$ROOT" && find packages -type f \( -name '*.u' -o -name package.toml \) | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(git hash-object "$f")"; done); } | git hash-object --stdin)" || return 1
  stamp="${XDG_CACHE_HOME:-$HOME/.cache}/cantor-build/packages-ok/$key"
  if [ -f "$stamp" ]; then echo "PACKAGE CHECK OK (unchanged)"; return 0; fi
  rm -rf "$cb"; cp -R "$tpl/codebase" "$cb"
  # one transcript compiles every package from scratch: minutes on a loaded host
  CANTOR_TIMEOUT="${CANTOR_TIMEOUT:-1800}" run_transcript "$md" "$cb" || { echo "PACKAGE CHECK FAILED" >&2; return 1; }
  if strip_ansi < "${md%.md}.output.md" | grep -qE "✗|🚫"; then echo "PACKAGE CHECK FAILED: a package test" >&2; return 1; fi
  rm -rf "$cb"
  mkdir -p "$(dirname "$stamp")" && : > "$stamp"
  echo "PACKAGE CHECK OK"
}

case "${1:-}" in
  reset) cmd_reset ;;
  setup) cmd_setup ;;
  sync)  cmd_sync ;;
  test)  cmd_test ;;
  build) cmd_build ;;
  check-packages) cmd_check_packages ;;
  *) echo "usage: $0 {setup|reset|sync|test|build|check-packages}" >&2; exit 2 ;;
esac
