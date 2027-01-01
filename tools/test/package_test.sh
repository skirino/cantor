#!/usr/bin/env bash
# The packaged cantor works from an empty place: package, unpack, run e2e cases with it, check the
# version pin and the UCM version check. Only the cases that depend on the installed layout (launcher,
# bundles, shipped codebase) are run here: e2e.sh runs the behaviour cases.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT/tools/lib/e2e_tree.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export CANTOR_ENGINE_IDLE_SECONDS=30
archive="$(CANTOR_DIST="$tmp/dist" "$ROOT/tools/package.sh")"
# the checksum next to the archive is what the launcher of another version verifies a download against
[ -f "$archive.sha256" ] || { echo "FAIL: no $archive.sha256 next to the archive" >&2; exit 1; }
(cd "$(dirname "$archive")" && shasum -a 256 -c "$(basename "$archive").sha256" >/dev/null) || { echo "FAIL: the checksum file does not match the archive" >&2; exit 1; }
mkdir -p "$tmp/unpacked"
tar -C "$tmp/unpacked" -xzf "$archive"
bin="$(echo "$tmp"/unpacked/cantor-*/bin/cantor)"
if [ "$(uname -s)" = Darwin ]; then
  libexec="$(dirname "$bin")/../libexec"
  for helper in cantor-containment cantor-supervisor; do
    [ -x "$libexec/$helper" ] || { echo "FAIL: packaged $helper is missing" >&2; exit 1; }
  done
  [ ! -e "$libexec/cantor-function-fixture" ] || { echo "FAIL: packaged a test-only Function fixture" >&2; exit 1; }
  "$libexec/cantor-containment" check >/dev/null || { echo "FAIL: packaged native containment preflight" >&2; exit 1; }
fi
# no library sources, which the definitions of share/codebase do not come from
sources="$(find "$(dirname "$libexec")" -name '*.u')"
[ -z "$sources" ] || { echo "FAIL: the release has sources: $sources" >&2; exit 1; }
[ -s "$libexec/sources.sha256" ] && [ -s "$libexec/linux-worker-seccomp.json" ] || { echo "FAIL: the release lacks sources.sha256 or the seccomp profile" >&2; exit 1; }
# a user cache that is empty: the launcher copies the frontend codebase there
export XDG_CACHE_HOME="$tmp/cache"
unset CANTOR_FRONTEND_CODEBASE CANTOR_LIB_DIR CANTOR_WORKER_BIN CANTOR_UCM_RELEASE
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_E2E_BIN="$bin" "$ROOT/tools/test/e2e.sh" hello-basic
[ -d "$XDG_CACHE_HOME/cantor" ] || { echo "FAIL: the launcher did not prepare the frontend codebase" >&2; exit 1; }
# the version pin
repo="$tmp/repo"; mkdir -p "$repo"
printf 'version = "9.9.9"\n' > "$repo/cantor.toml"
# (the launcher would fetch another version: not here, this is the check of the program itself)
if (cd "$repo" && CANTOR_NO_FETCH=1 "$bin" build //x:y >/dev/null 2>"$tmp/err"); then echo "FAIL: a wrong version pin was accepted" >&2; exit 1; fi
grep -q "requires cantor-build 9.9.9" "$tmp/err" || { echo "FAIL: version pin message missing" >&2; cat "$tmp/err" >&2; exit 1; }
# with the launcher fetching on: without a place to download from it says what to set
if (cd "$repo" && env -u CANTOR_DIST_URL "$bin" build //x:y >/dev/null 2>"$tmp/err0"); then echo "FAIL: another pinned version ran without a source" >&2; exit 1; fi
grep -q "CANTOR_DIST_URL" "$tmp/err0" || { echo "FAIL: the message about CANTOR_DIST_URL is missing" >&2; cat "$tmp/err0" >&2; exit 1; }
# the UCM version check
cat > "$tmp/ucm" <<'XEOF'
#!/bin/sh
echo "ucm version: release/0.0.0 (built on never)"
XEOF
chmod +x "$tmp/ucm"
if (cd "$repo" && CANTOR_NO_FETCH=1 CANTOR_UCM="$tmp/ucm" "$bin" version >/dev/null 2>"$tmp/err2"); then echo "FAIL: a wrong UCM version was accepted" >&2; exit 1; fi
grep -q "needs UCM" "$tmp/err2" || { echo "FAIL: UCM version message missing" >&2; cat "$tmp/err2" >&2; exit 1; }
# the resident engine of the unpacked release: started by the first command, reused, stopped, killed
engine_repo="$tmp/engine-repo"
cp -R "$ROOT/test/e2e/hello-basic/01-first-build/tree" "$engine_repo"
add_shell_tools hello-basic "$engine_repo"
in_repo() { (cd "$engine_repo" && CANTOR_STORE="$tmp/engine-store" "$bin" "$@" >"$tmp/engine.out" 2>&1); }
engine_fail() { echo "FAIL: $1" >&2; cat "$tmp/engine.out" >&2; exit 1; }
# the engine's process, as the engine reports it
engine_pid() { sed -n 's/^engine: instance [0-9a-f]*, pid \([0-9]*\),.*/\1/p' "$tmp/engine.out"; }
ended() { for _ in $(seq 1 100); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done; return 1; }
for end in stop kill; do
  in_repo build //hello:shout && grep -q "^starting the resident engine$" "$tmp/engine.out" || engine_fail "no engine was started"
  in_repo engine status || engine_fail "status of the packaged engine"
  pid="$(engine_pid)"
  [ -n "$pid" ] && ps -o command= -p "$pid" | grep -q "libexec/cantor-bin engine serve" || engine_fail "the engine is not the release's"
  in_repo build //hello:shout && ! grep -q "starting the resident engine" "$tmp/engine.out" || engine_fail "the engine was not reused"
  in_repo engine "$end" || engine_fail "engine $end"
  ended "$pid" || engine_fail "the engine stayed after $end"
  in_repo engine status && grep -qx "engine: not running" "$tmp/engine.out" || engine_fail "status after $end"
done
# [closure]: `cantor pin` writes it from the published record; the release is fetched, verified against it,
# kept by digest, and fetched again only if what is kept no longer matches
closure_repo="$tmp/closure-repo"
cp -R "$ROOT/test/e2e/hello-basic/01-first-build/tree" "$closure_repo"
add_shell_tools hello-basic "$closure_repo"
dist="$(dirname "$archive")"
# signed with a key of the test, whichever keys the launcher has
ssh-keygen -q -t ed25519 -N '' -C test -f "$tmp/release-key"
export CANTOR_RELEASE_KEYS="$tmp/release-key.pub"
"$ROOT/tools/release_sign.sh" "$tmp/release-key" "$("$bin" version | awk '{print $2}')" "$dist" >/dev/null
export CANTOR_DIST_URL="file://$dist"
version="$("$bin" version | awk '{print $2}')"
fail() { echo "FAIL: $1" >&2; cat "$tmp/c.err" >&2 2>/dev/null; exit 1; }
run() { (cd "$closure_repo" && CANTOR_STORE="$tmp/closure-store" "$bin" "$@" >"$tmp/c.out" 2>"$tmp/c.err"); }
offline() { (cd "$closure_repo" && env -u CANTOR_DIST_URL CANTOR_STORE="$tmp/closure-store" "$bin" "$@" >"$tmp/c.out" 2>"$tmp/c.err"); }
run pin "$version" || fail "cantor pin"
grep -q '^\[closure\]' "$closure_repo/cantor.toml" && grep -q "^version = \"$version\"" "$closure_repo/cantor.toml" || fail "cantor pin wrote no [closure]"
run pin "$version" || fail "cantor pin again"
[ "$(grep -c '^\[closure\]' "$closure_repo/cantor.toml")" = 1 ] && [ "$(grep -c '^version' "$closure_repo/cantor.toml")" = 1 ] || fail "cantor pin repeated entries"
offline_in() { local store="$1"; shift; (cd "$closure_repo" && env -u CANTOR_DIST_URL CANTOR_STORE="$store" "$bin" "$@" >"$tmp/c.out" 2>"$tmp/c.err"); }
label="//hello:shout"
run build "$label" || fail "a build with a pinned closure"
installed="$(echo "$XDG_CACHE_HOME"/cantor/closures/*)"
[ -x "$installed/release/cantor-$version/bin/cantor" ] || fail "the release is not kept under its closure digest"
[ -f "$installed/used" ] || fail "the launcher did not record the use of the release"
# the launcher's own mark is gone; the engine that the build started runs the release on
marks="$(ls "$installed/running")"
[ -n "$marks" ] || fail "the engine is not recorded as using the release"
for mark in $marks; do
  ps -o command= -p "$mark" | grep -q "cantor-bin engine serve" || fail "a mark of a process that is no engine: $mark"
done
# the release that runs `cantor gc` is in use and stays, however long ago it was started
touch -t 202001010000 "$installed/used"
offline gc --keep-days 0 || fail "cantor gc"
grep -qx "closures: removed 0" "$tmp/c.out" && [ -d "$installed/release" ] || fail "cantor gc removed the release that runs it"
offline build "$label" || fail "a build from the kept release without the distribution"
# the UCM of the closure is used, whatever the PATH or CANTOR_UCM name
(CANTOR_UCM="$tmp/ucm"; export CANTOR_UCM; offline build "$label") || fail "CANTOR_UCM replaced the UCM of the closure"
echo tampered >> "$installed/ucm/ui/$(ls "$installed/ucm/ui" | head -n 1)" 2>/dev/null || echo tampered >> "$installed/ucm/ucm"
if offline build "$label"; then fail "a tampered UCM ran"; fi
grep -q "failed verification" "$tmp/c.err" || fail "no verification message for UCM"
run build "$label" || fail "a tampered UCM is not fetched again"
grep -q '^managed lib.base #' "$installed/record" && grep -q '^source #' "$installed/record" || fail "no code roots in the record"
# the writable copy that environments are made from must hold the recorded code (a new pin makes an environment)
[ -d "$installed/work/codebase" ] || fail "no work codebase"
if [ -d "$installed/work/codebase/cantor-env" ]; then mv "$installed/work/codebase/cantor-env" "$tmp/former-environments"; fi
printf '```ucm\ncantor/main> delete.namespace.force lib.base.Text\n```\n' > "$tmp/tamper.md"
"$installed/ucm/ucm" -C "$installed/work/codebase" transcript.in-place "$tmp/tamper.md" >/dev/null 2>&1 || fail "cannot change the work codebase"
if offline_in "$tmp/closure-store-2" build "$label"; then fail "an environment was made from a changed codebase"; fi
grep -q "failed verification" "$tmp/c.err" && grep -q "lib.base is " "$tmp/c.err" || fail "no code root message"
offline_in "$tmp/closure-store-2" build "$label" || fail "the codebase is not restored"
echo tampered >> "$installed/release/cantor-$version/libexec/cantor-bin"
if offline build "$label"; then fail "a tampered release ran"; fi
grep -q "failed verification" "$tmp/c.err" || fail "no verification message"
run build "$label" || fail "a tampered release is not fetched again"
# a record or an archive that was replaced at the distribution is refused and nothing is installed
export XDG_CACHE_HOME="$tmp/cache-for-bad-dist"
cp -R "$dist" "$tmp/bad-dist"
export CANTOR_DIST_URL="file://$tmp/bad-dist"
for record in "$tmp"/bad-dist/*.closure; do echo "file extra sha256:00" >> "$record"; done
if run build "$label"; then fail "a replaced record was accepted"; fi
grep -q "does not match cantor.toml" "$tmp/c.err" || fail "no record mismatch message"
cp "$dist"/*.closure "$tmp/bad-dist/"
for replaced in "$tmp"/bad-dist/cantor-*.tar.gz; do echo tampered >> "$replaced"; done
if run build "$label"; then fail "a replaced archive was accepted"; fi
grep -q "does not match its closure record" "$tmp/c.err" || fail "no archive mismatch message"
cp "$dist"/cantor-*.tar.gz "$tmp/bad-dist/"
for replaced in "$tmp"/bad-dist/ucm-*.tar.gz; do echo tampered >> "$replaced"; done
if run build "$label"; then fail "a replaced UCM archive was accepted"; fi
grep -q "ucm-.*does not match its closure record" "$tmp/c.err" || fail "no UCM archive mismatch message"
[ -z "$(ls "$XDG_CACHE_HOME/cantor/closures" 2>/dev/null)" ] || fail "something was installed from a bad distribution"
# the program started directly does not accept the pinned repository
(cd "$closure_repo" && CANTOR_STORE="$tmp/closure-store" CANTOR_EXIT_FILE="$tmp/code" "$(dirname "$bin")/../libexec/cantor-bin" build "$label" >"$tmp/c.out" 2>"$tmp/c.err") || true
grep -q "run it through the cantor launcher" "$tmp/c.err" || fail "no direct-run message"
echo "PACKAGE OK"
