#!/usr/bin/env bash
# The packaged cantor works from an empty place: package, unpack, run e2e cases with it, check the
# version pin and the UCM version check. Only the cases that depend on the installed layout (launcher,
# bundles, shipped codebase) are run here: e2e.sh runs the behaviour cases.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
archive="$(CANTOR_DIST="$tmp/dist" "$ROOT/scripts/package.sh")"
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
# a user cache that is empty: the launcher copies the frontend codebase there
export XDG_CACHE_HOME="$tmp/cache"
unset CANTOR_FRONTEND_CODEBASE CANTOR_LIB_DIR CANTOR_WORKER_BIN CANTOR_UCM_RELEASE
export CANTOR_UCM="$(command -v ucm || mise which ucm)"
CANTOR_E2E_BIN="$bin" "$ROOT/scripts/test/e2e.sh" hello-basic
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
echo "PACKAGE OK"
