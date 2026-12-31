#!/usr/bin/env bash
# Tests of the exit status mapping of the launcher, with a fake cantor-bin.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
cp "$ROOT/tools/cantor-launcher.sh" "$dir/cantor"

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
cp "$ROOT/tools/cantor-launcher.sh" "$inst/bin/cantor"
printf '#!/usr/bin/env bash\necho "own cantor-bin UCM_RELEASE=$CANTOR_UCM_RELEASE"\n' > "$inst/libexec/cantor-bin"; chmod +x "$inst/libexec/cantor-bin"
printf '#!/usr/bin/env bash\necho "own cantor-client UCM_RELEASE=$CANTOR_UCM_RELEASE args: $*"\n' > "$inst/libexec/cantor-client"; chmod +x "$inst/libexec/cantor-client"
printf 'cantor 1.0.0\nucm 9.9\n' > "$inst/share/VERSION"
printf '#!/bin/sh\necho "ucm version: 9.9 (fake)"\n' > "$dir/ucm"; chmod +x "$dir/ucm"
target="$(uname -s | tr 'A-Z' 'a-z')-$(uname -m)"
mkdir -p "$dir/dist" "$dir/pkg/cantor-2.0.0/bin"
printf '#!/bin/sh\necho "cantor 2.0.0 ran with NO_FETCH=${CANTOR_NO_FETCH:-} args: $*"\n' > "$dir/pkg/cantor-2.0.0/bin/cantor"; chmod +x "$dir/pkg/cantor-2.0.0/bin/cantor"
tar -C "$dir/pkg" -czf "$dir/dist/cantor-2.0.0-$target.tar.gz" cantor-2.0.0
(cd "$dir/dist" && shasum -a 256 "cantor-2.0.0-$target.tar.gz" > "cantor-2.0.0-$target.tar.gz.sha256")
# the launcher under test has no key of its own, whatever the one in the source has
use_keys() {
  printf '%s\n' "$1" > "$dir/embedded-keys"
  awk -v file="$dir/embedded-keys" '$0 == "closure=\"\"" && !done { print "release_keys=\"$(cat \047" file "\047)\""; done = 1 } { print }' \
    "$ROOT/tools/cantor-launcher.sh" > "$inst/bin/cantor"
}
use_keys ""
unset CANTOR_RELEASE_KEYS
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
case "$out" in *"own cantor-client UCM_RELEASE=9.9"*) echo "ok: the installed version exports its validated UCM release" ;; *) echo "FAIL: own: $out" >&2; exit 1 ;; esac

# ---- which program runs a command: the client of the resident engine unless told otherwise ----
printf '#!/usr/bin/env bash\necho "bin: $*"\n' > "$inst/libexec/cantor-bin"
printf '#!/usr/bin/env bash\necho "client: $*"\n' > "$inst/libexec/cantor-client"
route() { # expected-output variable-value arguments...
  local expected="$1" variable="$2" got; shift 2
  got="$(cd "$repo" && HOME="$dir/home" XDG_CACHE_HOME="$dir/home/.cache" CANTOR_UCM="$dir/ucm" CANTOR_NO_RESIDENT="$variable" "$inst/bin/cantor" "$@" 2>/dev/null)"
  [ "$got" = "$expected" ] || { echo "FAIL: route of '$*' (CANTOR_NO_RESIDENT=$variable): $got" >&2; exit 1; }
}
route "client: build //x:y"                 "" build //x:y
route "client: test //x:y"                  "" test --resident //x:y
route "bin: query targets"                  "" query --no-resident targets
route "bin: build //x:y"                    1  build //x:y
route "client: build //x:y"                 1  build --resident //x:y
route "client: test --test-arg --no-resident //x:y" "" test --test-arg --no-resident //x:y
route "bin: version"                        "" version
echo "ok: build, test and query go to the client of the engine unless told otherwise"

# ---- publisher signatures ----
ssh-keygen -q -t ed25519 -N '' -C test -f "$dir/key"
ssh-keygen -q -t ed25519 -N '' -C other -f "$dir/other-key"
# a release per directory, as on GitHub
rel="$dir/releases/v2.0.0"; mkdir -p "$rel"
cp "$dir/dist/cantor-2.0.0-$target.tar.gz" "$rel/"
(cd "$rel" && shasum -a 256 "cantor-2.0.0-$target.tar.gz" > "cantor-2.0.0-$target.tar.gz.sha256")
for p in macos-arm64 linux-x86_64; do printf 'format 1\ncantor 2.0.0\nplatform %s\n' "$p" > "$rel/cantor-2.0.0-$p.closure"; done
url="file://$dir/releases/v{version}"
use_keys "$(cat "$dir/key.pub")"
printf 'version = "2.0.0"\n' > "$dir/repo/cantor.toml"
fetch() { rm -rf "$dir/home/.cache"; out="$(run env CANTOR_DIST_URL="$url" "$@")"; }
refused() { # what
  case "$out" in *"no valid signature"*) ;; *) echo "FAIL: $1: $out" >&2; exit 1 ;; esac
  [ -z "$(ls "$dir/home/.cache/cantor/dist" 2>/dev/null)" ] || { echo "FAIL: $1: installed" >&2; exit 1; }
  echo "ok: $1 is refused"
}
fetch; refused "an unsigned release"
"$ROOT/tools/release_sign.sh" "$dir/other-key" 2.0.0 "$rel" >/dev/null 2>&1
fetch; refused "a release signed with another key"
"$ROOT/tools/release_sign.sh" "$dir/key" 2.0.0 "$rel" >/dev/null 2>&1
fetch
case "$out" in *"cantor 2.0.0 ran"*) echo "ok: a signed release is run, from the directory of its version" ;; *) echo "FAIL: signed: $out" >&2; exit 1 ;; esac
cat "$dir/other-key.pub" "$dir/key.pub" > "$dir/keys"
use_keys "$(cat "$dir/keys")"
fetch
case "$out" in *"cantor 2.0.0 ran"*) echo "ok: any of several keys is accepted" ;; *) echo "FAIL: several keys: $out" >&2; exit 1 ;; esac
fetch CANTOR_RELEASE_KEYS="$dir/other-key.pub"; refused "a key replaced by CANTOR_RELEASE_KEYS"
fetch CANTOR_RELEASE_KEYS="$dir/no-such-file"
[ -z "$(ls "$dir/home/.cache/cantor/dist" 2>/dev/null)" ] || { echo "FAIL: installed with an unreadable key file" >&2; exit 1; }
echo "ok: an unreadable key file installs nothing"

pin() { printf 'version = "1.0.0"\n' > "$dir/repo/cantor.toml"; (cd "$repo" && CANTOR_DIST_URL="$url" "$inst/bin/cantor" pin 2.0.0 2>&1) || true; }
unchanged() { [ "$(cat "$dir/repo/cantor.toml")" = 'version = "1.0.0"' ] || { echo "FAIL: cantor.toml was changed: $out" >&2; exit 1; }; }
out="$(pin)"
grep -q '^"macos-arm64" = "sha256:' "$dir/repo/cantor.toml" && grep -q '^"linux-x86_64" = "sha256:' "$dir/repo/cantor.toml" || { echo "FAIL: pin of signed records: $out" >&2; exit 1; }
echo "ok: cantor pin writes signed records"
echo "file extra sha256:00" >> "$rel/cantor-2.0.0-linux-x86_64.closure"
out="$(pin)"
case "$out" in *"no valid signature"*) ;; *) echo "FAIL: pin of a changed record: $out" >&2; exit 1 ;; esac
unchanged; echo "ok: cantor pin refuses a changed record"
cp "$rel/cantor-2.0.0-macos-arm64.closure" "$rel/cantor-2.0.0-linux-x86_64.closure"
cp "$rel/cantor-2.0.0-macos-arm64.closure.sig" "$rel/cantor-2.0.0-linux-x86_64.closure.sig"
out="$(pin)"
case "$out" in *"is not the record of cantor 2.0.0 for linux-x86_64"*) ;; *) echo "FAIL: pin of a swapped record: $out" >&2; exit 1 ;; esac
unchanged; echo "ok: cantor pin refuses the signed record of something else"

printf 'version = "../../x"\n' > "$dir/repo/cantor.toml"
fetch
case "$out" in *"no usable version"*) echo "ok: a version that is not a name is refused" ;; *) echo "FAIL: version: $out" >&2; exit 1 ;; esac
echo "LAUNCHER OK"
