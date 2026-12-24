#!/usr/bin/env bash
# Builds a distributable archive of cantor: dist/cantor-<version>-<os>-<arch>.tar.gz
#   cantor-<version>/bin/cantor        the launcher
#   cantor-<version>/libexec/          cantor-bin, cantor-broker, cantor-worker (Unison bundles),
#                                      plus the native containment helpers on macOS
#   cantor-<version>/lib/*.u           the library sources (their content is part of the bundle cache key)
#   cantor-<version>/share/codebase/   the UCM codebase with the cantor definitions (the frontend codebase)
#   cantor-<version>/share/VERSION     the cantor version and the UCM version it needs
# The user needs UCM of that version on the PATH. See docs/design/build-sources/packaging.md.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The shipped codebase has no unit tests: build it from src/ only, in a codebase of its own.
DEV="$(mktemp -d)"
export CANTOR_DEV="$DEV" CANTOR_NO_TESTS=1
"$ROOT/tools/dev.sh" build >/dev/null
version="$(sed -n 's/^cantor.internal.version = "\(.*\)"/\1/p' "$ROOT/src/00_smoke.u")"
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
mkdir -p "$d/bin" "$d/libexec" "$d/lib" "$d/share"
cp "$ROOT/tools/cantor-launcher.sh" "$d/bin/cantor"; chmod +x "$d/bin/cantor"
for b in cantor-bin cantor-broker cantor-worker; do cp "$DEV/bin/$b" "$d/libexec/$b"; done
if [ "$(uname -s)" = Darwin ]; then
  for b in cantor-containment cantor-supervisor; do cp "$DEV/bin/$b" "$d/libexec/$b"; done
fi
cp "$ROOT"/src/*.u "$d/lib/"
"$ROOT/tools/codebase_snapshot.sh" "$DEV/codebase" "$d/share/codebase"
printf 'cantor %s\nucm %s\n' "$version" "$ucm_version" > "$d/share/VERSION"
mkdir -p "$out"
tar -C "$stage" -czf "$out/$name-$target.tar.gz" "$name"
# the checksum next to the archive: the launcher of another version checks the download against it
(cd "$out" && shasum -a 256 "$name-$target.tar.gz" > "$name-$target.tar.gz.sha256")
echo "$out/$name-$target.tar.gz"
