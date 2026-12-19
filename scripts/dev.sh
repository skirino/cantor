#!/usr/bin/env bash
# Dev workflow for the cantor-build Unison project.
#   scripts/dev.sh setup   create the dev codebase (once)
#   scripts/dev.sh reset   delete and recreate the dev codebase (src/*.u is the source of truth)
#   scripts/dev.sh sync    load src/*.u, then test/*.u, into the codebase (CANTOR_NO_TESTS=1: src/ only)
#   scripts/dev.sh test    sync, then run all tests (cantor.tests.*)
#   scripts/dev.sh build   sync, then bundle cantor and cantor-worker into .cantor-dev/bin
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

# Guard against hung transcripts (e.g. a test that blocks on a pipe).
if command -v timeout >/dev/null 2>&1; then TMO=(timeout "${CANTOR_TIMEOUT:-600}"); else TMO=(); fi

strip_ansi() { sed 's/\x1b\[[0-9;]*m//g'; }

# Runs a transcript against the dev codebase; fails if UCM reports a failed stanza.
run_transcript() {
  local md="$1" cb="${2:-$CB}"
  (cd "$ROOT" && "${TMO[@]}" "${UCM[@]}" -C "$cb" transcript.in-place "$md" >/dev/null 2>&1) || true
  local out="${md%.md}.output.md"
  if grep -q "The transcript failed" "$out"; then
    strip_ansi < "$out" | sed -n '/The transcript failed/,$p' >&2
    return 1
  fi
}

# A codebase with the project created and @unison/base installed. Creating it needs the network and
# takes a while, so it is kept (shared by all worktrees) and copied by setup/reset. It is keyed by the
# UCM version; delete it to pick up a newer @unison/base.
template_dir() {
  local v
  v="$("${UCM[@]}" version 2>/dev/null | tr -c 'A-Za-z0-9.\n' '_' | head -1)"
  echo "${CANTOR_DEV_TEMPLATE:-${XDG_CACHE_HOME:-$HOME/.cache}/cantor-build/template-${v:-unknown}}"
}

make_template() {
  local tpl="$1" tmp
  tmp="$tpl.tmp.$$"
  rm -rf "$tmp"; mkdir -p "$(dirname "$tpl")" "$tmp"
  local CB="$tmp/codebase"
  local md="$tmp/setup.md"
  cat > "$md" <<EOT
\`\`\`ucm
scratch/main> project.create $PROJECT
$PROJECT/$BRANCH> lib.install @unison/base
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

cmd_sync_load() {
  # After a failed sync the codebase is half-updated, and the next sync on top of it fails with a
  # misleading message ("Your scratch file has edits to lib.base...Map.insert") even when the source
  # is fixed. So a failed sync leaves a marker and the next sync starts from a fresh codebase.
  if [ -e "$DEV/sync-failed" ]; then
    echo "the previous sync failed: starting from a fresh codebase" >&2
    cmd_reset
  fi
  [ -d "$CB" ] || cmd_setup
  local md="$DEV/sync.md"
  # UCM may rewrite (or even delete) a file it loads when the file redefines names that other
  # definitions depend on. Load copies, so src/ is never touched.
  rm -rf "$DEV/load"; mkdir -p "$DEV/load"
  local files=("$ROOT"/src/*.u)
  if [ -z "${CANTOR_NO_TESTS:-}" ]; then files+=("$ROOT"/test/*.u); fi
  cp "${files[@]}" "$DEV/load/"
  {
    echo '```ucm'
    for f in "${files[@]}"; do
      echo "$PROJECT/$BRANCH> load $DEV/load/$(basename "$f")"
      echo "$PROJECT/$BRANCH> update"
    done
    echo '```'
  } > "$md"
  if ! run_transcript "$md"; then
    # "existing definitions would no longer typecheck": the old definitions of the codebase use a
    # signature that changed. The files are loaded in order, so the codebase must start fresh:
    # reset and load again (this failure is always a stale state, never a source error).
    if grep -q "would no longer typecheck" "${md%.md}.output.md" 2>/dev/null; then
      echo "a signature changed; loading again into a fresh codebase" >&2
      cmd_reset
      if run_transcript "$md"; then return 0; fi
    fi
    # Any other failure may leave a half-updated codebase; the marker makes the next sync start clean
    # (retrying here would double the wait for every genuine error).
    touch "$DEV/sync-failed"
    echo "sync failed (the next sync starts from a fresh codebase)" >&2
    return 1
  fi
}

# Rough seconds of the suites that are slow (measured); the others count 1. Only used to balance the jobs.
suite_weight() {
  case "$1" in
    cantor.tests.brokerSharing) echo 17 ;;
    cantor.tests.brokerFailures|cantor.tests.engineParallel) echo 9 ;;
    cantor.tests.broker) echo 6 ;;
    cantor.tests.sandbox|cantor.tests.worker|cantor.tests.brokerAuth) echo 3 ;;
    *) echo 2 ;;
  esac
}

# The suites run in CANTOR_TEST_JOBS (default 4) UCM processes at the same time, each on its own copy of
# the codebase (UCM locks a codebase), and the suites are spread over the jobs by weight.
cmd_test() {
  cmd_build >/dev/null
  export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
  local jobs="${CANTOR_TEST_JOBS:-4}" t i best
  local tests
  tests=$(grep -ho '^cantor\.tests\.[A-Za-z0-9_.]*' "$ROOT"/test/*.u | sort -u)
  local -a load=() lists=()
  for ((i = 0; i < jobs; i++)); do load[i]=0; lists[i]=""; done
  # heaviest first, each to the job with the least load so far
  for t in $(for t in $tests; do echo "$(suite_weight "$t") $t"; done | sort -rn | cut -d' ' -f2); do
    best=0
    for ((i = 1; i < jobs; i++)); do if [ "${load[i]}" -lt "${load[best]}" ]; then best=$i; fi; done
    load[best]=$((load[best] + $(suite_weight "$t")))
    lists[best]="${lists[best]} $t"
  done
  local pids=() failed=0
  for ((i = 0; i < jobs; i++)); do
    [ -n "${lists[i]}" ] || continue
    local md="$DEV/test-$i.md" cb="$DEV/test-codebase-$i"
    rm -rf "$cb"; cp -R "$CB" "$cb"; rm -f "$cb/.unison/v2/unison.lockfile"
    {
      echo '```ucm'
      for t in ${lists[i]}; do echo "$PROJECT/$BRANCH> io.test $t"; done
      echo '```'
    } > "$md"
    ( run_transcript "$md" "$cb" ) &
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
  local files=("$ROOT"/src/*.u) want stamp="$DEV/synced"
  if [ -z "${CANTOR_NO_TESTS:-}" ]; then files+=("$ROOT"/test/*.u); fi
  want="$(cat "${files[@]}" | sha256sum | cut -d' ' -f1)-${CANTOR_NO_TESTS:-tests}"
  if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ] && [ ! -e "$DEV/sync-failed" ] && [ -d "$CB" ]; then
    return 0
  fi
  rm -f "$stamp"
  cmd_sync_load
  echo "$want" > "$stamp"
}

# The bundles depend on src/*.u only (not on test/), and `ucm bundle` takes about 40 s each, so a stamp
# of the sources lets the many scripts that call `dev.sh build` (ci.sh runs it seven times) skip it.
cmd_build() {
  cmd_sync
  mkdir -p "$DEV/bin"
  # not rewritten when it is the same: scripts that run in parallel execute this file while they call build
  if ! cmp -s "$ROOT/scripts/cantor-launcher.sh" "$DEV/bin/cantor"; then
    cp "$ROOT/scripts/cantor-launcher.sh" "$DEV/bin/cantor"
    chmod +x "$DEV/bin/cantor"
  fi
  local stamp="$DEV/bin/.built" want
  want="$(cat "$ROOT"/src/*.u | sha256sum | cut -d' ' -f1)"
  if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ] && [ -x "$DEV/bin/cantor-bin" ] && [ -x "$DEV/bin/cantor-worker" ] && [ -x "$DEV/bin/cantor-broker" ]; then
    echo "built: $DEV/bin (up to date)"
    return 0
  fi
  rm -f "$stamp"
  (cd "$ROOT" && "${UCM[@]}" -C "$CB" bundle "$PROJECT/$BRANCH:cantor.main" "$DEV/bin/cantor-bin" >/dev/null)
  echo "built: $DEV/bin/cantor (launcher) and cantor-bin"
  if grep -q '^cantor\.broker\.main' "$ROOT"/src/*.u 2>/dev/null; then
    (cd "$ROOT" && "${UCM[@]}" -C "$CB" bundle "$PROJECT/$BRANCH:cantor.broker.main" "$DEV/bin/cantor-broker" >/dev/null)
    echo "built: $DEV/bin/cantor-broker"
  fi
  if grep -q '^cantor\.worker\.main' "$ROOT"/src/*.u 2>/dev/null; then
    (cd "$ROOT" && "${UCM[@]}" -C "$CB" bundle "$PROJECT/$BRANCH:cantor.worker.main" "$DEV/bin/cantor-worker" >/dev/null)
    echo "built: $DEV/bin/cantor-worker"
  fi
  echo "$want" > "$stamp"
}

cmd_reset() {
  # The dev codebase is derived state (src/*.u is the source of truth); recreate it from scratch.
  rm -f "$DEV/sync-failed" "$DEV/bin/.built" "$DEV/synced"
  [ -n "$CB" ] && rm -rf "$CB"
  cmd_setup
}

case "${1:-}" in
  reset) cmd_reset ;;
  setup) cmd_setup ;;
  sync)  cmd_sync ;;
  test)  cmd_test ;;
  build) cmd_build ;;
  *) echo "usage: $0 {setup|reset|sync|test|build}" >&2; exit 2 ;;
esac
