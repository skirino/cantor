#!/usr/bin/env bash
# Builds a distributable archive of cantor: dist/cantor-<version>-<os>-<arch>.tar.gz
#   cantor-<version>/bin/cantor        the launcher
#   cantor-<version>/libexec/          cantor-bin, cantor-broker, cantor-worker (Unison bundles)
#   cantor-<version>/lib/*.u           the library sources (their content is part of the bundle cache key)
#   cantor-<version>/share/codebase/   the UCM codebase with the cantor definitions (the frontend codebase)
#   cantor-<version>/share/VERSION     the cantor version and the UCM version it needs
# The user needs UCM of that version on the PATH. See docs/design/build-sources/packaging.md.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The shipped codebase has no unit tests: build it from src/ only, in a codebase of its own.
DEV="$(mktemp -d)"
export CANTOR_DEV="$DEV" CANTOR_NO_TESTS=1
"$ROOT/scripts/dev.sh" build >/dev/null
if command -v ucm >/dev/null 2>&1; then UCM=(ucm); else UCM=(mise exec -- ucm); fi
version="$(sed -n 's/^cantor.version = "\(.*\)"/\1/p' "$ROOT/src/00_smoke.u")"
ucm_version="$("${UCM[@]}" version | sed -n 's/^ucm version: \([^ ]*\).*/\1/p')"
target="$(uname -s | tr 'A-Z' 'a-z')-$(uname -m)"
name="cantor-$version"
out="${CANTOR_DIST:-$ROOT/dist}"
stage="$(mktemp -d)"
trap 'rm -rf "$stage" "$DEV"' EXIT
d="$stage/$name"
mkdir -p "$d/bin" "$d/libexec" "$d/lib" "$d/share"
cp "$ROOT/scripts/cantor-launcher.sh" "$d/bin/cantor"; chmod +x "$d/bin/cantor"
for b in cantor-bin cantor-broker cantor-worker; do cp "$DEV/bin/$b" "$d/libexec/$b"; done
cp "$ROOT"/src/*.u "$d/lib/"
cp -R "$DEV/codebase" "$d/share/codebase"
rm -f "$d/share/codebase/.unison/v2/unison.lockfile"
printf 'cantor %s\nucm %s\n' "$version" "$ucm_version" > "$d/share/VERSION"
mkdir -p "$out"
tar -C "$stage" -czf "$out/$name-$target.tar.gz" "$name"
# the checksum next to the archive: the launcher of another version checks the download against it
(cd "$out" && shasum -a 256 "$name-$target.tar.gz" > "$name-$target.tar.gz.sha256")
echo "$out/$name-$target.tar.gz"
