#!/usr/bin/env bash
# One build sees one version of the sources: whatever it read, an edit of it while the build (or query) runs
# makes it fail (docs/design/build-sources/source-snapshot.md). One case per kind of read, edited while an
# Action (for the query and for what discovery reads: the discovery tool) sleeps.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export CANTOR_NO_RESIDENT=1
source "$ROOT/tools/lib/proc.sh"
source "$ROOT/tools/lib/e2e_tree.sh"
"$ROOT/tools/dev.sh" build >/dev/null
DEV="${CANTOR_DEV:-$ROOT/.cantor-dev}"
export CANTOR_WORKER_BIN="$DEV/bin/cantor-worker"
export CANTOR_FRONTEND_CODEBASE="$DEV/codebase"
export CANTOR_LIB_DIR="$ROOT/packages"
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_UCM_RELEASE="$(cat "$DEV/bin/.ucm-release")"
export CANTOR_UCM_RELEASE
CANTOR="$DEV/bin/cantor"

work="$(mktemp -d)"
trap 'remove_tree "$work"' EXIT
export CANTOR_STORE="$work/store"
repo="$work/repo"
n=0

# A fresh repository; the sleeps differ from case to case, so that nothing is a cache hit.
prepare() {
  n=$((n + 1))
  action_sleep="3.$$$n"
  discovery_sleep="${1:-0}"
  rm -rf "$repo"
  mkdir -p "$repo/s/items"
  echo "# source edit test" > "$repo/cantor.toml"
  echo one > "$repo/s/input"
  echo one > "$repo/s/text"
  echo one > "$repo/s/items/a"
  cat > "$repo/s/BUILD.u" <<'XEOF'
use lib.base
use cantor Label.Label ActionSpec.command TargetSpec.ofAction
use cantor.ActionSpec requiring

run : Text -> [Text] -> [cantor.ArtifactRef] -> [Text] -> cantor.TargetSpec
run name argv inputs deps =
  ofAction
    (Label ("//s:" ++ name))
    []
    (requiring ["host-commands"] (command argv inputs [] [] cantor.platform false 60))
    deps
    None

targets : cantor.Configuration ->{cantor.Build} [cantor.TargetSpec]
targets _ =
  text = Optional.getOrElse "" (cantor.Build.readFile "s/text")
  items = Optional.getOrElse [] (cantor.Build.listDir "s/items")
  [ run "wait" ["/bin/sleep", "@SLEEP@"] [SourceRef "s/input"] []
  , run ("listed-" ++ Nat.toText (List.size items) ++ "-" ++ Text.trim text) ["/usr/bin/true"] [] []
  ]
XEOF
  sed -i "s/@SLEEP@/$action_sleep/" "$repo/s/BUILD.u"
  # an externally discovered package, hello, and the shell tools its targets run
  cp -R "$ROOT/test/e2e/hello-external-discovery/01-first-build/tree/." "$repo/"
  add_shell_tools hello-external-discovery "$repo"
  sed -i "1a /bin/sleep $discovery_sleep" "$repo/tools/discover.sh"
}

# start <command...>: in the background, output in $work/out, exit status in $work/status
start() {
  rm -f "$work/status"
  (cd "$repo"; rc=0; "$CANTOR" "$@" >"$work/out" 2>&1 || rc=$?; echo "$rc" > "$work/status") &
}
wait_for_sleep() { # seconds-argument
  for _ in $(seq 1 600); do
    pgrep -f "sleep $1" >/dev/null && return 0
    [ -s "$work/status" ] && break
    sleep 0.2
  done
  echo "FAIL: case '$case_name': nothing to edit during" >&2; cat "$work/out" >&2; exit 1
}
finished() { wait; status="$(cat "$work/status")"; }
fail() { echo "FAIL: case '$case_name': $1 (exit status $status)" >&2; cat "$work/out" >&2; exit 1; }

# edited <name> <what the message names> <edit>: a build of //... during which <edit> is made
edited() {
  case_name="$1"
  echo "edited during a build: $case_name"
  prepare
  start build //... //hello:combined
  wait_for_sleep "$action_sleep"
  (cd "$repo" && eval "$3")
  finished
  [ "$status" != 0 ] || fail "the build succeeded"
  grep -q "changed during the build.*$2\|$2.*changed during the build" "$work/out" || fail "no message about $2"
}

case_name="no edit"
prepare
start build //... //hello:combined
finished
[ "$status" = 0 ] || fail "a build without edits failed"

edited "the repository settings" cantor.toml 'echo "# more" >> cantor.toml'
edited "user settings that appear" cantor.user.toml 'echo "# mine" > cantor.user.toml'
edited "BUILD.u" s/BUILD.u 'echo "-- more" >> s/BUILD.u'
edited "an EXPORTS.u that appears" s/EXPORTS.u 'echo "-- new" > s/EXPORTS.u'
edited "a file read by BUILD.u" s/text 'echo two > s/text'
edited "a directory listed by BUILD.u" s/items 'echo two > s/items/b'
edited "an input of an Action" s/input 'echo two > s/input'
edited "a package that appears" "the set of packages" 'mkdir new && echo "-- empty" > new/BUILD.u'
edited "a file that discovery found missing" hello/mode 'echo ok > hello/mode'
edited "a directory listed by discovery" hello/items 'echo c > hello/items/c'

# Edits of what discovery reads, while the tool runs (after it has read them): they fail the build, and
# nothing is cached from that run.
during_discovery() { # name, what the message names, edit
  case_name="$1"
  echo "edited while discovery runs: $case_name"
  discovery="5.$$$((n + 1))"
  prepare "$discovery"
  # (the sleep of prepare is at the start of the tool: move it to the end)
  sed -i "/^\/bin\/sleep /d" "$repo/tools/discover.sh"
  echo "/bin/sleep $discovery" >> "$repo/tools/discover.sh"
  start build //hello:combined
  wait_for_sleep "$discovery"
  (cd "$repo" && eval "$3")
  finished
  [ "$status" != 0 ] || fail "the build succeeded"
  grep -q "changed during the build: $2 " "$work/out" || fail "no message about $2"
  sed -i "s/^\/bin\/sleep .*/\/bin\/sleep 0/" "$repo/tools/discover.sh"
  start build //hello:combined
  finished
  [ "$status" = 0 ] || fail "the build after it failed"
  grep -q "\[discover\] ran" "$work/out" || fail "a result of the failed run was cached"
}
during_discovery "a file it read" hello/items/a 'echo changed > hello/items/a'
during_discovery "a directory it listed" hello/items 'echo c > hello/items/c'
during_discovery "a file it removed" hello/items 'rm hello/items/b'
during_discovery "a file it found missing" hello/mode 'echo ok > hello/mode'

# the settings were read before discovery began
case_name="the repository settings, during a query"
echo "edited during a query"
discovery="5.$$"
prepare "$discovery"
start query show //hello:combined
wait_for_sleep "$discovery"
echo "# more" >> "$repo/cantor.toml"
finished
[ "$status" != 0 ] || fail "the query succeeded"
grep -q "cantor.toml changed during the query" "$work/out" || fail "no message about cantor.toml"

echo "SOURCE EDIT OK"
