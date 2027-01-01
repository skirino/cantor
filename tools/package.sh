#!/usr/bin/env bash
# Builds a distributable archive of cantor: dist/cantor-<version>-<os>-<arch>.tar.gz
#   cantor-<version>/bin/cantor        the launcher
#   cantor-<version>/libexec/          cantor-bin, cantor-client, cantor-broker, cantor-worker (Unison bundles),
#                                      cantor-bin.sha256 (the digest of cantor-bin),
#                                      plus the native containment helpers on macOS
#   cantor-<version>/libexec/sources.sha256  stands for the library sources in the bundle cache key
#   cantor-<version>/share/codebase/   the UCM codebase with the cantor definitions (the frontend codebase)
#   cantor-<version>/share/VERSION     the cantor version and the UCM version it needs
# The user needs UCM of that version on the PATH. See docs/design/build-sources/packaging.md.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The shipped codebase has no unit tests: build it from the packages only, in a codebase of its own.
DEV="$(mktemp -d)"
export CANTOR_DEV="$DEV" CANTOR_NO_TESTS=1
"$ROOT/tools/dev.sh" build >/dev/null
version="$(sed -n 's/^cantor.internal.version = "\(.*\)"/\1/p' "$ROOT/packages/cantor-internal/00_smoke.u")"
# Use the release captured for these exact bundles, not a second execution-time lookup.
ucm_version="$(cat "$DEV/bin/.ucm-release")"
case "$ucm_version" in
  ""|*[[:space:],]*) echo "package.sh: invalid UCM release in $DEV/bin/.ucm-release" >&2; exit 1 ;;
esac
target="$(uname -s | tr 'A-Z' 'a-z')-$(uname -m)"
name="cantor-$version"
out="${CANTOR_DIST:-$ROOT/dist}"
stage="$(mktemp -d)"
trap 'rm -rf "$stage" "$DEV"' EXIT
d="$stage/$name"
mkdir -p "$d/bin" "$d/libexec" "$d/share"
cp "$ROOT/tools/cantor-launcher.sh" "$d/bin/cantor"; chmod +x "$d/bin/cantor"
for b in cantor-bin cantor-bin.sha256 cantor-client cantor-broker cantor-worker; do cp "$DEV/bin/$b" "$d/libexec/$b"; done
if [ "$(uname -s)" = Darwin ]; then
  for b in cantor-containment cantor-supervisor; do cp "$DEV/bin/$b" "$d/libexec/$b"; done
fi
# (in libexec/, which the launcher verifies on every start)
(cd "$ROOT/packages" && find cantor-types cantor-api cantor-internal -name '*.u' ! -name '*_tests.u' ! -path '*/test/*' \
  | LC_ALL=C sort | tr '\n' '\0' | xargs -0 shasum -a 256) | shasum -a 256 | awk '{print $1}' > "$d/libexec/sources.sha256"
cp "$ROOT/packages/linux-worker-seccomp.json" "$d/libexec/"
"$ROOT/tools/codebase_snapshot.sh" "$DEV/codebase" "$d/share/codebase"
printf 'cantor %s\nucm %s\n' "$version" "$ucm_version" > "$d/share/VERSION"
cp "$ROOT/LICENSE" "$d/share/LICENSE"
mkdir -p "$out"
tar -C "$stage" -czf "$out/$name-$target.tar.gz" "$name"
# the checksum next to the archive: the launcher of another version checks the download against it
(cd "$out" && shasum -a 256 "$name-$target.tar.gz" > "$name-$target.tar.gz.sha256")
# UCM as a member of the closure: the directory of the UCM that compiled these bundles (the `ucm` script and
# `unison/` beside it, as the official releases are laid out; CANTOR_UCM_DIR for another place). A directory with
# the `unison` and `unisonrt` binaries themselves (a self-built UCM, `ucm` linking to one) is laid out that way
# here, because a closure record cannot list links.
ucm_bin="${CANTOR_UCM:-$(mise which ucm 2>/dev/null || command -v ucm)}"
ucm_dir="${CANTOR_UCM_DIR:-$(dirname "$(readlink -f "$ucm_bin")")}"
if [ -f "$ucm_dir/unison" ] && [ -x "$ucm_dir/unison" ] && [ -x "$ucm_dir/unisonrt" ]; then
  mkdir -p "$stage/ucm-layout/unison"
  cp "$ucm_dir/unison" "$ucm_dir/unisonrt" "$stage/ucm-layout/unison/"
  printf '#!/bin/sh\nexec "$(dirname "$0")/unison/unison" "$@"\n' > "$stage/ucm-layout/ucm"
  chmod +x "$stage/ucm-layout/ucm"
  ucm_dir="$stage/ucm-layout"
fi
[ -x "$ucm_dir/ucm" ] && [ -d "$ucm_dir/unison" ] || { echo "package.sh: $ucm_dir is not a UCM installation (set CANTOR_UCM_DIR)" >&2; exit 1; }
found="$("$ucm_dir/ucm" version 2>/dev/null | sed -n 's/^ucm version: \([^ ]*\).*/\1/p')"
[ "$found" = "$ucm_version" ] || { echo "package.sh: $ucm_dir is UCM $found, the bundles were built with $ucm_version" >&2; exit 1; }
if [ -n "$(cd "$ucm_dir" && find . -name '*[[:space:]]*')$(cd "$ucm_dir" && find . ! -type f ! -type d)" ]; then
  echo "package.sh: $ucm_dir has links or names with spaces, which the closure record cannot list" >&2; exit 1
fi

# The closure record (docs/design/build-sources/managed-dependencies.md): the identities of the release for
# this platform. A repository commits its SHA-256 in [closure] of cantor.toml.
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) platform=macos-arm64 ;;
  Linux-aarch64|Linux-arm64) platform=linux-arm64 ;;
  Linux-x86_64) platform=linux-x86_64 ;;
  *) echo "package.sh: unsupported platform $(uname -s)-$(uname -m)" >&2; exit 1 ;;
esac
# named by its own digest: several releases can share a UCM, and a published file is never replaced
ucm_tmp="$out/.ucm.$$.tar.gz"
tar -C "$ucm_dir" -czf "$ucm_tmp" .
ucm_sha="$(shasum -a 256 "$ucm_tmp" | awk '{print $1}')"
ucm_archive="ucm-$(printf '%s' "$ucm_version" | tr -c 'A-Za-z0-9._-' '-')-$platform-$(printf '%.16s' "$ucm_sha").tar.gz"
mv "$ucm_tmp" "$out/$ucm_archive"
constant() { sed -n "s/^$1 = \([0-9][0-9]*\)$/\1/p" "$2"; }
action="$(constant cantor.internal.actionProtocolVersion "$ROOT/packages/cantor-internal/10_types.u")"
discovery="$(constant cantor.internal.discovery.protocolVersion "$ROOT/packages/cantor-internal/83_discovery.u")"
broker="$(sed -n 's/^cantor.internal.broker.protocolVersion = \(.*\) Nat.+ \(.*\)$/\1 \2/p' "$ROOT/packages/cantor-internal/62_broker.u" | awk '{print $1 + $2}')"
[ -n "$action" ] && [ -n "$discovery" ] && [ -n "$broker" ] || { echo "package.sh: cannot read the format versions" >&2; exit 1; }
# the code roots of the shipped codebase, which the frontend compares when it makes an environment from it
managed="$(python3 -I "$ROOT/tools/managed_hashes.py" "$d/share/codebase" "$ROOT/packages/cantor-internal/85_frontend.u")" || exit 1
{
  printf 'format 1\ncantor %s\nplatform %s\n' "$version" "$platform"
  printf 'archive %s sha256:%s\n' "$name-$target.tar.gz" "$(shasum -a 256 "$out/$name-$target.tar.gz" | awk '{print $1}')"
  printf 'ucm %s %s sha256:%s\n' "$ucm_version" "$ucm_archive" "$ucm_sha"
  printf '%s\n' "$managed"
  printf 'format-version action %s\nformat-version broker %s\nformat-version discovery %s\n' "$action" "$broker" "$discovery"
  (cd "$d" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) | while IFS= read -r file; do
    printf 'file %s sha256:%s\n' "$file" "$(shasum -a 256 "$d/$file" | awk '{print $1}')"
  done
  (cd "$ucm_dir" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) | while IFS= read -r file; do
    printf 'ucm-file %s sha256:%s\n' "$file" "$(shasum -a 256 "$ucm_dir/$file" | awk '{print $1}')"
  done
} > "$out/$name-$platform.closure"
echo "$out/$name-$target.tar.gz"
