#!/usr/bin/env bash
# Tests of the exit status mapping of the launcher, with a fake cantor-bin.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
cp "$ROOT/scripts/cantor-launcher.sh" "$dir/cantor"

check() { # name expected-status script
  printf '#!/usr/bin/env bash\n%s\n' "$3" > "$dir/cantor-bin"; chmod +x "$dir/cantor-bin"
  local code=0; "$dir/cantor" || code=$?
  if [ "$code" -ne "$2" ]; then echo "FAIL: $1: exit $code, expected $2" >&2; exit 1; fi
  echo "ok: $1"
}

check "status file wins"            3 'printf 3 > "$CANTOR_EXIT_FILE"'
check "status 0 from the file"      0 'printf 0 > "$CANTOR_EXIT_FILE"; exit 7'
# (SIGINT is ignored by processes started in the background of a non-interactive shell, e.g. CI,
# so the signal cases use HUP/TERM/KILL; the launcher treats every status above 128 the same way)
check "killed by SIGHUP"            4 'kill -HUP $$'
check "killed by SIGTERM"           4 'kill -TERM $$'
check "killed by SIGKILL"           4 'kill -KILL $$'
check "crash without status is 1"   1 'exit 1'
check "clean exit without status"   0 'exit 0'
printf 'release/9.9\n' > "$dir/.ucm-release"
check "development UCM release"     0 'test "$CANTOR_UCM_RELEASE" = release/9.9'
rm "$dir/.ucm-release"

# ---- a repository that pins another version (bazelisk-like) ----
inst="$dir/inst"
mkdir -p "$inst/bin" "$inst/libexec" "$inst/share" "$dir/home"
cp "$ROOT/scripts/cantor-launcher.sh" "$inst/bin/cantor"
printf '#!/usr/bin/env bash\necho "own cantor-bin UCM_RELEASE=$CANTOR_UCM_RELEASE"\n' > "$inst/libexec/cantor-bin"; chmod +x "$inst/libexec/cantor-bin"
printf 'cantor 1.0.0\nucm 9.9\n' > "$inst/share/VERSION"
printf '#!/bin/sh\necho "ucm version: 9.9 (fake)"\n' > "$dir/ucm"; chmod +x "$dir/ucm"
target="$(uname -s | tr 'A-Z' 'a-z')-$(uname -m)"
mkdir -p "$dir/dist" "$dir/pkg/cantor-2.0.0/bin"
printf '#!/bin/sh\necho "cantor 2.0.0 ran with NO_FETCH=${CANTOR_NO_FETCH:-} args: $*"\n' > "$dir/pkg/cantor-2.0.0/bin/cantor"; chmod +x "$dir/pkg/cantor-2.0.0/bin/cantor"
tar -C "$dir/pkg" -czf "$dir/dist/cantor-2.0.0-$target.tar.gz" cantor-2.0.0
(cd "$dir/dist" && shasum -a 256 "cantor-2.0.0-$target.tar.gz" > "cantor-2.0.0-$target.tar.gz.sha256")
repo="$dir/repo/sub"; mkdir -p "$repo"; printf 'version = "2.0.0"\n' > "$dir/repo/cantor.toml"
run() { (cd "$repo" && HOME="$dir/home" XDG_CACHE_HOME="$dir/home/.cache" CANTOR_UCM="$dir/ucm" "$@" "$inst/bin/cantor" build //x:y 2>&1) || true; }
out="$(run env CANTOR_DIST_URL="file://$dir/dist")"
case "$out" in *"cantor 2.0.0 ran with NO_FETCH=1 args: build //x:y"*) echo "ok: the pinned version is downloaded and run" ;; *) echo "FAIL: pinned version: $out" >&2; exit 1 ;; esac
out="$(run env CANTOR_DIST_URL="file://$dir/nowhere")"
case "$out" in *"cantor 2.0.0 ran"*) echo "ok: the second run uses the cache (nothing to download)" ;; *) echo "FAIL: cache: $out" >&2; exit 1 ;; esac
rm -rf "$dir/home/.cache"
out="$(run env -u CANTOR_DIST_URL)"
case "$out" in *"requires cantor 2.0.0"*"CANTOR_DIST_URL"*) echo "ok: without a source the message says what to set" ;; *) echo "FAIL: no source: $out" >&2; exit 1 ;; esac
printf 'deadbeef  cantor-2.0.0-%s.tar.gz\n' "$target" > "$dir/dist/cantor-2.0.0-$target.tar.gz.sha256"
out="$(run env CANTOR_DIST_URL="file://$dir/dist")"
case "$out" in *"checksum"*"does not match"*) echo "ok: a download with a wrong checksum is refused" ;; *) echo "FAIL: checksum: $out" >&2; exit 1 ;; esac
[ -z "$(ls "$dir/home/.cache/cantor/dist" 2>/dev/null)" ] || { echo "FAIL: a refused download was installed" >&2; exit 1; }
printf 'version = "1.0.0"\n' > "$dir/repo/cantor.toml"
out="$(run env CANTOR_DIST_URL="file://$dir/dist" CANTOR_UCM_RELEASE=untrusted)"
case "$out" in *"own cantor-bin UCM_RELEASE=9.9"*) echo "ok: the installed version exports its validated UCM release" ;; *) echo "FAIL: own: $out" >&2; exit 1 ;; esac
echo "LAUNCHER OK"
